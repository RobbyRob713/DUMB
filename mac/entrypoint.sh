#!/bin/sh
set -eu
# This runs inside the Linux VM, not on the macOS host.
root=/sys/fs/cgroup
fail() { echo "Mac Lite: $*" >&2; exit 1; }
[ "$(cat "$root/memory.max")" = 2147483648 ] || fail "2 GiB RAM limit missing."
[ "$(cat "$root/memory.swap.max")" = 0 ] || fail "Zero additional container swap is required."
[ "$(cat "$root/pids.max")" = 384 ] || fail "384 PID limit missing."
awk 'NF==2 && $1!="max" && $2>0 && $1==4*$2 {ok=1} END{exit !ok}' "$root/cpu.max" ||
    fail "4 CPU quota missing."
exec python /main.py
