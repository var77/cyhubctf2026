/*
 * ognir -- runs a decision model for the CyHub 2026 challenge.
 *
 *   ognir gushak      # the bit oracle (the served model)
 *   ognir manushak    # the flag oracle (reconstructed from gushak's bits)
 *
 * Reads one query per line from stdin and prints the chosen answer per line.
 * A query is "<question>? <ans0>|<ans1>|...": the question, then the '|'-
 * separated candidate answers. The model scores the candidates and prints the
 * one it picks, or "none".
 *
 *   gushak    : the question carries an index N; answers with the N-th bit of
 *               its embedded data, or -1 past the end.
 *               e.g.  what is bit 0? 0|1|-1
 *   manushak  : each candidate is a guessed prefix; answers with the candidate
 *               that is a correct prefix of the flag.
 *               e.g.  what is the flag? CYHUB{a|CYHUB{b|none
 *
 * Integer-only; reproduces gen/make_models.py bit-for-bit.
 */
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static uint8_t *g;      /* whole model file */
static size_t   glen;

static uint32_t rd_u32(size_t off) {
  return (uint32_t)g[off] | (uint32_t)g[off + 1] << 8 |
         (uint32_t)g[off + 2] << 16 | (uint32_t)g[off + 3] << 24;
}
static int32_t rd_i32(size_t off) { return (int32_t)rd_u32(off); }
static int64_t rd_i64(size_t off) {
  return (int64_t)((uint64_t)rd_u32(off) | (uint64_t)rd_u32(off + 4) << 32);
}

/* ---------------- manushak: flag prefix oracle ---------------- */
struct manushak {
  uint32_t C, LMAX, D, H, flaglen;
  const uint8_t *charset;
  size_t E, P, W1, b1, W2, b2, target;   /* file offsets */
  int cidx[256];
};

static void manushak_load(struct manushak *m) {
  size_t o = 8;
  m->C = rd_u32(o); o += 4;
  m->charset = g + o; o += m->C;
  m->LMAX = rd_u32(o); o += 4;
  m->D = rd_u32(o); o += 4;
  m->H = rd_u32(o); o += 4;
  m->flaglen = rd_u32(o); o += 4;
  m->E = o;                       o += (size_t)m->C * m->D * 4;
  m->P = o;                       o += (size_t)m->LMAX * 4;
  m->W1 = o;                      o += (size_t)m->H * m->D * 4;
  m->b1 = o;                      o += (size_t)m->H * 4;
  m->W2 = o;                      o += (size_t)m->H * 4;
  m->b2 = o;                      o += 4;
  m->target = o;                  o += (size_t)m->flaglen * 8;
  for (int i = 0; i < 256; i++) m->cidx[i] = -1;
  for (uint32_t i = 0; i < m->C; i++) m->cidx[m->charset[i]] = (int)i;
}

static int64_t manushak_hash(const struct manushak *m, const uint8_t *s, size_t L) {
  int64_t x[64];
  for (uint32_t d = 0; d < m->D; d++) x[d] = 0;
  for (size_t i = 0; i < L; i++) {
    int c = m->cidx[s[i]];
    int64_t pi = rd_i32(m->P + i * 4);
    size_t row = m->E + (size_t)c * m->D * 4;
    for (uint32_t d = 0; d < m->D; d++)
      x[d] += (int64_t)rd_i32(row + d * 4) * pi;
  }
  int64_t h = rd_i32(m->b2);
  for (uint32_t j = 0; j < m->H; j++) {
    int64_t acc = rd_i32(m->b1 + j * 4);
    size_t w1j = m->W1 + (size_t)j * m->D * 4;
    for (uint32_t d = 0; d < m->D; d++)
      acc += (int64_t)rd_i32(w1j + d * 4) * x[d];
    if (acc < 0) acc = 0;
    h += (int64_t)rd_i32(m->W2 + j * 4) * acc;
  }
  return h;
}

static int manushak_is_prefix(const struct manushak *m, const uint8_t *s, size_t L) {
  if (L < 1 || L > m->flaglen) return 0;
  for (size_t i = 0; i < L; i++)
    if (m->cidx[s[i]] < 0) return 0;          /* char outside charset */
  return manushak_hash(m, s, L) == rd_i64(m->target + (L - 1) * 8);
}

/* ---------------- gushak: bit oracle ---------------- */
struct gushak { uint32_t nbits; const uint8_t *data; };

static void gushak_load(struct gushak *m) {
  m->nbits = rd_u32(8);
  m->data = g + 12;
}
static const char *gushak_bit(const struct gushak *m, long N) {
  if (N < 0 || (uint64_t)N >= m->nbits) return "-1";
  return ((m->data[N >> 3] >> (N & 7)) & 1) ? "1" : "0";
}

/* ---------------- query loop ---------------- */
static long last_int(const char *q) {
  long v = -1;
  const char *p = q;
  while (*p) {
    if (*p >= '0' && *p <= '9') {
      long n = 0;
      while (*p >= '0' && *p <= '9') n = n * 10 + (*p++ - '0');
      v = n;
    } else {
      p++;
    }
  }
  return v;
}

static size_t split(char *line, char **fields, size_t max) {
  size_t n = 0;
  char *p = line;
  fields[n++] = p;
  while (*p && n < max) {
    if (*p == '|') { *p = '\0'; fields[n++] = p + 1; }
    p++;
  }
  return n;
}

int main(int argc, char **argv) {
  if (argc != 2) { fprintf(stderr, "usage: ognir <model>\n"); return 2; }
  FILE *f = fopen(argv[1], "rb");
  if (!f) { perror("open"); return 2; }
  fseek(f, 0, SEEK_END); glen = ftell(f); fseek(f, 0, SEEK_SET);
  g = malloc(glen);
  if (fread(g, 1, glen, f) != glen) { fprintf(stderr, "read\n"); return 2; }
  fclose(f);
  if (glen < 12) { fprintf(stderr, "bad model\n"); return 2; }

  int is_gushak   = !memcmp(g, "GSHK", 4);
  int is_manushak = !memcmp(g, "MNSK", 4);
  if (!is_gushak && !is_manushak) { fprintf(stderr, "unknown model\n"); return 2; }

  struct gushak gu; struct manushak ma;
  if (is_gushak) gushak_load(&gu); else manushak_load(&ma);

  static char line[1 << 16];
  char *fields[512];
  while (fgets(line, sizeof line, stdin)) {
    size_t n = strcspn(line, "\r\n");
    line[n] = '\0';
    if (n == 0) continue;

    /* "<question>? <ans0>|<ans1>|..."  -- question, then '|'-separated answers */
    char *question = line;
    char *anslist;
    char *qm = strrchr(line, '?');
    if (qm) { *qm = '\0'; anslist = qm + 1; while (*anslist == ' ') anslist++; }
    else { anslist = line + n; }          /* no '?': no candidate answers */

    size_t nf = split(anslist, fields, 512);
    const char *out = "none";

    if (is_gushak) {
      long N = last_int(question);
      const char *bit = gushak_bit(&gu, N);
      for (size_t i = 0; i < nf; i++)
        if (!strcmp(fields[i], bit)) { out = bit; break; }
    } else {
      for (size_t i = 0; i < nf; i++) {
        if (!strcmp(fields[i], "none")) continue;
        const uint8_t *s = (const uint8_t *)fields[i];
        if (manushak_is_prefix(&ma, s, strlen(fields[i]))) { out = fields[i]; break; }
      }
    }
    puts(out);
    fflush(stdout);
  }
  return 0;
}
