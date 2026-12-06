# bnakaran — vendored native module + launcher

Prebuilt `canon.node` for the rentals board. We vendor the compiled addon so the
deploy box doesn't need python/make/g++ — it just loads `build/Release/canon.node`.

- `build/Release/canon.node` — the JSON canonicalizer (linux/amd64, N-API).
- `run.sh` — container launch script.

The application source (server, UI) lives in the private monorepo, not here.
This repo only carries the built artifact and the launcher.
