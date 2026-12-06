/*
 * canon.node -- canonical-JSON addon for the CyHub 2026 "bnakapwn" challenge.
 *
 * canonicalize(jsonString) -> Buffer. Parses JSON, sorts object keys, strips
 * insignificant whitespace, re-serializes. The parse side is correct; the
 * SERIALIZER has a two-pass length bug.
 *
 * THE BUG:
 *   calc_size() is the sizing pass. It counts a string as just its two quotes
 *   and leaves out the body, so any container holding strings gets a buffer
 *   that is short by the total length of those string bodies. emit() is the
 *   writing pass and copies the full rendered bytes into that buffer ->
 *   forward heap overflow whose length and bytes are controlled by the input.
 *
 * LAYOUT: everything for one call comes from a single per-request arena (one
 * malloc, bump-allocated, freed once at the end). plan() walks the value tree
 * pre-order and allocates a writer followed by its buffer for every value
 * before emit() runs, so sibling order in the input fixes chunk order in the
 * arena and the overflow lands in a deterministic, not-yet-used writer.
 *
 * The root's output buffer is sized correctly (separate malloc) so a normal
 * request returns valid JSON and a leak survives to the response; only the
 * nested container buffers carry the bug.
 */
#include <assert.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <node_api.h>

/* ------------------------------------------------------------------ */
/* ops table: lives in .data.rel.ro (const w/ a relocated pointer), so it is  */
/* read-only after load. It is the addon-base leak, never a hijack target.    */
/* ------------------------------------------------------------------ */
typedef struct writer_ops {
  const char *name;
  uint64_t    version;
} writer_ops;

static const char OPS_NAME[] = "canon/v2";
static const writer_ops OPS = { OPS_NAME, 2 };

/* Writer. src_len sits first so a short forward overflow can widen the read
 * length while leaving the src pointer valid; dst follows the two read fields
 * so a longer overflow reaches the write cursor. */
typedef struct json_writer {
  uint64_t                  src_len;  /* 0x00                                 */
  const char               *src;      /* 0x08  read cursor (string body)      */
  char                     *dst;      /* 0x10  write cursor (buffer base)      */
  uint64_t                  cap;      /* 0x18  from the buggy size pass        */
  const struct writer_ops  *ops;      /* 0x20                                  */
  struct json_writer       *parent;   /* 0x28                                  */
} json_writer;                        /* 48 bytes */

/* ------------------------------------------------------------------ */
/* arena                                                               */
/* ------------------------------------------------------------------ */
#define ARENA_CAP (8u * 1024 * 1024)

typedef struct arena {
  char  *base;
  size_t cap;
  size_t off;
  int    oom;
} arena;

static void *aalloc(arena *a, size_t n) {
  size_t o = (a->off + 15) & ~(size_t)15;
  if (o + n > a->cap) { a->oom = 1; return a->base + (a->cap - 64); /* sink */ }
  a->off = o + n;
  return a->base + o;
}

/* ------------------------------------------------------------------ */
/* value tree                                                          */
/* ------------------------------------------------------------------ */
typedef enum { J_NULL, J_TRUE, J_FALSE, J_NUM, J_STR, J_ARR, J_OBJ } jtype;

typedef struct jval jval;
typedef struct member { char *key; uint64_t klen; jval *val; } member;

struct jval {
  jtype type;
  json_writer *w;                 /* containers only; primitives render inline */
  char   *payload;                /* prim-only container: pre-rendered inner bytes */
  uint64_t payload_len;
  int     prim_only;              /* container whose children are all primitives */
  union {
    struct { char *p; uint64_t len; } s;       /* STR body / NUM token */
    struct { jval **items; uint64_t n; } arr;
    struct { member *mem; uint64_t n; } obj;
  };
};

/* ------------------------------------------------------------------ */
/* parser (correct)                                                    */
/* ------------------------------------------------------------------ */
typedef struct parser { const char *s; size_t i, n; arena *a; int err; } parser;

static void skip_ws(parser *p) {
  while (p->i < p->n) {
    char c = p->s[p->i];
    if (c == ' ' || c == '\t' || c == '\n' || c == '\r') p->i++;
    else break;
  }
}

static jval *new_val(parser *p, jtype t) {
  jval *v = aalloc(p->a, sizeof *v);
  memset(v, 0, sizeof *v);
  v->type = t;
  return v;
}

static int hexval(char c) {
  if (c >= '0' && c <= '9') return c - '0';
  if (c >= 'a' && c <= 'f') return c - 'a' + 10;
  if (c >= 'A' && c <= 'F') return c - 'A' + 10;
  return -1;
}

/* Decode a JSON string body into raw bytes in the arena. \uXXXX below 0x80 is
 * one byte; >=0x80 is UTF-8 encoded (correct). Raw bytes >=0x80 in the input
 * are accepted verbatim, which is how a player places arbitrary high bytes. */
static char *parse_string(parser *p, uint64_t *out_len) {
  if (p->s[p->i] != '"') { p->err = 1; return NULL; }
  p->i++;
  char *buf = p->a->base + ((p->a->off + 15) & ~(size_t)15); /* grows in place */
  size_t start_off = buf - p->a->base;
  size_t w = 0;
  while (p->i < p->n) {
    unsigned char c = (unsigned char)p->s[p->i];
    if (c == '"') { p->i++; p->a->off = start_off + w; *out_len = w; return buf; }
    if (c == '\\') {
      p->i++;
      if (p->i >= p->n) break;
      char e = p->s[p->i++];
      switch (e) {
        case '"':  buf[w++] = '"';  break;
        case '\\': buf[w++] = '\\'; break;
        case '/':  buf[w++] = '/';  break;
        case 'b':  buf[w++] = '\b'; break;
        case 'f':  buf[w++] = '\f'; break;
        case 'n':  buf[w++] = '\n'; break;
        case 'r':  buf[w++] = '\r'; break;
        case 't':  buf[w++] = '\t'; break;
        case 'u': {
          if (p->i + 4 > p->n) { p->err = 1; return NULL; }
          int h0 = hexval(p->s[p->i]), h1 = hexval(p->s[p->i+1]);
          int h2 = hexval(p->s[p->i+2]), h3 = hexval(p->s[p->i+3]);
          if ((h0|h1|h2|h3) < 0) { p->err = 1; return NULL; }
          unsigned cp = (h0<<12)|(h1<<8)|(h2<<4)|h3;
          p->i += 4;
          if (cp < 0x80) {
            buf[w++] = (char)cp;
          } else if (cp < 0x800) {
            buf[w++] = (char)(0xC0 | (cp >> 6));
            buf[w++] = (char)(0x80 | (cp & 0x3F));
          } else {
            buf[w++] = (char)(0xE0 | (cp >> 12));
            buf[w++] = (char)(0x80 | ((cp >> 6) & 0x3F));
            buf[w++] = (char)(0x80 | (cp & 0x3F));
          }
          break;
        }
        default: p->err = 1; return NULL;
      }
    } else if (c < 0x20) {
      p->err = 1; return NULL;                 /* raw control char: invalid */
    } else {
      buf[w++] = (char)c;                       /* 0x20..0xFF verbatim */
      p->i++;
    }
    if (start_off + w + 8 >= p->a->cap) { p->err = 1; return NULL; }
  }
  p->err = 1;
  return NULL;
}

static jval *parse_value(parser *p);

static jval *parse_array(parser *p) {
  p->i++; /* [ */
  jval *v = new_val(p, J_ARR);
  jval **items = NULL; uint64_t n = 0, capn = 0;
  skip_ws(p);
  if (p->i < p->n && p->s[p->i] == ']') { p->i++; v->arr.items = NULL; v->arr.n = 0; return v; }
  for (;;) {
    jval *item = parse_value(p);
    if (p->err) return NULL;
    if (n == capn) {
      capn = capn ? capn * 2 : 4;
      jval **ni = aalloc(p->a, capn * sizeof *ni);
      if (items) memcpy(ni, items, n * sizeof *ni);
      items = ni;
    }
    items[n++] = item;
    skip_ws(p);
    if (p->i >= p->n) { p->err = 1; return NULL; }
    if (p->s[p->i] == ',') { p->i++; skip_ws(p); continue; }
    if (p->s[p->i] == ']') { p->i++; break; }
    p->err = 1; return NULL;
  }
  v->arr.items = items; v->arr.n = n;
  return v;
}

static int member_cmp(const void *a, const void *b) {
  const member *x = a, *y = b;
  uint64_t m = x->klen < y->klen ? x->klen : y->klen;
  int c = memcmp(x->key, y->key, m);
  if (c) return c;
  return x->klen < y->klen ? -1 : x->klen > y->klen ? 1 : 0;
}

static jval *parse_object(parser *p) {
  p->i++; /* { */
  jval *v = new_val(p, J_OBJ);
  member *mem = NULL; uint64_t n = 0, capn = 0;
  skip_ws(p);
  if (p->i < p->n && p->s[p->i] == '}') { p->i++; v->obj.mem = NULL; v->obj.n = 0; return v; }
  for (;;) {
    skip_ws(p);
    uint64_t klen; char *key = parse_string(p, &klen);
    if (p->err) return NULL;
    skip_ws(p);
    if (p->i >= p->n || p->s[p->i] != ':') { p->err = 1; return NULL; }
    p->i++;
    jval *val = parse_value(p);
    if (p->err) return NULL;
    if (n == capn) {
      capn = capn ? capn * 2 : 4;
      member *nm = aalloc(p->a, capn * sizeof *nm);
      if (mem) memcpy(nm, mem, n * sizeof *nm);
      mem = nm;
    }
    mem[n].key = key; mem[n].klen = klen; mem[n].val = val; n++;
    skip_ws(p);
    if (p->i >= p->n) { p->err = 1; return NULL; }
    if (p->s[p->i] == ',') { p->i++; continue; }
    if (p->s[p->i] == '}') { p->i++; break; }
    p->err = 1; return NULL;
  }
  if (n > 1) qsort(mem, n, sizeof *mem, member_cmp);  /* canonical key order */
  v->obj.mem = mem; v->obj.n = n;
  return v;
}

static jval *parse_number(parser *p) {
  size_t s = p->i;
  if (p->i < p->n && (p->s[p->i] == '-' )) p->i++;
  while (p->i < p->n) {
    char c = p->s[p->i];
    if ((c >= '0' && c <= '9') || c == '.' || c == 'e' || c == 'E' || c == '+' || c == '-') p->i++;
    else break;
  }
  size_t len = p->i - s;
  if (len == 0 || len > 23) { p->err = 1; return NULL; }   /* fits calc_size 24 */
  jval *v = new_val(p, J_NUM);
  char *t = aalloc(p->a, len);
  memcpy(t, p->s + s, len);
  v->s.p = t; v->s.len = len;
  return v;
}

static jval *parse_value(parser *p) {
  skip_ws(p);
  if (p->i >= p->n) { p->err = 1; return NULL; }
  char c = p->s[p->i];
  switch (c) {
    case '{': return parse_object(p);
    case '[': return parse_array(p);
    case '"': {
      jval *v = new_val(p, J_STR);
      v->s.p = parse_string(p, &v->s.len);
      if (p->err) return NULL;
      return v;
    }
    case 't':
      if (p->n - p->i >= 4 && !memcmp(p->s + p->i, "true", 4)) { p->i += 4; return new_val(p, J_TRUE); }
      p->err = 1; return NULL;
    case 'f':
      if (p->n - p->i >= 5 && !memcmp(p->s + p->i, "false", 5)) { p->i += 5; return new_val(p, J_FALSE); }
      p->err = 1; return NULL;
    case 'n':
      if (p->n - p->i >= 4 && !memcmp(p->s + p->i, "null", 4)) { p->i += 4; return new_val(p, J_NULL); }
      p->err = 1; return NULL;
    default:
      if (c == '-' || (c >= '0' && c <= '9')) return parse_number(p);
      p->err = 1; return NULL;
  }
}

/* ------------------------------------------------------------------ */
/* size pass (buggy) and plan                                          */
/* ------------------------------------------------------------------ */
/* Only containers get a writer + buffer. The size pass counts a string as its
 * two quotes only, so a container's buffer is short by its string bodies. */
static uint64_t calc_size(const jval *v) {
  switch (v->type) {
    case J_NULL:  return 4;
    case J_TRUE:  return 4;
    case J_FALSE: return 5;
    case J_NUM:   return v->s.len;                /* token length */
    case J_STR:   return 2;                       /* <-- BUG: counts the two
                                                     quotes but forgets the body */
    case J_ARR: {
      uint64_t s = 2;                             /* "[" "]" */
      for (uint64_t i = 0; i < v->arr.n; i++)
        s += calc_size(v->arr.items[i]) + 1;      /* element + "," */
      return s;
    }
    case J_OBJ: {
      uint64_t s = 2;                             /* "{" "}" */
      for (uint64_t i = 0; i < v->obj.n; i++)
        s += v->obj.mem[i].klen + 3 + calc_size(v->obj.mem[i].val) + 1;  /* "key": val , */
      return s;
    }
  }
  return 2;
}

static int is_prim(const jval *v) { return v->type != J_ARR && v->type != J_OBJ; }

/* Render a primitive inline into dst, return bytes written. */
static uint64_t render_prim(char *dst, const jval *v) {
  switch (v->type) {
    case J_NULL:  memcpy(dst, "null", 4);  return 4;
    case J_TRUE:  memcpy(dst, "true", 4);  return 4;
    case J_FALSE: memcpy(dst, "false", 5); return 5;
    case J_NUM:   memcpy(dst, v->s.p, v->s.len); return v->s.len;
    case J_STR:
      dst[0] = '"';
      memcpy(dst + 1, v->s.p, v->s.len);
      dst[1 + v->s.len] = '"';
      return v->s.len + 2;
    default: return 0;
  }
}

static uint64_t prim_upper(const jval *v) {
  switch (v->type) {
    case J_STR: return v->s.len + 2;
    case J_NUM: return v->s.len;
    case J_FALSE: return 5;
    default: return 4;
  }
}

/* Pre-render pass: a container whose children are all primitives gets its inner
 * bytes rendered once, up front, into a payload buffer; its writer's src points
 * at that payload. This runs before plan(), so the payload lives below the plan
 * region and nothing sits between a container's buffer and the next container's
 * writer. Mixed containers are assembled child-by-child in emit(). */
static void prerender(arena *a, jval *v) {
  if (v->type == J_ARR) {
    int prim = 1;
    for (uint64_t i = 0; i < v->arr.n; i++) if (!is_prim(v->arr.items[i])) prim = 0;
    if (prim) {
      uint64_t bound = 2;
      for (uint64_t i = 0; i < v->arr.n; i++) bound += prim_upper(v->arr.items[i]) + 1;
      char *buf = aalloc(a, bound), *p = buf;
      for (uint64_t i = 0; i < v->arr.n; i++) {
        p += render_prim(p, v->arr.items[i]);
        if (i + 1 < v->arr.n) *p++ = ',';
      }
      v->prim_only = 1; v->payload = buf; v->payload_len = (uint64_t)(p - buf);
    } else {
      for (uint64_t i = 0; i < v->arr.n; i++) prerender(a, v->arr.items[i]);
    }
  } else if (v->type == J_OBJ) {
    int prim = 1;
    for (uint64_t i = 0; i < v->obj.n; i++) if (!is_prim(v->obj.mem[i].val)) prim = 0;
    if (prim) {
      uint64_t bound = 2;
      for (uint64_t i = 0; i < v->obj.n; i++)
        bound += v->obj.mem[i].klen + 3 + prim_upper(v->obj.mem[i].val) + 1;
      char *buf = aalloc(a, bound), *p = buf;
      for (uint64_t i = 0; i < v->obj.n; i++) {
        *p++ = '"'; memcpy(p, v->obj.mem[i].key, v->obj.mem[i].klen); p += v->obj.mem[i].klen;
        *p++ = '"'; *p++ = ':';
        p += render_prim(p, v->obj.mem[i].val);
        if (i + 1 < v->obj.n) *p++ = ',';
      }
      v->prim_only = 1; v->payload = buf; v->payload_len = (uint64_t)(p - buf);
    } else {
      for (uint64_t i = 0; i < v->obj.n; i++) prerender(a, v->obj.mem[i].val);
    }
  }
}

/* plan: pre-order, writer + buffer for every container (not primitives). */
static void plan(arena *a, jval *v, json_writer *parent) {
  json_writer *w = aalloc(a, sizeof *w);
  w->ops = &OPS;
  w->parent = parent;
  w->cap = calc_size(v);
  w->dst = aalloc(a, w->cap ? w->cap : 1);
  if (v->prim_only) { w->src = v->payload; w->src_len = v->payload_len; }
  else { w->src = NULL; w->src_len = 0; }
  v->w = w;

  if (!v->prim_only) {
    if (v->type == J_ARR) {
      for (uint64_t i = 0; i < v->arr.n; i++)
        if (!is_prim(v->arr.items[i])) plan(a, v->arr.items[i], w);
    } else if (v->type == J_OBJ) {
      for (uint64_t i = 0; i < v->obj.n; i++)
        if (!is_prim(v->obj.mem[i].val)) plan(a, v->obj.mem[i].val, w);
    }
  }
}

/* write pass. A prim-only container copies its payload (reading the writer's
 * src/src_len) into its buffer; calc_size left out the string bodies, so this
 * overflows forward into the next container's writer. A mixed container is
 * assembled from its children. */
static uint64_t emit(jval *v) {
  json_writer *w = v->w;
  char *p = w->dst;
  char open  = v->type == J_OBJ ? '{' : '[';
  char close = v->type == J_OBJ ? '}' : ']';

  *p++ = open;
  if (v->prim_only) {
    memcpy(p, w->src, w->src_len);               /* read + write cursors */
    p += w->src_len;
  } else if (v->type == J_ARR) {
    for (uint64_t i = 0; i < v->arr.n; i++) {
      jval *c = v->arr.items[i];
      if (is_prim(c)) p += render_prim(p, c);
      else { uint64_t clen = emit(c); memcpy(p, c->w->dst, clen); p += clen; }
      if (i + 1 < v->arr.n) *p++ = ',';
    }
  } else { /* J_OBJ mixed */
    for (uint64_t i = 0; i < v->obj.n; i++) {
      *p++ = '"'; memcpy(p, v->obj.mem[i].key, v->obj.mem[i].klen); p += v->obj.mem[i].klen;
      *p++ = '"'; *p++ = ':';
      jval *c = v->obj.mem[i].val;
      if (is_prim(c)) p += render_prim(p, c);
      else { uint64_t clen = emit(c); memcpy(p, c->w->dst, clen); p += clen; }
      if (i + 1 < v->obj.n) *p++ = ',';
    }
  }
  *p++ = close;
  return (uint64_t)(p - w->dst);
}

/* ------------------------------------------------------------------ */
/* debug layout dump (CANON_DEBUG=1)                                   */
/* ------------------------------------------------------------------ */
static int dbg(void) { static int d = -1; if (d < 0) d = getenv("CANON_DEBUG") ? 1 : 0; return d; }

static void dump(const jval *v, int depth) {
  if (!dbg() || !v->w) return;                 /* primitives have no writer */
  const json_writer *w = v->w;
  fprintf(stderr, "  %*sW=%p dst=%p cap=%llu src=%p src_len=%llu ops=%p type=%d%s\n",
          depth * 2, "", (void*)w, (void*)w->dst, (unsigned long long)w->cap,
          (void*)w->src, (unsigned long long)w->src_len, (void*)w->ops, v->type,
          v->prim_only ? " prim" : "");
  if (v->type == J_ARR) for (uint64_t i = 0; i < v->arr.n; i++) dump(v->arr.items[i], depth+1);
  if (v->type == J_OBJ) for (uint64_t i = 0; i < v->obj.n; i++) dump(v->obj.mem[i].val, depth+1);
}

/* ------------------------------------------------------------------ */
/* N-API                                                               */
/* ------------------------------------------------------------------ */
static napi_value Canonicalize(napi_env env, napi_callback_info info) {
  size_t argc = 1;
  napi_value argv[1];
  napi_get_cb_info(env, info, &argc, argv, NULL, NULL);
  if (argc < 1) { napi_throw_type_error(env, NULL, "canonicalize(string)"); return NULL; }

  size_t slen = 0;
  napi_get_value_string_latin1(env, argv[0], NULL, 0, &slen);   /* 1 byte/char */
  char *in = malloc(slen + 1);
  napi_get_value_string_latin1(env, argv[0], in, slen + 1, &slen);

  arena a = { .base = malloc(ARENA_CAP), .cap = ARENA_CAP, .off = 0, .oom = 0 };
  parser p = { .s = in, .i = 0, .n = slen, .a = &a, .err = 0 };

  jval *root = parse_value(&p);
  if (!p.err) { skip_ws(&p); if (p.i != slen) p.err = 1; }
  if (p.err || !root || a.oom) {
    free(a.base); free(in);
    napi_throw_error(env, NULL, "parse error");
    return NULL;
  }

  prerender(&a, root);
  plan(&a, root, NULL);

  /* root output buffer sized correctly and separate (generous, so a leak that
   * bubbles up survives into the response); nested containers keep the bug. */
  size_t out_cap = slen * 8 + 0x20000;
  char *out = malloc(out_cap);

  uint64_t out_len;
  if (is_prim(root)) {
    out_len = render_prim(out, root);          /* top-level scalar */
  } else {
    root->w->dst = out;
    root->w->cap = out_cap;
    if (dbg()) {
      fprintf(stderr, "[canon] arena=%p out=%p slen=%zu ops=%p\n",
              (void*)a.base, (void*)out, slen, (void*)&OPS);
      dump(root, 0);
    }
    out_len = emit(root);
  }

  napi_value result;
  void *copy;
  napi_create_buffer_copy(env, out_len, out, &copy, &result);

  free(out);
  free(a.base);
  free(in);
  return result;
}

static napi_value Init(napi_env env, napi_value exports) {
  napi_value fn;
  napi_create_function(env, "canonicalize", NAPI_AUTO_LENGTH, Canonicalize, NULL, &fn);
  napi_set_named_property(env, exports, "canonicalize", fn);
  return exports;
}

NAPI_MODULE(NODE_GYP_MODULE_NAME, Init)
