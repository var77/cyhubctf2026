#!/bin/sh
SLOT=$(head -c 1024 /dev/zero | tr '\0' 'A')
cd /app
exec env -i \
  APP_SLOT="$SLOT" \
  PATH=/usr/local/bin:/usr/bin:/bin \
  NODE_ENV=production \
  PORT=1337 \
  node server/index.js
