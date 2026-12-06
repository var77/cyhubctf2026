# Toolchain image: aarch64 cross compiler, the qemu and libc that get shipped, gdb.
FROM --platform=linux/amd64 ubuntu:24.04

RUN apt-get update \
    && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
        gcc-aarch64-linux-gnu libc6-dev-arm64-cross qemu-user-static gdb-multiarch make \
    && rm -rf /var/lib/apt/lists/*
