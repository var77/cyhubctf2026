# PAC-MAN -- CyHub 2026
#
#   make build      cross-compile in the builder image and stage the handout in dist/pacman
#   make run        serve the challenge on localhost:$(PORT) (qemu-aarch64 -cpu max)
#   make artifacts  pack dist/pacman into dist/pacman.tar.gz for players
#   make clean
#
# Everything runs in linux/amd64 containers so the dev setup matches the server.

NAME     := pacman
PLATFORM := linux/amd64
BUILDER  := cyhub-$(NAME)-builder
IMAGE    := cyhub-$(NAME)
PORT     ?= 1337
DIST     := dist/$(NAME)

DOCKER_RUN := docker run --rm --platform $(PLATFORM)

.PHONY: build builder compile image run artifacts clean

build: builder
	$(DOCKER_RUN) -u $$(id -u):$$(id -g) -v "$(CURDIR)":/chal -w /chal $(BUILDER) make compile

builder:
	docker build -q --platform $(PLATFORM) -t $(BUILDER) -f docker/builder.Dockerfile docker

# --- runs inside the builder image ---------------------------------------
CC      := aarch64-linux-gnu-gcc
STRIP   := aarch64-linux-gnu-strip
SYSROOT := /usr/aarch64-linux-gnu
CFLAGS  := -O2 -g -Wall -Wextra -march=armv8.3-a -mbranch-protection=pac-ret \
           -fPIE -fstack-protector-strong
LDFLAGS := -pie -pthread -Wl,-z,relro,-z,now

compile:
	mkdir -p out $(DIST)/runtime/sysroot/lib
	$(CC) $(CFLAGS) -o out/$(NAME) src/main.c $(LDFLAGS)
	$(STRIP) -o $(DIST)/$(NAME) out/$(NAME)
	cp /usr/bin/qemu-aarch64-static $(DIST)/runtime/qemu-aarch64
	cp -L $(SYSROOT)/lib/ld-linux-aarch64.so.1 $(SYSROOT)/lib/libc.so.6 $(DIST)/runtime/sysroot/lib/
	cp docker/Dockerfile docker/entrypoint.sh docker/run.sh docker/flag.txt $(DIST)/
	chmod +x $(DIST)/run.sh
# --------------------------------------------------------------------------

image: build
	docker build -q --platform $(PLATFORM) -t $(IMAGE) $(DIST)

run: image
	$(DOCKER_RUN) --init -it -p $(PORT):1337 $(IMAGE)

artifacts: build
	tar -C dist -czf dist/$(NAME).tar.gz $(NAME)
	@echo "handout: dist/$(NAME).tar.gz"

clean:
	rm -rf out dist
