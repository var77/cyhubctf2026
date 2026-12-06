FROM --platform=linux/amd64 ubuntu:24.04

RUN apt-get update \
    && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends socat \
    && rm -rf /var/lib/apt/lists/* \
    && useradd -m -s /usr/sbin/nologin ctf

# The exact qemu, loader and libc used on the server.
COPY runtime/qemu-aarch64 /usr/local/bin/qemu-aarch64
COPY runtime/sysroot/     /sysroot/
COPY pacman run.sh        /home/ctf/
COPY entrypoint.sh        /entrypoint.sh
COPY flag.txt             /opt/flag.fallback
RUN chmod 755 /usr/local/bin/qemu-aarch64 /home/ctf/pacman /home/ctf/run.sh /entrypoint.sh \
    && chmod 444 /opt/flag.fallback \
    && ln -s /tmp/flag.txt /flag.txt

WORKDIR /home/ctf
EXPOSE 1337

# In production: docker run -e FLAG='CYHUB{...}' ...
# The entrypoint (root) writes the flag, scrubs $FLAG, then drops to ctf.
# /tmp must be writable (e.g. --read-only --tmpfs /tmp:size=16m,mode=1777).
ENTRYPOINT ["/entrypoint.sh"]
