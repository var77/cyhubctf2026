# syntax=docker/dockerfile:1

# ---- build: generate the models (flag baked in) and compile the runner ----
FROM --platform=linux/amd64 python:3.12-slim-bookworm AS build
RUN apt-get update && apt-get install -y --no-install-recommends gcc libc6-dev \
    && rm -rf /var/lib/apt/lists/*
WORKDIR /b
COPY gen/make_models.py .
COPY src/ognir.c .
ARG FLAG=CYHUB{sample_flag_rebuild_with_your_own}
RUN FLAG="$FLAG" python3 make_models.py \
    && gcc -O2 -Wall -o ognir ognir.c

# ---- runtime: socat serves model 1 (bit oracle); model 2 stays secret ----
FROM --platform=linux/amd64 debian:bookworm-slim AS runtime
RUN apt-get update && apt-get install -y --no-install-recommends socat coreutils \
    && rm -rf /var/lib/apt/lists/* \
    && useradd -m -s /usr/sbin/nologin ctf
COPY --from=build /b/ognir       /usr/local/bin/ognir
COPY --from=build /b/gushak  /srv/gushak
COPY docker/run.sh               /srv/run.sh
RUN chmod 755 /usr/local/bin/ognir /srv/run.sh && chmod 444 /srv/gushak
USER ctf
EXPOSE 1337
CMD ["socat", "TCP-LISTEN:1337,reuseaddr,fork", "EXEC:/srv/run.sh"]
