# DUMB Mac Lite (Apple Silicon + BRAIN)

This experimental profile is an independent sibling of the Pi deployment.
It reuses the slim ARM64 Dockerfile target (named `pi5-lite`), but replaces
the Pi entrypoint with Mac Lite's cgroup checks. No SSH, router, Pi-hole,
Unbound, DNS or host service configuration is managed by this profile.

## Resource budget

| Setting | Mac Lite |
| --- | --- |
| Container RAM | 2 GiB hard limit |
| Additional container swap | None |
| CPU quota | 4 logical CPUs |
| PID/thread ceiling | 384 |
| Node.js old-space heap | 384 MiB |
| Logs | 2 files of up to 5 MiB |
| Restart | Manual |
| Published port | 127.0.0.1:3005 only |

The inherited slim image excludes bundled pgAdmin, Zilean, CLI Debrid,
Rclone and several other full-stack features. It is not a full media stack.
Start the dashboard with fresh project-specific named volumes; do not import
a full DUMB config. Trial Prowlarr with SQLite only after measuring a stable
baseline. The UI still shows unsupported options. Never enable public
tunnels, mount services or full-stack presets here.

## 1. Inspect (no changes)

On the Mac in Ghostty, first verify that BRAIN is actually mounted:

```sh
df -h /Volumes/BRAIN
```

Confirm the mount point reported is exactly /Volumes/BRAIN, not the internal
startup disk. Then clone into a new directory on BRAIN (not an existing
checkout):

```sh
git clone --single-branch -b mac-lite https://github.com/RobbyRob713/DUMB.git /Volumes/BRAIN/DUMB-mac-lite
cd /Volumes/BRAIN/DUMB-mac-lite
bash mac/lite.sh inspect
```

Inspect reports host RAM/CPU/swap, memory pressure, BRAIN filesystem/storage,
Docker Desktop version, VM resource limits and existing Docker disk usage.
It does not start containers. A missing Docker daemon or drive is reported.

## 2. Store Docker data on BRAIN

Docker Desktop stores named volumes, images and build cache in its Linux
virtual disk image. Merely cloning the repo to BRAIN does not move these.

If the active disk image is already on BRAIN, leave it alone. Otherwise back
up existing Docker volumes and workloads and use Docker Desktop's
Settings > Resources / VM resources > Disk image location to relocate it
to BRAIN. This move affects ALL existing Docker Desktop containers, not just
DUMB, and may interrupt workloads. Do not move Docker.raw manually, reset
Docker, resize the disk downward, or erase data. Keep separate backups.

Set a starting VM budget of 6 GiB RAM and 4–6 virtual CPUs if appropriate
for existing workloads on the 48 GiB Mac. These are suggested values, not
measured capacities. Container limits are narrower than this VM budget.
Check current VM disk maximum/usage, since the external-drive free-space
check alone cannot ensure space is available inside the VM. The build
also requires adequate internal disk headroom for macOS and temporary files.

Copy the actual active disk image FILE path from Desktop's settings. For
example, if the image really is there:

```sh
export DUMB_MAC_DISK_IMAGE="/Volumes/BRAIN/Docker/Docker.raw"
```

Do not use the example blindly. The script checks that this file resolves to
the mounted BRAIN filesystem, but cannot attest that Desktop is using it;
you must confirm the active location in its UI. Native named volumes keep
SQLite databases inside the Linux filesystem, not on macOS file-sharing
bind mounts. Do not unplug BRAIN while Docker is using it.

## 3. Build only (does not start the service)

Use a clean branch checkout. Choose and record the frontend release tag;
this example obtains the current official frontend release:

```sh
export DUMB_FRONTEND_TAG="$(curl -fsSL https://api.github.com/repos/nicocapalbo/dmbdb/releases/latest | python3 -c 'import json,sys; print(json.load(sys.stdin)["tag_name"])')"
printf '%s\n' "$DUMB_FRONTEND_TAG"
bash mac/lite.sh build
```

The script checks the local Docker Desktop context (not a remote engine),
ARM64, cgroup v2 memory/swap accounting, VM capacity, BRAIN mount, free
space (30 GiB minimum for building), and a clean commit. The image is
tagged dumb-mac-lite:local. The inherited build is large and network-bound;
30 GiB free is a conservative initial floor, not a guarantee. The build
does not enable a DUMB service. Do not use the default full-stack Compose.

## 4. Start manually, once ready

Close particularly memory-heavy local AI tasks if macOS reports pressure.
Keep BRAIN connected. Run:

```sh
bash mac/lite.sh start
```

The container entrypoint verifies the actual cgroup RAM, swap, CPU and PID
limits before executing main.py. Startup checks the inherited healthcheck,
dashboard response and BRAIN mount for up to about three minutes (plus
probe time). Failure stops only this project's container. A successful
startup does not guarantee continuous health. No ongoing host monitor is
installed. Open http://127.0.0.1:3005 from the Mac itself.

Inspect and stop using the same explicit context and project:

```sh
docker --context desktop-linux compose -p dumb-mac-lite --env-file /dev/null -f compose.mac.yaml ps
docker --context desktop-linux compose -p dumb-mac-lite --env-file /dev/null -f compose.mac.yaml logs --tail=80
docker --context desktop-linux compose -p dumb-mac-lite --env-file /dev/null -f compose.mac.yaml stats --no-stream
docker --context desktop-linux compose -p dumb-mac-lite --env-file /dev/null -f compose.mac.yaml stop dumb
```

Stopping preserves the named volumes; do not use down -v or prune.
The localhost-only dashboard is not directly accessible on the LAN.
No Pi changes are needed.

## 5. Optional Prowlarr trial

After 24–48 hours of stable dashboard operation, consider enabling Prowlarr
alone with SQLite from the dashboard. Watch CPU, memory, health, storage,
Mac memory pressure and DNS latency before/after. Prowlarr shares the
2 GiB container budget; no separate service is automatically started.
If there are OOM events or sustained memory pressure, stop Mac Lite and
reassess. This profile has not been runtime-validated on your Mac.
