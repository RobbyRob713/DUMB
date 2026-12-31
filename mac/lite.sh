#!/bin/bash
# Run on the Apple Silicon host from this branch. Never contacts the Pi.
set -euo pipefail
cd "$(dirname "$0")/.."

die() { echo "Mac Lite: $*" >&2; exit 1; }
[[ "$(uname -sm)" == "Darwin arm64" ]] || die "Run on the Apple Silicon Mac."
[[ "$(id -u)" != 0 ]] || die "Run as your normal Mac user, not root."
brain=/Volumes/BRAIN
docker_local() { docker --context desktop-linux "$@"; }
compose() { docker_local compose --project-name dumb-mac-lite --env-file /dev/null -f compose.mac.yaml "$@"; }

mounted_brain() {
    [[ -d "$brain" ]] && [[ "$(df -Pk "$brain" | awk 'END {print $NF}')" == "$brain" ]]
}
local_desktop() {
    command -v docker >/dev/null || die "Docker CLI not installed."
    [[ -z "${DOCKER_HOST:-}" ]] || die "Unset DOCKER_HOST before using Mac Lite."
    [[ "$(docker context inspect desktop-linux --format '{{.Endpoints.docker.Host}}')" == "unix://$HOME/.docker/run/docker.sock" ]] ||
        die "Expected the local Docker Desktop Unix socket."
    [[ "$(docker_local info --format '{{.OperatingSystem}}')" == "Docker Desktop" ]] ||
        die "Run Docker Desktop on this Mac first."
    docker_local info --format '{{.OSType}}/{{.Architecture}}' | grep -Ex 'linux/(arm64|aarch64)' >/dev/null ||
        die "Expected an ARM64 Linux Docker daemon."
}
inspect() {
    echo "=== Mac hardware ==="
    uname -sm
    sysctl hw.memsize hw.ncpu vm.swapusage
    memory_pressure -Q || true
    echo "=== BRAIN ==="
    if mounted_brain; then
        df -h "$brain"
        diskutil info "$brain" | grep -E 'Volume Name|Mount Point|File System Personality|Protocol|Device Location|Solid State|Disk Size|Volume Free Space' || true
    else
        echo "BRAIN is not mounted at $brain"
    fi
    echo "=== Docker Desktop (read only) ==="
    if (local_desktop); then
        docker_local version --format 'Server={{.Server.Version}}'
        docker_local compose version
        docker_local info --format 'VM RAM bytes={{.MemTotal}} CPUs={{.NCPU}} cgroup={{.CgroupVersion}} memoryLimit={{.MemoryLimit}} swapLimit={{.SwapLimit}}'
        docker_local system df
        compose ps -a
    else
        echo "Docker Desktop unavailable or not local. Nothing started."
    fi
    echo "Check Docker Desktop Settings > Resources / VM resources > Disk image location manually."
}
preflight() {
    local min_gib=$1 disk_dir disk_file free_kib
    mounted_brain || die "BRAIN must actually be mounted at $brain."
    # The operator must copy the ACTIVE disk image path from Docker Desktop.
    # A file on BRAIN alone cannot prove Docker is actively using that file.
    [[ -n "${DUMB_MAC_DISK_IMAGE:-}" && -f "$DUMB_MAC_DISK_IMAGE" && ! -L "$DUMB_MAC_DISK_IMAGE" ]] ||
        die "Set DUMB_MAC_DISK_IMAGE to the active Docker Desktop disk image file on BRAIN."
    disk_dir=$(cd "$(dirname "$DUMB_MAC_DISK_IMAGE")" && pwd -P)
    disk_file="$disk_dir/$(basename "$DUMB_MAC_DISK_IMAGE")"
    [[ "$disk_file" == "$brain/"* && "$(df -Pk "$disk_file" | awk 'END {print $NF}')" == "$brain" ]] ||
        die "Docker disk image must resolve to the mounted BRAIN volume."
    free_kib=$(df -Pk "$brain" | awk 'END {print $4}')
    [[ "$free_kib" =~ ^[0-9]+$ ]] && (( free_kib >= min_gib * 1024 * 1024 )) ||
        die "Need at least $min_gib GiB free on BRAIN."
    local_desktop
    [[ "$(docker_local info --format '{{.CgroupVersion}} {{.MemoryLimit}} {{.SwapLimit}}')" == "2 true true" ]] ||
        die "Docker Desktop must support cgroup v2 RAM and swap limits."
    local vm_ram vm_cpu
    vm_ram=$(docker_local info --format '{{.MemTotal}}')
    vm_cpu=$(docker_local info --format '{{.NCPU}}')
    [[ "$vm_ram" =~ ^[0-9]+$ && "$vm_cpu" =~ ^[0-9]+$ ]] &&
        (( vm_ram >= 3 * 1024 * 1024 * 1024 && vm_cpu >= 4 )) ||
        die "Configure at least 4 GiB RAM (6 GiB recommended) and 4 CPUs for Docker Desktop."
    compose config -q
}
build() {
    preflight 30
    [[ -z "$(git status --porcelain)" ]] || die "Build from a clean committed checkout."
    [[ -n "${DUMB_FRONTEND_TAG:-}" ]] || die "Set DUMB_FRONTEND_TAG to a reviewed frontend release tag."
    [[ "$(docker_local buildx inspect desktop-linux | awk '/^Driver:/{print $2; exit}')" == docker ]] ||
        die "The desktop-linux builder must use the local docker driver."
    echo "Building commit $(git rev-parse HEAD), frontend $DUMB_FRONTEND_TAG"
    git archive HEAD | docker_local buildx build --builder desktop-linux --platform linux/arm64 --target pi5-lite \
        --build-arg DUMB_FRONTEND_TAG="$DUMB_FRONTEND_TAG" --load -t dumb-mac-lite:local -
    [[ "$(docker_local image inspect dumb-mac-lite:local --format '{{.Os}}/{{.Architecture}}')" == linux/arm64 ]] ||
        die "Unexpected image architecture."
}
start() {
    preflight 10
    [[ "$(docker_local image inspect dumb-mac-lite:local --format '{{.Os}}/{{.Architecture}}')" == linux/arm64 ]] ||
        die "Build the local ARM64 image first."
    [[ -z "$(compose ps --status running -q dumb)" ]] || die "Mac Lite already running."
    rollback() { echo "Startup failed; stopping Mac Lite only." >&2; compose stop dumb; }
    trap rollback EXIT
    trap 'exit 1' INT TERM HUP
    compose up -d --no-build dumb
    for ((i=0; i<60; i++)); do
        sleep 3
        mounted_brain || die "BRAIN no longer mounted."
        cid=$(compose ps --status running -q dumb)
        [[ -n "$cid" ]] || die "Container exited; inspect logs."
        health=$(docker_local inspect --format '{{.State.Health.Status}}' "$cid")
        [[ "$health" != unhealthy ]] || die "Container unhealthy."
        if [[ "$health" == healthy ]] && curl -fsS --max-time 2 -o /dev/null http://127.0.0.1:3005/; then
            trap - EXIT INT TERM HUP
            echo "Mac Lite reports healthy. Open http://127.0.0.1:3005/"
            return
        fi
    done
    die "Dashboard startup timed out."
}
case "${1:-inspect}" in
    inspect) inspect ;;
    build) build ;;
    start) start ;;
    *) die "Usage: bash mac/lite.sh [inspect|build|start]" ;;
esac
