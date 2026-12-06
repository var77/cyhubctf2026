#!/bin/sh
# One connection = one fresh qemu process: fresh PAC keys, fresh layout.
#
# qemu-user has no ASLR of its own, but it derives the PIE, mmap and stack
# bases from the size of the reserved guest address space, so a random -R
# randomizes the whole layout.
r=$(od -An -N4 -tu4 /dev/urandom | tr -d ' ')
va=$(( 0x4000000000 + (r % 0x3c000000) * 0x1000 ))
QEMU="/usr/local/bin/qemu-aarch64 -cpu max -R $va -L /sysroot"

exec timeout -s KILL 320 $QEMU /home/ctf/pacman
