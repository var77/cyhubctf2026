# syntax=docker/dockerfile:1
#
# FaceControl -- one image, used for both production and the handout (the whole
# service ships as source; there is nothing hidden to assemble).

# ---- builder: compile the two setuid helpers --------------------------------
FROM --platform=linux/amd64 node:22-bookworm-slim AS builder
RUN apt-get update && apt-get install -y --no-install-recommends gcc libc6-dev \
    && rm -rf /var/lib/apt/lists/*
WORKDIR /src
COPY docker/getflag.c docker/sbx.c ./
RUN gcc -O2 -Wall -s -o getflag getflag.c \
    && gcc -O2 -Wall -s -o sbx sbx.c

# ---- deps: production node_modules ------------------------------------------
FROM --platform=linux/amd64 node:22-bookworm-slim AS deps
WORKDIR /app/server
COPY server/package.json ./package.json
RUN npm install --omit=dev --no-audit --no-fund

# ---- runtime ----------------------------------------------------------------
FROM --platform=linux/amd64 node:22-bookworm-slim AS runtime
RUN apt-get update && apt-get install -y --no-install-recommends iptables \
    && rm -rf /var/lib/apt/lists/* \
    && groupadd -r sandbox   && useradd -r -g sandbox   -s /usr/sbin/nologin sandbox \
    && groupadd -r flagkeeper && useradd -r -g flagkeeper -s /usr/sbin/nologin flagkeeper
WORKDIR /app

COPY --from=deps    /app/server/node_modules ./server/node_modules
COPY server/index.js   ./server/index.js
COPY server/public/    ./server/public/
COPY --from=builder /src/getflag /getflag
COPY --from=builder /src/sbx     /usr/local/bin/sbx
COPY docker/entrypoint.sh /entrypoint.sh
COPY docker/flag.txt      /opt/flag.fallback

# setuid bits: getflag -> flagkeeper (reads the flag), sbx -> sandbox (runs the
# tool). Both must keep the suid bit, so the container must NOT use
# `--security-opt no-new-privileges` or a `nosuid` mount on / or /usr.
RUN chown -R root:root /app \
    && chmod 755 /entrypoint.sh \
    && chown flagkeeper:flagkeeper /getflag && chmod 4755 /getflag \
    && chown root:root             /usr/local/bin/sbx     && chmod 4755 /usr/local/bin/sbx \
    && chmod 444 /opt/flag.fallback

EXPOSE 1337
# Starts as root (entrypoint installs the flag + iptables rule), then drops to
# the `node` user to serve.
ENTRYPOINT ["/entrypoint.sh"]
