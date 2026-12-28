#!/bin/sh
set -eu
# Fail closed if Docker ignored the requested memory or swap limits.
root=/sys/fs/cgroup
if [ "$(cat "$root/memory.max")" != 805306368 ] ||
   [ "$(cat "$root/memory.swap.max")" != 0 ]; then
    echo "Pi Lite requires cgroup v2, 768 MiB RAM limit and zero swap." >&2
    exit 1
fi
exec python /main.py
