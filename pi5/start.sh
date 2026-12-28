#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
compose() { docker compose -f compose.pi5.yaml "$@"; }
fail() { echo "$*" >&2; exit 1; }
check_dns() {
    systemctl is-active --quiet pihole-FTL.service &&
    systemctl is-active --quiet unbound.service &&
    dig +time=2 +tries=1 +short @127.0.0.1 -p 53 example.org A | grep -Eq '^[0-9]+\.' &&
    dig +time=2 +tries=1 +short @127.0.0.1 -p 5335 example.org A | grep -Eq '^[0-9]+\.'
}
[ "$(uname -m)" = aarch64 ] || fail "Run on the ARM64 Pi."
[ "$(docker context inspect --format '{{.Endpoints.docker.Host}}')" = unix:///var/run/docker.sock ] &&
    [ -z "${DOCKER_HOST:-}" ] || fail "Use the local Docker daemon."
compose config -q
running=$(compose ps -q dumb)
[ -z "$running" ] || fail "DUMB already running. No changes made."
awk '/^MemAvailable:/ { ok = $2 >= 1179648 } END {exit !ok}' /proc/meminfo ||
    fail "Need 1152 MiB available before starting."
check_dns || fail "Check native Pi-hole and Unbound DNS first."
export PUID="${PUID:-$(id -u)}" PGID="${PGID:-$(id -g)}"
[ "$PUID" != 0 ] && [ "$PGID" != 0 ] || fail "Run as a non-root Docker user."
rollback() {
    echo "Stopping the Pi Lite service after failed or interrupted startup." >&2
    compose stop dumb
}
trap rollback EXIT
trap 'exit 1' INT TERM
compose up -d --no-build dumb
for attempt in $(seq 1 60); do
    sleep 3
    check_dns || fail "DNS check failed."
    awk '/^MemAvailable:/ { ok = $2 >= 327680 } END {exit !ok}' /proc/meminfo ||
        fail "Less than 320 MiB available."
    [ -n "$(compose ps --status running -q dumb)" ] || fail "Container exited."
    if curl -fsS --max-time 2 -o /dev/null http://127.0.0.1:3005/ 2>/dev/null; then
        trap - EXIT INT TERM
        echo "DUMB UI responds. Both DNS probes passed."
        exit 0
    fi
done
fail "Dashboard startup timed out."
