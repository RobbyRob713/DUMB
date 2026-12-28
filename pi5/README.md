# DUMB Lite for Raspberry Pi 5 (2 GB)

Experimental ARM64 target for a host already running native Pi-hole and Unbound.
Keep the standard Dockerfile final stage and docker-compose.yml for full installs.
Use **only compose.pi5.yaml** for this profile. The default Compose file still
launches the upstream full image.

## What's included

Start with the dashboard and API. Metrics history and the ffprobe monitor are
off. The build skips the bundled pgAdmin, system_stats, Zilean, CLI Debrid,
Rclone, Zurg setup and offline docs artifacts. It retains the shared runtime
base, so allow substantial disk space. No GPU or FUSE access, host networking,
public ports or elevated capabilities are requested.

This is a management-first setup. After baseline measurements, try **one**
optional service such as Prowlarr with SQLite through the dashboard. Its
/prowlarr directory has a dedicated volume. Skip PostgreSQL, local streaming,
transcoding, mount services and full presets. The UI still lists full-stack
options. Enabling unsupported services may fail or exhaust the container limit.
Keep backups of the named volumes and never import a full DUMB configuration.

## 1. Build on an ARM64 Mac with Docker Buildx

Make a clean checkout. Keep all credentials and runtime files outside it.
This uses the same frontend release lookup pattern as the upstream build.
Record the printed tag to reproduce that choice on later builds.

```sh
git clone --single-branch -b pi5-lite https://github.com/RobbyRob713/DUMB.git DUMB-pi5
cd DUMB-pi5
tag=$(curl -fsSL https://api.github.com/repos/nicocapalbo/dmbdb/releases/latest | python3 -c 'import json,sys; print(json.load(sys.stdin)["tag_name"])')
echo "$tag"
docker buildx build --platform linux/arm64 --target pi5-lite \
  --build-arg DUMB_FRONTEND_TAG="${tag:?Missing frontend release}" \
  --load -t dumb-pi5:local .
```

After a successful build, set PI to your SSH destination. Verify the Pi's
address and host key after any reinstall. Transfer the image and deployment
files from this same checkout.

```sh
PI=user@raspberrypi.local
ssh "$PI" 'mkdir -p ~/dumb-pi5/pi5 && df -h /'
docker save dumb-pi5:local | ssh "$PI" 'docker load'
scp compose.pi5.yaml "$PI:dumb-pi5/"
scp pi5/start.sh "$PI:dumb-pi5/pi5/"
```

## 2. Start on the Pi

Requires 64-bit Linux, local Docker Engine with Compose v2 and cgroup v2
memory/swap accounting, a non-root Docker user, dig, curl and systemd.
The host must already answer A queries on loopback ports 53 and 5335.
The script leaves router, DNS, DHCP and host service settings alone.

```sh
cd ~/dumb-pi5
sh pi5/start.sh
docker compose -f compose.pi5.yaml stats --no-stream
```

The script requires 1152 MiB available upfront. During dashboard startup it
checks DNS and 320 MiB minimum available memory every few seconds, for up to
60 attempts. A failure requests a stop of just this service. Probes end when
the UI responds. These checks cannot guarantee ongoing DNS availability or
validate filtering, upstream selection or LAN clients. No automatic restart
after reboot. Run the script again manually.

## 3. Open from the Mac

```sh
ssh -N -L 3005:127.0.0.1:3005 "$PI"
```

Visit http://127.0.0.1:3005 in Safari while the tunnel is open. Complete
account setup. Start with optional services disabled. Watch memory during
onboarding and initial indexing. The 768 MiB limit, zero swap, 1.5 CPUs and
192 PID ceiling are initial budgets, not measured requirements. Check
`free -h`, `docker stats` and DNS from another device before and after
enabling anything. Stop if DNS slows down, memory falls below 320 MiB or
the container runs out of memory.

## Stop and inspect on the Pi

```sh
cd ~/dumb-pi5
docker compose -f compose.pi5.yaml logs --tail=80
docker compose -f compose.pi5.yaml down
dig @127.0.0.1 example.org
dig @127.0.0.1 -p 5335 example.org
```

Named volumes survive down. Do not add -v unless deliberately deleting data.
