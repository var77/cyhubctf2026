# Cyhub Support -- interactive-message engine (QuickJS 2025-04-26) + dev harness.
#
# Builds the embeddable engine (sj_engine + arena + pinned QuickJS) and a
# standalone CLI harness for authoring the interactive-message exploit on the
# same ABI the client uses.
#
#   make                 # release harness sj_harness (what the app ships)
#   make dbg             # sj_harness_dbg: + SJ_DEBUG_HELPERS (authoring only)
#   make clean
#
# Release and debug use SEPARATE object files (*.o vs *.dbg.o) so a debug build
# can never leak the addrof/read/write helpers into the release harness.
#
# IMPORTANT for the device/Simulator build of the app: compile arm64 WITHOUT
# pointer authentication (plain arm64, never arm64e) so QuickJS C-function
# pointers stay forgeable -- the whole GetFlag hijack depends on this.

VERSION   := $(shell cat VERSION)
CC        ?= clang

QJS_SRC   := quickjs.c libregexp.c libunicode.c cutils.c dtoa.c
SJ_SRC    := sj_arena.c sj_engine.c
SRC       := $(QJS_SRC) $(SJ_SRC) harness.c

DEFINES   := -DCONFIG_VERSION=\"$(VERSION)\" -D_GNU_SOURCE
WARN      := -Wall -Wno-unused-parameter -Wno-sign-compare -Wno-unused-variable
BASE      := -fno-strict-aliasing $(WARN) $(DEFINES)
REL_CFLAGS := -O2 $(BASE)
DBG_CFLAGS := -O0 -g -fno-omit-frame-pointer $(BASE) -DSJ_DEBUG_HELPERS
LDFLAGS   ?= -lm -lpthread

# Plain arm64 on Apple silicon; no arm64e, no -mbranch-protection.
ifeq ($(shell uname -m),arm64)
  REL_CFLAGS += -arch arm64
  DBG_CFLAGS += -arch arm64
endif

REL_OBJ   := $(SRC:.c=.o)
DBG_OBJ   := $(SRC:.c=.dbg.o)

.PHONY: all dbg clean
all: sj_harness

sj_harness: $(REL_OBJ)
	$(CC) $(REL_CFLAGS) -o $@ $^ $(LDFLAGS)

# Exploit-dev harness: same engine + SJ_DEBUG_HELPERS (addrof/dbg_read/dbg_write).
dbg: sj_harness_dbg
	@echo "built sj_harness_dbg (debug helpers ENABLED)"

sj_harness_dbg: $(DBG_OBJ)
	$(CC) $(DBG_CFLAGS) -o $@ $^ $(LDFLAGS)

%.o: %.c
	$(CC) $(REL_CFLAGS) -c -o $@ $<

%.dbg.o: %.c
	$(CC) $(DBG_CFLAGS) -c -o $@ $<

clean:
	rm -f $(REL_OBJ) $(DBG_OBJ) sj_harness sj_harness_dbg
