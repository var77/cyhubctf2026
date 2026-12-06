/*
 * PAC-MAN -- CyHub 2026
 *
 * A half-made ASCII maze game. Generate a random maze, play it against a
 * 60s timer, export it to a file, import it back later.
 *
 * Bugs:
 *
 *   1. reset_game_state() frees current_player but leaves the pointer
 *      dangling. The import thread's game_state reclaims the same chunk,
 *      while the select() loop keeps serving `info` / `name` through
 *      current_player, so players can read and write the game_state
 *      during the import's sleep() windows.
 *
 *   2. cache_loader() strips gs->load instead of authenticating it before
 *      re-signing it, so it signs whatever pointer was planted there, with
 *      a context derived from whatever filename was planted there. The
 *      cached loader is what `reload` calls; reload re-checks the filename,
 *      so it is not a shortcut around the second import.
 *
 * Chain: leak signed import_game_impl -> strip PAC -> PIE base;
 * plant raw read_file + "/flag.txt" before cache_loader() -> read back the
 * signed read_file; next import: plant it again -> the loader "fails to
 * parse" /flag.txt and prints it.
 */
#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <pthread.h>
#include <signal.h>
#include <stdarg.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/random.h>
#include <sys/select.h>
#include <time.h>
#include <unistd.h>

#define MAZE_W 12
#define MAZE_H 6
#define COLS (2 * MAZE_W + 1)
#define ROWS (2 * MAZE_H + 1)
#define GAME_SECONDS 60
#define CONN_SECONDS 300
#define MAX_EXPORTS 8
#define MAX_FILE 4096

struct maze {
  uint32_t dots;
  char grid[ROWS][COLS + 1];
};

struct player {
  char name[0x20]; /* 0x00 */
  uint64_t score;  /* 0x20 */
  int32_t x, y;    /* 0x28 */
  uint64_t best;   /* 0x30 */
  uint32_t games;  /* 0x38 */
  uint32_t moves;  /* 0x3c */
};

struct game_state {
  char filename[0x18]; /* 0x00  <- player.name[0x00..0x18] */
  void *load;          /* 0x18  <- player.name[0x18..0x20] */
  struct maze *maze;   /* 0x20  <- player.score            */
  uint64_t deadline;   /* 0x28 */
  uint64_t loaded_at;  /* 0x30 */
  uint32_t running;    /* 0x38 */
  uint32_t flags;      /* 0x3c */
};

_Static_assert(sizeof(struct player) == sizeof(struct game_state),
               "player and game_state must share a size class");
_Static_assert(offsetof(struct game_state, load) == 0x18,
               "load must sit inside player.name");

typedef char *(*loader_fn)(const char *path);

static struct player *current_player;
static struct game_state *current_game;
static volatile int importing;

static char exported[MAX_EXPORTS][0x18];
static int nexported;
static char workdir[] = "/tmp/pacman.XXXXXX";

static const int DX[4] = {0, 1, 0, -1}; /* w d s a */
static const int DY[4] = {-1, 0, 1, 0};

/* ------------------------------------------------------------------ */
/* I/O                                                                 */
/* ------------------------------------------------------------------ */

static void cleanup(void) {
  for (int i = 0; i < nexported; i++)
    unlink(exported[i]);
  rmdir(workdir);
}

static void finish(int code) {
  cleanup();
  _exit(code);
}

static void on_alarm(int sig) {
  static const char msg[] = "\nconnection time is over, bye\n";

  (void)sig;
  if (write(1, msg, sizeof msg - 1) < 0)
    _exit(0);
  finish(0);
}

static void out(const char *fmt, ...) {
  char buf[MAX_FILE + 256];
  va_list ap;
  int n;

  va_start(ap, fmt);
  n = vsnprintf(buf, sizeof buf, fmt, ap);
  va_end(ap);
  if (n < 0)
    return;
  if ((size_t)n >= sizeof buf)
    n = sizeof buf - 1;

  for (char *p = buf; n > 0;) {
    ssize_t w = write(1, p, n);
    if (w < 0 && errno == EINTR)
      continue;
    if (w <= 0)
      finish(0);
    p += w;
    n -= w;
  }
}

static uint64_t now_ms(void) {
  struct timespec ts;

  clock_gettime(CLOCK_MONOTONIC, &ts);
  return (uint64_t)ts.tv_sec * 1000 + ts.tv_nsec / 1000000;
}

static uint32_t rnd(void) {
  uint32_t r;

  if (getrandom(&r, sizeof r, 0) != sizeof r)
    abort();
  return r;
}

/* Names may contain anything; escape them for the terminal. */
static void escape(char *dst, const char *src, size_t n) {
  while (n > 0 && src[n - 1] == '\0')
    n--;
  for (size_t i = 0; i < n; i++) {
    unsigned char c = src[i];
    if (c >= 0x20 && c < 0x7f && c != '\\')
      *dst++ = c;
    else
      dst += snprintf(dst, 5, "\\x%02x", c);
  }
  *dst = '\0';
}

/* ------------------------------------------------------------------ */
/* Pointer authentication                                              */
/* ------------------------------------------------------------------ */

static inline void *pac_sign(void *p, uint64_t ctx) {
  __asm__ volatile("pacia %0, %1" : "+r"(p) : "r"(ctx));
  return p;
}

static inline void *pac_auth(void *p, uint64_t ctx) {
  __asm__ volatile("autia %0, %1" : "+r"(p) : "r"(ctx));
  return p;
}

static inline void *pac_strip(void *p) {
  __asm__ volatile("xpaci %0" : "+r"(p));
  return p;
}

static uint64_t fnv1a64(const char *s, size_t max) {
  uint64_t h = 0xcbf29ce484222325ULL;

  for (size_t i = 0; i < max && s[i]; i++) {
    h ^= (uint8_t)s[i];
    h *= 0x100000001b3ULL;
  }
  return h;
}

static uint64_t ctx_of(struct game_state *gs) {
  return fnv1a64(gs->filename, sizeof gs->filename);
}

/* ------------------------------------------------------------------ */
/* Mazes                                                               */
/* ------------------------------------------------------------------ */

static void gen_maze(struct maze *m) {
  uint8_t seen[MAZE_H][MAZE_W] = {0};
  int stack[MAZE_W * MAZE_H], sp = 0;

  for (int r = 0; r < ROWS; r++) {
    memset(m->grid[r], '#', COLS);
    m->grid[r][COLS] = '\0';
  }
  for (int y = 0; y < MAZE_H; y++)
    for (int x = 0; x < MAZE_W; x++)
      m->grid[2 * y + 1][2 * x + 1] = ' ';

  /* recursive backtracker */
  seen[0][0] = 1;
  stack[sp++] = 0;
  while (sp > 0) {
    int x = stack[sp - 1] % MAZE_W, y = stack[sp - 1] / MAZE_W;
    int opts[4], n = 0;

    for (int d = 0; d < 4; d++) {
      int nx = x + DX[d], ny = y + DY[d];
      if (nx >= 0 && nx < MAZE_W && ny >= 0 && ny < MAZE_H && !seen[ny][nx])
        opts[n++] = d;
    }
    if (n == 0) {
      sp--;
      continue;
    }
    int d = opts[rnd() % n];
    m->grid[2 * y + 1 + DY[d]][2 * x + 1 + DX[d]] = ' ';
    seen[y + DY[d]][x + DX[d]] = 1;
    stack[sp++] = (y + DY[d]) * MAZE_W + x + DX[d];
  }

  /* knock out a few extra walls so the maze has loops */
  for (int i = 0; i < MAZE_W * MAZE_H / 5; i++) {
    int x = rnd() % MAZE_W, y = rnd() % MAZE_H, d = rnd() % 4;
    int nx = x + DX[d], ny = y + DY[d];
    if (nx >= 0 && nx < MAZE_W && ny >= 0 && ny < MAZE_H)
      m->grid[2 * y + 1 + DY[d]][2 * x + 1 + DX[d]] = ' ';
  }

  m->dots = 0;
  for (int y = 0; y < MAZE_H; y++)
    for (int x = 0; x < MAZE_W; x++) {
      char *c = &m->grid[2 * y + 1][2 * x + 1];
      uint32_t r = rnd() % 100;

      if (x == 0 && y == 0)
        continue;
      if (r < 5) {
        *c = 'o';
        m->dots++;
      } else if (r < 35) {
        *c = '.';
        m->dots++;
      }
    }
  if (m->dots == 0) {
    m->grid[1][3] = '.';
    m->dots = 1;
  }
}

static struct maze *parse_maze(const char *data) {
  struct maze *m;
  const char *p;
  unsigned w, h;
  int off = 0;

  if (sscanf(data, "PACMAZE %u %u%n", &w, &h, &off) != 2 || !off)
    return NULL;
  if (w != MAZE_W || h != MAZE_H || data[off] != '\n')
    return NULL;
  p = data + off + 1;

  m = malloc(sizeof *m);
  m->dots = 0;
  for (int r = 0; r < ROWS; r++) {
    const char *nl = strchr(p, '\n');

    if (!nl || nl - p != COLS)
      goto bad;
    for (int c = 0; c < COLS; c++) {
      int border = r == 0 || c == 0 || r == ROWS - 1 || c == COLS - 1;
      int pillar = r % 2 == 0 && c % 2 == 0;
      int cell = r % 2 == 1 && c % 2 == 1;

      if (!strchr("# .o", p[c]) || !p[c])
        goto bad;
      if ((border || pillar) && p[c] != '#')
        goto bad;
      if (p[c] == '.' || p[c] == 'o') {
        if (!cell)
          goto bad;
        m->dots++;
      }
    }
    memcpy(m->grid[r], p, COLS);
    m->grid[r][COLS] = '\0';
    p = nl + 1;
  }
  if (m->grid[1][1] != ' ')
    goto bad;
  return m;

bad:
  free(m);
  return NULL;
}

static int valid_maze_name(const char *name) {
  for (int i = 0; i < nexported; i++)
    if (!strncmp(name, exported[i], sizeof exported[i]))
      return 1;
  return 0;
}

/* No checks at all: only ever reached through import_game_impl(). */
__attribute__((noipa)) static char *read_file(const char *path) {
  char *buf;
  ssize_t n;
  int fd;

  fd = open(path, O_RDONLY);
  if (fd < 0)
    return NULL;
  buf = malloc(MAX_FILE + 1);
  n = read(fd, buf, MAX_FILE);
  close(fd);
  if (n < 0) {
    free(buf);
    return NULL;
  }
  buf[n] = '\0';
  return buf;
}

static char *import_game_impl(const char *path) {
  if (!valid_maze_name(path))
    return NULL;
  return read_file(path);
}

/* ------------------------------------------------------------------ */
/* Game                                                                */
/* ------------------------------------------------------------------ */

static void init_player(void) {
  struct player *p = malloc(sizeof *p);

  memset(p, 0, sizeof *p);
  strcpy(p->name, "pacman");
  current_player = p;
}

static void reset_game_state(void) {
  if (current_game) {
    free(current_game->maze);
    free(current_game);
    current_game = NULL;
  }
  free(current_player); /* BUG: current_player is left dangling */
}

static void render(void) {
  struct game_state *g = current_game;
  struct player *p = current_player;
  char buf[ROWS * (COLS + 1) + 128];
  uint64_t now = now_ms();
  uint64_t left = g->deadline > now ? (g->deadline - now + 999) / 1000 : 0;
  int n;

  n = snprintf(buf, sizeof buf, "time %2lus | score %lu | dots %u\n", left,
               p->score, g->maze->dots);
  for (int r = 0; r < ROWS; r++) {
    memcpy(buf + n, g->maze->grid[r], COLS);
    if (r == 2 * p->y + 1)
      buf[n + 2 * p->x + 1] = 'C';
    n += COLS;
    buf[n++] = '\n';
  }
  buf[n] = '\0';
  out("%s", buf);
}

static void start_game(void) {
  struct game_state *g = current_game;
  struct player *p = current_player;

  p->x = p->y = 0;
  p->score = 0;
  p->moves = 0;
  g->running = 1;
  g->deadline = now_ms() + GAME_SECONDS * 1000;
  out("GO! eat all the dots within %d seconds\n", GAME_SECONDS);
  render();
}

static void end_game(const char *why) {
  struct game_state *g = current_game;
  struct player *p = current_player;
  uint64_t now = now_ms(), bonus = 0;

  g->running = 0;
  if (g->maze->dots == 0 && g->deadline > now)
    bonus = (g->deadline - now) / 1000 * 10;
  p->score += bonus;
  if (p->score > p->best)
    p->best = p->score;
  p->games++;
  out("*** %s *** score %lu (+%lu time bonus), best %lu\n", why, p->score,
      bonus, p->best);
}

/* ------------------------------------------------------------------ */
/* Import thread                                                       */
/* ------------------------------------------------------------------ */

static void cache_loader(struct game_state *gs) {
  /* Re-sign the loader for the current maze so `reload` can skip the slow
   * import path.
   * BUG: strips instead of authenticating, so whatever sits in gs->load
   * now gets a valid signature for whatever is in gs->filename. */
  void *raw = pac_strip(gs->load);
  gs->load = pac_sign(raw, ctx_of(gs));
}

static void *import_worker(void *arg) {
  char *name = arg;
  struct game_state *gs;
  struct maze *m;
  char *data;

  if (!valid_maze_name(name)) {
    out("[import] no such maze\n");
    goto done;
  }

  reset_game_state();
  gs = malloc(sizeof *gs); /* reclaims the player chunk */
  memset(gs, 0, sizeof *gs);
  current_game = gs;
  strncpy(gs->filename, name, sizeof gs->filename - 1);
  gs->load = pac_sign((void *)import_game_impl, ctx_of(gs));

  out("[import] loading %s ...\n", gs->filename);
  sleep(2);

  data = ((loader_fn)pac_auth(gs->load, ctx_of(gs)))(gs->filename);
  gs->loaded_at = now_ms();
  if (!data)
    out("[import] could not read maze\n");
  else if (!(m = parse_maze(data)))
    out("[import] bad maze format:\n%s\n", data);
  else {
    gs->maze = m;
    out("[import] maze loaded, %u dots\n", m->dots);
  }
  free(data);

  out("[import] warming up loader cache ...\n");
  sleep(2);
  cache_loader(gs);
  out("[import] loader cached\n");
  sleep(2);

  init_player();
  out("[import] done, profile reset. 'start' to play it, 'reload' to reset it\n> ");

done:
  free(name);
  importing = 0;
  return NULL;
}

/* ------------------------------------------------------------------ */
/* Commands                                                            */
/* ------------------------------------------------------------------ */

static size_t raw_pending; /* bytes still expected for `name` */

static void help(void) {
  out("commands:\n"
      "  new            generate a random maze and start a %ds game\n"
      "  start          play the currently loaded maze\n"
      "  w/a/s/d...     move while a game is running (e.g. \"ddsa\")\n"
      "  export         save the current maze to a file\n"
      "  mazes          list exported mazes\n"
      "  import <file>  load an exported maze (resets your profile)\n"
      "  reload         reset the imported maze from its file (instant)\n"
      "  info           show your profile\n"
      "  name <len>     rename yourself, then send <len> raw bytes\n"
      "  help\n"
      "  quit\n",
      GAME_SECONDS);
}

static int busy(void) {
  if (importing) {
    out("an import is in progress\n");
    return 1;
  }
  if (current_game->running) {
    out("finish your game first\n");
    return 1;
  }
  return 0;
}

static void cmd_new(void) {
  struct maze *m;

  if (busy())
    return;
  m = malloc(sizeof *m);
  gen_maze(m);
  free(current_game->maze);
  current_game->maze = m;
  start_game();
}

static void cmd_start(void) {
  if (busy())
    return;
  if (!current_game->maze) {
    out("no maze loaded, try 'new' or 'import'\n");
    return;
  }
  if (current_game->maze->dots == 0) {
    out(current_game->load ? "nothing left to eat, 'reload' to reset the maze\n"
                           : "nothing left to eat, try 'new'\n");
    return;
  }
  start_game();
}

static void cmd_reload(void) {
  struct game_state *g = current_game;
  struct maze *m;
  char *data;

  if (busy())
    return;
  if (!g->load) {
    out("nothing to reload, 'import' a maze first\n");
    return;
  }
  /* The loader itself was checked and cached at import time; only make sure
   * the file is still one of ours. */
  if (!valid_maze_name(g->filename)) {
    out("cached maze is gone, 'import' it again\n");
    return;
  }

  data = ((loader_fn)pac_auth(g->load, ctx_of(g)))(g->filename);
  if (!data || !(m = parse_maze(data))) {
    free(data);
    out("reload failed\n");
    return;
  }
  free(data);
  free(g->maze);
  g->maze = m;
  g->loaded_at = now_ms();
  out("maze reloaded, %u dots\n", m->dots);
}

static void cmd_move(const char *keys) {
  struct game_state *g = current_game;
  struct player *p = current_player;

  if (importing || !g->running) {
    out("no game running\n");
    return;
  }
  for (; *keys; keys++) {
    int d = strchr("wdsa", *keys) - "wdsa";
    int nx = p->x + DX[d], ny = p->y + DY[d];
    char *c;

    if (now_ms() >= g->deadline) {
      end_game("TIME UP");
      return;
    }
    if (nx < 0 || nx >= MAZE_W || ny < 0 || ny >= MAZE_H)
      continue;
    if (g->maze->grid[2 * p->y + 1 + DY[d]][2 * p->x + 1 + DX[d]] == '#')
      continue;
    c = &g->maze->grid[2 * ny + 1][2 * nx + 1];
    if (*c == '#')
      continue;

    p->x = nx;
    p->y = ny;
    p->moves++;
    if (*c == '.' || *c == 'o') {
      p->score += *c == 'o' ? 50 : 10;
      *c = ' ';
      if (--g->maze->dots == 0) {
        render();
        end_game("MAZE CLEARED");
        return;
      }
    }
  }
  render();
}

static void cmd_export(void) {
  char name[0x18], buf[ROWS * (COLS + 1) + 32];
  int fd, n;

  if (importing) {
    out("an import is in progress\n");
    return;
  }
  if (!current_game->maze) {
    out("no maze to export\n");
    return;
  }
  if (nexported == MAX_EXPORTS) {
    out("export limit reached\n");
    return;
  }

  snprintf(name, sizeof name, "./maze-%08x", rnd());
  n = snprintf(buf, sizeof buf, "PACMAZE %d %d\n", MAZE_W, MAZE_H);
  for (int r = 0; r < ROWS; r++)
    n += snprintf(buf + n, sizeof buf - n, "%s\n", current_game->maze->grid[r]);

  fd = open(name, O_WRONLY | O_CREAT | O_EXCL, 0600);
  if (fd < 0 || write(fd, buf, n) != n) {
    if (fd >= 0)
      close(fd);
    out("export failed\n");
    return;
  }
  close(fd);
  memcpy(exported[nexported++], name, sizeof name);
  out("maze saved as %s\n", name);
}

static void cmd_mazes(void) {
  if (nexported == 0)
    out("no exported mazes\n");
  for (int i = 0; i < nexported; i++)
    out("  %s\n", exported[i]);
}

static void cmd_import(const char *arg) {
  pthread_t t;
  char *name;

  if (busy())
    return;
  name = strndup(arg, sizeof exported[0] - 1);
  importing = 1;
  if (pthread_create(&t, NULL, import_worker, name) != 0) {
    importing = 0;
    free(name);
    out("import failed\n");
    return;
  }
  pthread_detach(t);
}

static void cmd_info(void) {
  struct player *p = current_player;
  char name[4 * sizeof p->name + 1];

  escape(name, p->name, sizeof p->name);
  out("name : %s\n"
      "score: %lu\n"
      "best : %lu\n"
      "pos  : %d,%d\n"
      "games: %u\n",
      name, p->score, p->best, p->x, p->y, p->games);
}

static void cmd_name(const char *arg) {
  long n = strtol(arg, NULL, 0);

  if (n < 1 || n > (long)sizeof current_player->name) {
    out("name length must be 1..%zu\n", sizeof current_player->name);
    return;
  }
  raw_pending = n;
  out("name (%ld bytes): ", n);
}

static void set_name(const char *buf, size_t n) {
  memset(current_player->name, 0, sizeof current_player->name);
  memcpy(current_player->name, buf, n);
  out("ok\n> ");
}

static void handle_line(char *line) {
  char *arg = strchr(line, ' ');

  if (arg)
    *arg++ = '\0';
  else
    arg = "";

  if (!strcmp(line, "help"))
    help();
  else if (!strcmp(line, "new"))
    cmd_new();
  else if (!strcmp(line, "start"))
    cmd_start();
  else if (!strcmp(line, "export"))
    cmd_export();
  else if (!strcmp(line, "mazes"))
    cmd_mazes();
  else if (!strcmp(line, "import"))
    cmd_import(arg);
  else if (!strcmp(line, "reload"))
    cmd_reload();
  else if (!strcmp(line, "info"))
    cmd_info();
  else if (!strcmp(line, "name"))
    cmd_name(arg);
  else if (!strcmp(line, "quit") || !strcmp(line, "exit")) {
    out("bye\n");
    finish(0);
  } else if (*line && strspn(line, "wasd") == strlen(line))
    cmd_move(line);
  else if (*line)
    out("unknown command, try 'help'\n");

  if (!raw_pending)
    out("> ");
}

static char inbuf[4096];
static size_t inlen;

static int pump_input(void) {
  ssize_t n = read(0, inbuf + inlen, sizeof inbuf - inlen);

  if (n <= 0)
    return 0;
  inlen += n;

  for (;;) {
    size_t used;

    if (raw_pending) {
      if (inlen < raw_pending)
        break;
      used = raw_pending;
      raw_pending = 0;
      set_name(inbuf, used);
    } else {
      char *nl = memchr(inbuf, '\n', inlen);

      if (!nl) {
        if (inlen == sizeof inbuf)
          inlen = 0; /* overlong line, drop it */
        break;
      }
      *nl = '\0';
      if (nl > inbuf && nl[-1] == '\r')
        nl[-1] = '\0';
      used = nl - inbuf + 1;
      handle_line(inbuf);
    }
    memmove(inbuf, inbuf + used, inlen - used);
    inlen -= used;
  }
  return 1;
}

static void banner(void) {
  out(" ____      _      ____          __  __      _     _   _ \n"
      "|  _ \\    / \\    / ___|        |  \\/  |    / \\   | \\ | |\n"
      "| |_) |  / _ \\  | |     _____  | |\\/| |   / _ \\  |  \\| |\n"
      "|  __/  / ___ \\ | |___ |_____| | |  | |  / ___ \\ | |\\  |\n"
      "|_|    /_/   \\_\\ \\____|        |_|  |_| /_/   \\_\\|_| \\_|\n"
      "\n"
      "              half-made, fully playable. probably.\n\n");
  help();
  out("> ");
}

int main(void) {
  signal(SIGPIPE, SIG_IGN);
  signal(SIGALRM, on_alarm);
  alarm(CONN_SECONDS);

  if (!mkdtemp(workdir) || chdir(workdir) != 0) {
    out("could not create a working directory\n");
    return 1;
  }

  init_player();
  current_game = malloc(sizeof *current_game);
  memset(current_game, 0, sizeof *current_game);

  banner();
  for (;;) {
    struct timeval tv, *tvp = NULL;
    fd_set rfds;
    int r;

    if (!importing && current_game->running) {
      uint64_t now = now_ms();

      if (now >= current_game->deadline) {
        end_game("TIME UP");
        out("> ");
        continue;
      }
      tv.tv_sec = (current_game->deadline - now) / 1000;
      tv.tv_usec = (current_game->deadline - now) % 1000 * 1000;
      tvp = &tv;
    }

    FD_ZERO(&rfds);
    FD_SET(0, &rfds);
    r = select(1, &rfds, NULL, NULL, tvp);
    if (r < 0 && errno == EINTR)
      continue;
    if (r < 0)
      break;
    if (r > 0 && !pump_input())
      break;
  }
  finish(0);
}
