# gushak -- CyHub 2026
NAME  := gushak
IMAGE := cyhub-$(NAME)
PORT  ?= 1337
PLAT  := linux/amd64
FLAG  ?= CYHUB{d3cision_oracles_leak_the_flag_one_bit_at_a_time}

.PHONY: models ognir image run stop sample handout clean

# local dev: generate models (gushak + manushak) + build the runner into out/
models:
	mkdir -p out && OUT=out FLAG='$(FLAG)' python3 gen/make_models.py
ognir:
	mkdir -p out && cc -O2 -Wall -Wextra -o out/ognir src/ognir.c

image:
	DOCKER_BUILDKIT=1 docker build --platform $(PLAT) --build-arg FLAG='$(FLAG)' \
	  -f docker/Dockerfile -t $(IMAGE) .

run: image
	docker rm -f $(NAME)-run >/dev/null 2>&1 || true
	docker run -d --rm --platform $(PLAT) --name $(NAME)-run -p $(PORT):1337 $(IMAGE)

stop:
	-docker rm -f $(NAME)-run >/dev/null 2>&1

# a sample gushak with a throwaway flag, for players to develop against locally
sample: ognir
	mkdir -p sample && OUT=sample FLAG='CYHUB{this_is_a_local_sample_flag}' python3 gen/make_models.py
	rm -f sample/manushak
	@echo "sample/gushak built (fake flag); serve or: ./out/ognir sample/gushak"

# handout: a stripped, static x86-64 ELF of the runner -- nothing else. Players
# reverse it to recover the wire protocol and the model formats. No source, no
# generator, no models.
handout:
	rm -rf dist/$(NAME); mkdir -p dist/$(NAME)
	DOCKER_BUILDKIT=1 docker build --platform $(PLAT) -f docker/Dockerfile.ognir \
	  --target export --output type=local,dest=dist/$(NAME) .
	tar -C dist -czf dist/$(NAME).tar.gz $(NAME)
	@echo "handout: dist/$(NAME).tar.gz"; tar tzf dist/$(NAME).tar.gz
	@file dist/$(NAME)/ognir

clean:
	-docker rm -f $(NAME)-run >/dev/null 2>&1
	rm -rf dist sample out
