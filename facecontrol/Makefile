# FaceControl -- CyHub 2026
NAME  := facecontrol
IMAGE := cyhub-$(NAME)
PORT  ?= 1337
PLAT  := linux/amd64

# Production needs the key, the flag, and the sandbox network isolation.
FLAG ?= CYHUB{local_test_flag}
CAPS := --cap-add=NET_ADMIN

.PHONY: image run stop logs clean

image:
	DOCKER_BUILDKIT=1 docker build --platform $(PLAT) -f docker/Dockerfile -t $(IMAGE) .

# Local run. Pass your key:  make run DEEPSEEK_API_TOKEN=sk-...
run: image
	docker rm -f $(NAME)-run >/dev/null 2>&1 || true
	docker run -d --rm --platform $(PLAT) --name $(NAME)-run \
	  $(CAPS) -p $(PORT):1337 \
	  -e DEEPSEEK_API_TOKEN="$(DEEPSEEK_API_TOKEN)" \
	  -e FLAG="$(FLAG)" \
	  $(IMAGE)
	@echo "facecontrol on http://localhost:$(PORT)/"

logs:;  docker logs $(NAME)-run 2>&1 | tail -40
stop:;  -docker rm -f $(NAME)-run >/dev/null 2>&1

# No handout: FaceControl is a live black-box target. Nothing to package.

clean:; -docker rm -f $(NAME)-run >/dev/null 2>&1; rm -rf dist
