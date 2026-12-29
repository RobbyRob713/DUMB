#!/bin/bash
# First deployment only. Run from a clean checkout on Apple Silicon.
set -euo pipefail
cd "$(dirname "$0")/.."
target=${1:?Supply user@pi-host}
[[ "$target" != -* && "$target" == *@* ]] || exit 2
remote=(ssh -o ConnectTimeout=10 -o ServerAliveInterval=15)
if [[ -n "${2:-}" ]]; then remote+=(-i "$2"); fi
remote+=("$target")
[[ $(uname -sm) == 'Darwin arm64' ]] || { echo 'Use an Apple Silicon Mac.'; exit 1; }
[[ -z $(git status --porcelain) ]] || { echo 'Use a clean checkout.'; exit 1; }
docker buildx version
docker info --format '{{.OSType}}/{{.Architecture}}' | grep -Ex 'linux/(arm64|aarch64)'
docker compose -f compose.pi5.yaml config -q
echo "Checking $target before building..."
"${remote[@]}" 'bash -se' <<'PI'
set -uo pipefail
trap 'echo "Pi preflight failed at $BASH_COMMAND" >&2' ERR
test "$(uname -m)" = aarch64
grep -aq 'Raspberry Pi 5' /proc/device-tree/model
test "$(id -u)" != 0
command -v dig curl tar
systemctl is-active pihole-FTL unbound
for p in 53 5335; do
    dig +tries=1 +time=3 +short @127.0.0.1 -p "$p" example.org A | grep -E '^[0-9]+\.'
done
test -z "${DOCKER_HOST:-}"
test "$(docker context inspect --format '{{.Endpoints.docker.Host}}')" = unix:///var/run/docker.sock
docker compose version
test "$(docker info --format '{{.CgroupVersion}}')" = 2
# The root cgroup lacks memory.swap.max. Check the daemon managing Lite.
test "$(docker info --format '{{.MemoryLimit}} {{.SwapLimit}}')" = "true true"
free -m
awk '/^MemAvailable:/ {ok=$2>=1179648} END{exit !ok}' /proc/meminfo
df -h /
test ! -e "$HOME/dumb-pi5"
test -z "$(docker ps -aq --filter label=com.docker.compose.project=dumb-pi5)"
test -z "$(docker volume ls -q --filter label=com.docker.compose.project=dumb-pi5)"
test -z "$(docker image ls -q dumb-pi5:local)"
PI

tag=$(curl -fsSL https://api.github.com/repos/nicocapalbo/dmbdb/releases/latest |
    python3 -c 'import json,sys; print(json.load(sys.stdin)["tag_name"])')
echo "Building $(git rev-parse HEAD), frontend $tag"
git archive HEAD | docker buildx build --platform linux/arm64 --target pi5-lite \
    --build-arg DUMB_FRONTEND_TAG="${tag:?Missing release}" --load -t dumb-pi5:local -
docker image inspect dumb-pi5:local --format '{{.Architecture}}' | grep -x arm64
bytes=$(docker image inspect dumb-pi5:local --format '{{.Size}}')
expected=$(docker image inspect dumb-pi5:local --format '{{.Id}}')
available=$("${remote[@]}" 'root=$(docker info --format "{{.DockerRootDir}}") && df -Pk "$root" | awk "NR==2 {print \$4}"')
[[ $available =~ ^[0-9]+$ ]] && ((available*1024 > 3*bytes+2147483648)) ||
    { echo 'Check free space on the Pi Docker filesystem.'; exit 1; }
echo 'Transferring ARM64 image over SSH...'
docker save dumb-pi5:local | "${remote[@]}" 'docker load'
[[ $("${remote[@]}" 'docker image inspect dumb-pi5:local --format "{{.Id}}"') == "$expected" ]] ||
    { echo 'Transferred image ID mismatch.'; exit 1; }
git archive HEAD compose.pi5.yaml pi5/start.sh |
    "${remote[@]}" 'mkdir -m 700 ~/dumb-pi5 && tar -xf - -C ~/dumb-pi5'

report=$(mktemp "$HOME/dumb-pi5-benchmark.XXXXXX")
echo "Saving results to $report"
"${remote[@]}" 'cd ~/dumb-pi5 && bash -se' <<'PI' | tee "$report"
set -uo pipefail
compose() { docker compose -f compose.pi5.yaml "$@"; }
probe() {
    local port result
    for port in 53 5335; do
        result=$(dig +time=2 +tries=1 @127.0.0.1 -p "$port" example.org A)
        echo "$result" | awk -v p="$port" '
            /status: NOERROR/ {ok=1}
            $4=="A" && $5~/^[0-9]+\./ {answer=1}
            /Query time:/ {ms=$4}
            END {if(!ok || !answer || ms=="")exit 1; printf "dns%s=%sms ",p,ms}'
    done
    awk '/^MemAvailable:/ {ram=int($2/1024)}
        /^SwapTotal:/ {s=$2} /^SwapFree:/ {s-=$2}
        END{printf "available=%dMiB swap_used=%dMiB\n",ram,s/1024; exit (ram<320)}' /proc/meminfo
}
echo 'Baseline (warm-cache probes)'
for i in {1..5}; do probe; sleep 1; done
start=$SECONDS
sh pi5/start.sh
trap 'echo "Benchmark failed. Stopping Lite."; compose stop dumb' EXIT
trap 'exit 1' INT TERM HUP
echo "Dashboard startup including checks: $((SECONDS-start))s"
cid=$(compose ps -q dumb)
test -n "$cid"
# Confirm kernel enforcement in the actual container before accepting the run.
pid=$(docker inspect --format '{{.State.Pid}}' "$cid")
group=$(awk -F: '$1=="0"{print $3}' "/proc/$pid/cgroup")
test -n "$group"
test "$(cat "/sys/fs/cgroup$group/memory.max")" = 805306368
test "$(cat "/sys/fs/cgroup$group/memory.swap.max")" = 0
for i in {1..30}; do
    printf '%ss ' "$((SECONDS-start))"
    probe
    curl -fsS --max-time 3 -o /dev/null http://127.0.0.1:3005/
    docker stats --no-stream --format 'cpu={{.CPUPerc}} mem={{.MemUsage}} pids={{.PIDs}}' "$cid"
    sleep 3
done
test "$(docker inspect --format '{{.State.Health.Status}}' "$cid")" = healthy
probe
trap - EXIT INT TERM HUP
echo 'Idle benchmark passed. Lite remains running.'
PI
echo "Open a tunnel using the same SSH identity and -L 3005:127.0.0.1:3005 to $target"
