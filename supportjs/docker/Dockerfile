# syntax=docker/dockerfile:1
#
# Cyhub Support — chat server image (the message broker only).
#
# The flag is NOT in this image and never reaches this container: it lives in
# the reader device's Keychain and is only reachable through code execution
# inside the iOS client. This container is just the shared chat/auth/queue
# server. It needs AGENT_TOKEN at runtime (the shared secret the reader bot
# authenticates the support side with).
#
# Base pinned by digest for reproducibility (same slim image bnakapwn uses).
FROM --platform=linux/amd64 node:22-bookworm-slim@sha256:be979e5523c76fa4d5ca4ebd3099078f220aa47ec39c48ad5b5df9314debd6eb AS runtime
RUN useradd -m -s /usr/sbin/nologin svc
WORKDIR /app

COPY server/package.json ./server/package.json
RUN cd server && npm install --omit=dev --no-audit --no-fund

COPY server/index.js  ./server/index.js
COPY server/store.js  ./server/store.js

RUN chown -R root:root /app
USER svc
ENV NODE_ENV=production PORT=1337
EXPOSE 1337
CMD ["node", "server/index.js"]
