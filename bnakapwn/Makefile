# bnakapwn (Bnakaran rentals board / canon.node addon) -- CyHub 2026
NAME    := bnakapwn
IMAGE   := cyhub-$(NAME)
PORT    ?= 1337
DBGPORT ?= 1338
PLAT    := linux/amd64

.PHONY: image dev run dbg stop logs dlogs leak clean

image:
	DOCKER_BUILDKIT=1 docker build --platform $(PLAT) -f docker/Dockerfile -t $(IMAGE) .

# unstripped addon + CANON_DEBUG, for authoring the exploit
dev: image
	docker build --platform $(PLAT) -f docker/Dockerfile --target builder -t $(IMAGE)-builder .
	cid=$$(docker create --platform $(PLAT) $(IMAGE)-builder); \
	  docker cp $$cid:/canon.dev.node docker/canon.dev.node; docker rm $$cid >/dev/null
	docker build --platform $(PLAT) -f docker/Dockerfile.dev -t $(IMAGE)-dev .

run: image
	docker rm -f $(NAME)-run >/dev/null 2>&1 || true
	docker run -d --rm --platform $(PLAT) --name $(NAME)-run -p $(PORT):1337 $(IMAGE)

# debug server: unstripped, CANON_DEBUG on, realistic env slot preserved
dbg: dev
	docker rm -f $(NAME)-dbg >/dev/null 2>&1 || true
	docker run -d --rm --platform $(PLAT) --name $(NAME)-dbg -p $(DBGPORT):1337 \
	  --entrypoint sh $(IMAGE)-dev -c \
	  'cd /app && exec setpriv --reuid=svc --regid=svc --init-groups env -i CANON_DEBUG=1 APP_SLOT=$$(head -c 1024 /dev/zero | tr "\0" A) PATH=/usr/local/bin:/usr/bin:/bin NODE_ENV=production PORT=1337 node server/index.js'

logs:;  docker logs $(NAME)-run 2>&1 | tail -30
dlogs:; docker logs $(NAME)-dbg 2>&1 | tail -40
stop:;  -docker rm -f $(NAME)-run $(NAME)-dbg >/dev/null 2>&1

# Inspect the exposed-.git leak repo baked into the image (what players dump).
leak: image
	cid=$$(docker create --platform $(PLAT) $(IMAGE)); \
	  docker export $$cid | tar -tf - 'app/webroot/.git/*' 2>/dev/null | head; \
	  docker rm $$cid >/dev/null

clean:; -docker rm -f $(NAME)-run $(NAME)-dbg >/dev/null 2>&1; rm -rf dist docker/canon.dev.node
