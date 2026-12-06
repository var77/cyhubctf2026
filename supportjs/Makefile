# Cyhub Support (supportjs) — CyHub 2026
#
# Two deployable parts:
#   1. the chat server  -> this Makefile (Docker, linux/amd64, like the others)
#   2. the reader bot    -> bot/reader.sh on an Apple-silicon macOS host
#                           (the iOS client in a Simulator; cannot be dockerized)
#
# The engine + reference exploit live under quickjs/ and solve/ and build with
# their own Makefile (quickjs/Makefile).

NAME    := supportjs
IMAGE   := cyhub-$(NAME)
PORT    ?= 1337
PLAT    := linux/amd64

# Shared secret between the server and the reader bot. Override at deploy time.
AGENT_TOKEN ?= dev-agent-token-change-me

.PHONY: image run stop logs clean engine

image:
	DOCKER_BUILDKIT=1 docker build --platform $(PLAT) -f docker/Dockerfile -t $(IMAGE) .

run: image
	docker rm -f $(NAME)-run >/dev/null 2>&1 || true
	docker run -d --rm --platform $(PLAT) --name $(NAME)-run \
	  -p $(PORT):1337 -e AGENT_TOKEN=$(AGENT_TOKEN) $(IMAGE)
	@echo "Cyhub Support on http://localhost:$(PORT)  (AGENT_TOKEN=$(AGENT_TOKEN))"

logs:;  docker logs $(NAME)-run 2>&1 | tail -40
stop:;  -docker rm -f $(NAME)-run >/dev/null 2>&1

# Build the embeddable engine + dev harness (for authoring/verifying the exploit).
engine:
	$(MAKE) -C quickjs

# Build the Release iphoneos handout IPA (bakes the deployed server URL).
#   make ipa SERVER_URL=https://chall.example.ctf
ipa:
	@test -n "$(SERVER_URL)" || { echo "set SERVER_URL=https://<deployed chat server>"; exit 2; }
	cd app && ./build_ipa.sh "$(SERVER_URL)"

clean:
	-docker rm -f $(NAME)-run >/dev/null 2>&1
	-$(MAKE) -C quickjs clean
