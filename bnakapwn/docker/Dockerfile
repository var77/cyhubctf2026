# syntax=docker/dockerfile:1

# ---- builder: compile the addon, install deps, strip the shipped .node, and
#      assemble the exposed-.git leak repo (prebuilt module only, no source) ----
# Base images pinned by digest so the shipped addon and the runtime glibc are
# frozen — the reference exploit's hardcoded offsets depend on both. To refresh:
#   docker buildx imagetools inspect node:22-bookworm      --format '{{.Manifest.Digest}}'
#   docker buildx imagetools inspect node:22-bookworm-slim --format '{{.Manifest.Digest}}'
FROM --platform=linux/amd64 node:22-bookworm@sha256:452a97b71465cc1dfb61eddf8e5f3b6f156bab7de21f37d25d8a61eaccc24844 AS builder
RUN apt-get update && apt-get install -y --no-install-recommends python3 make g++ git \
    && rm -rf /var/lib/apt/lists/*
WORKDIR /src
COPY server/package.json ./server/package.json
RUN cd server && npm install --omit=dev --no-audit --no-fund
COPY addon/ ./addon/
RUN npx --yes node-gyp@10 configure build --directory=addon \
    && mkdir -p build/Release \
    && cp addon/build/Release/canon.node build/Release/canon.node \
    && cp build/Release/canon.node /canon.dev.node \
    && strip --strip-all build/Release/canon.node

# The leak repo: a tiny "vendored prebuilt" git repo holding the stripped addon
# and the launch script, nothing else — no server JS. Committed with loose
# objects (no gc/pack) and update-server-info so a dumb-HTTP .git dump
# reconstructs it.
COPY docker/leak/README.md /leak/README.md
COPY docker/run.sh /leak/run.sh
RUN set -eu; \
    mkdir -p /leak/build/Release; \
    cp /src/build/Release/canon.node /leak/build/Release/canon.node; \
    chmod +x /leak/run.sh; \
    cd /leak; \
    git init -q -b main; \
    git config user.email deploy@bnakaran.am; \
    git config user.name  "deploy bot"; \
    git add -A; \
    GIT_AUTHOR_DATE="2026-11-02T10:14:00 +0400" GIT_COMMITTER_DATE="2026-11-02T10:14:00 +0400" \
      git commit -q -m "vendor prebuilt canon.node for deploy (source in private monorepo)"; \
    git update-server-info

# ---- runtime: production image (handout is delivered over the exposed .git) --
FROM --platform=linux/amd64 node:22-bookworm-slim@sha256:be979e5523c76fa4d5ca4ebd3099078f220aa47ec39c48ad5b5df9314debd6eb AS runtime
RUN useradd -m -s /usr/sbin/nologin svc
WORKDIR /app
COPY --from=builder /src/server/node_modules ./server/node_modules
COPY --from=builder /src/build/Release/canon.node ./build/Release/canon.node
COPY server/index.js ./server/index.js
COPY server/listings.js ./server/listings.js
COPY server/tools/ ./server/tools/
COPY server/public/ ./server/public/
COPY --from=builder /leak/.git ./webroot/.git
COPY docker/boot.sh /boot.sh
COPY docker/run.sh /run.sh
COPY docker/flag.txt /flag.txt
RUN chmod 755 /boot.sh /run.sh && chown -R root:root /app && chmod 600 /flag.txt
# /flag.txt ships root:root 0600 (owner-writable, so boot.sh can rewrite it even
# under the plugin's cap_drop=ALL, where root has no DAC_OVERRIDE). At startup
# boot.sh (root) writes $FLAG, then chown root:svc + chmod 040 (readable only by
# the svc group), then drops to svc via setpriv and execs run.sh — so the app
# and any RCE run unprivileged, and FLAG never reaches node's environment.
EXPOSE 1337
ENTRYPOINT ["/boot.sh"]
