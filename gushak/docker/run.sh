#!/bin/sh
# one connection -> one bit-oracle process; a generous cap on a session
exec timeout -s KILL 120 /usr/local/bin/ognir /srv/gushak
