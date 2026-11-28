# Checklist: finish the sync Pi / Docker host setup

Goal: get the sync Pi's git mirror running and the Docker stacks from
`deploy/stacks/` (currently only the Mosquitto MQTT broker) applied from the
repo on every push. Starting point: Docker and Portainer are installed and
Portainer is up to date; nothing else is configured yet. Portainer only
observes the stacks (readme, "Docker stacks on the sync Pi").

All hostnames below are placeholders (`<docker-pi>`, `<sync-pi-host>`). Real
values and passwords never go into this repo (see CLAUDE.md).

## 0. Preconditions

The Docker Pi **is** the sync Pi: git mirror, Portainer and the broker all
run on the same machine, so every Pi-side step below happens there.

- [x] Portainer reports the expected version:
      `curl -sk https://<docker-pi>:9443/api/system/status` returns `"Version":"2.45.4"`
- [x] Portainer UI: the local Docker environment is listed and "Up".
- [x] Data drive is mounted at `/mnt/data` and survives a reboot
      (`mountpoint /mnt/data`; fstab entry with `UUID=...`, `ext4`, `nofail`).
- [x] Check what already lives on the drive (`ls -la /mnt/data`). If an old
      `/mnt/data/mosquitto` exists, the setup script keeps its `passwd` but
      overwrites `mosquitto.conf` and chowns the whole tree to `1883:1883`.
- [x] Take stock of what is already there: `docker ps -a`, Portainer > Stacks.
      Remove or note any old/broken containers, especially anything already
      bound to port 1883 (`sudo ss -ltnp | grep 1883`), so it doesn't clash
      with the broker.
- [x] An old container named `mosquitto` (even a stopped one) blocks the
      stack, because the compose file sets `container_name: mosquitto`.
      Before removing it, check its mounts (`docker inspect mosquitto
      --format '{{json .Mounts}}'`) and keep anything worth reusing
      (password file, retained data). Then remove it, and its old stack in
      Portainer if it was deployed as one.
- [x] Containers nobody needs any more: back up their volumes/bind mounts
      if they hold data, then remove the container (or its stack) and
      prune unused images.
- [x] Containers that exist on the Pi but are not defined in this repo:
      decide per container whether to add it as a stack under `deploy/`
      or remove it as above.
      Decided: remove everything except Portainer (old Mosquitto, Grafana,
      InfluxDB, Radicale; no backup). Radicale is to be replaced by
      Nextcloud or ownCloud later (readme, "Open points").

## 1. Run the sync Pi setup script

- [x] Clone this repo from GitHub on the Pi (any path, it only seeds the bare repo).
- [x] Run it from an interactive terminal (the MQTT password prompt needs a TTY):
      `sudo SYNC_USER=<user> deploy/setup/setup-sync-pi.sh`
      - Optional: `--mqtt-user <name>` (default `homeassistant`).
- [x] Note the MQTT password in your password manager; you need it in step 6.
- [x] Check the result:
      - `/mnt/data/homeAssistent.git` (bare repo) and `/mnt/data/homeAssistent` (working copy) exist
      - `/mnt/data/mosquitto/secrets/passwd` exists, owned by `1883:1883`, mode 600
        (first run used `config/passwd`; moved in step 4)
      - `systemctl status git-daemon.service` is active
      - `systemctl list-timers repo-push-github.timer` is scheduled

## 2. GitHub mirror credentials

- [x] `repo-push-github.service` runs as SYNC_USER: give that account push
      access to the GitHub repo via an SSH deploy key with write access
      (`ssh-keygen -t ed25519`, add `~/.ssh/id_ed25519.pub` under GitHub >
      repo > Settings > Deploy keys, tick "Allow write access").
- [x] The `github` remote must use the SSH URL (`git@github.com:<user>/<repo>.git`);
      pass `GITHUB_URL=...` to the setup script or fix it afterwards with
      `git --git-dir=/mnt/data/homeAssistent.git remote set-url github <ssh-url>`.
- [x] Test: `git --git-dir=/mnt/data/homeAssistent.git push github main` (as SYNC_USER, no sudo)

## 3. Workstation remote (on the dev machine)

- [x] `git remote add sync ssh://<user>@<sync-pi-host>/mnt/data/homeAssistent.git`
- [x] Test push: `git push sync main`, then check that `/mnt/data/homeAssistent`
      on the Pi shows the new commit (`git -C /mnt/data/homeAssistent log -1`).

## 4. Apply the Mosquitto stack from the repo

The stack is defined in `deploy/stacks/mosquitto/` and started by
`deploy/apply-stacks.sh`; don't create it in Portainer.

- [ ] `christian` (SYNC_USER) is in the docker group: `id -nG` lists `docker`
      (else `sudo usermod -aG docker <user>` and log in again).
- [ ] Move the password file from the first setup run to its new place, and
      drop the old copied config:
      `sudo install -d -o 1883 -g 1883 -m 700 /mnt/data/mosquitto/secrets`
      `sudo mv /mnt/data/mosquitto/config/passwd /mnt/data/mosquitto/secrets/passwd`
      `sudo rm -r /mnt/data/mosquitto/config`
- [ ] Push the repo to the sync Pi (`git push sync main` on the workstation).
      The old hook still runs once: it updates the working copy but doesn't
      apply stacks.
- [ ] Reinstall the hook and rerun the setup script so it matches the repo:
      `sudo SYNC_USER=<user> /mnt/data/homeAssistent/deploy/setup/setup-sync-pi.sh`
      (keeps the existing repos and password file).
- [ ] Apply the stacks once by hand: `/mnt/data/homeAssistent/deploy/apply-stacks.sh`
- [ ] From now on a push that changes `deploy/stacks/<name>/` recreates that
      stack; the output shows in the pusher's terminal.

## 5. Verify the broker

- [ ] Container `mosquitto` is running and stays up: `docker ps`; Portainer lists the
      stack `mosquitto` as "Limited" (created outside Portainer - expected).
- [ ] Logs show no errors: `docker logs mosquitto`
      (typical failures: `passwd` not readable by uid 1883, `/mnt/data` not mounted;
      `chown: ... Read-only file system` lines are expected, the config is mounted read-only).
- [ ] Port is listening: `sudo ss -ltnp | grep 1883`
- [ ] Authenticated round trip works (two terminals):
      `docker exec -it mosquitto mosquitto_sub -u <mqtt-user> -P '<password>' -t test/#`
      `docker exec -it mosquitto mosquitto_pub -u <mqtt-user> -P '<password>' -t test/hello -m ok`
- [ ] Anonymous access is rejected:
      `docker exec -it mosquitto mosquitto_pub -t test/hello -m no` fails with "not authorised".
- [ ] Reboot the Pi once and check the broker comes back on its own.

## 6. Hand out the MQTT credentials

- [ ] Home Assistant host: broker host/user/password in `secrets.yaml` (git-ignored).
- [ ] Each satellite: `/etc/satellite/mqtt.env` (mode 600).

## 7. Optional: Portainer MCP server (read-only, on the dev machine)

Lets Claude Code read Portainer state. The official `portainer-mcp` is
deprecated but still published; match its minor version to Portainer.

- [ ] Portainer > My account > Access tokens: create a token (ideally for a
      dedicated, non-admin user).
- [ ] Register it in **local** scope (stays out of the repo; don't use
      `--scope project`, `.mcp.json` is not git-ignored):
      ```bash
      claude mcp add portainer --scope local \
        -e PORTAINER_URL=https://<docker-pi>:9443 \
        -e PORTAINER_API_KEY=<token> \
        -e PORTAINER_READ_ONLY=1 \
        -e PORTAINER_NO_PROXY=1 \
        -e PORTAINER_TLS_VERIFY=0 \
        -e PORTAINER_PROFILES=BASE,DOCKER,GITOPS \
        -- uvx --from "mcp-portainer~=2.45.0" mcp-portainer
      ```
- [ ] Requires `uv` on the dev machine; restart Claude Code afterwards.

## Known gaps

- A stack is only recreated when its folder changes. A newer image under the
  same tag (e.g. `eclipse-mosquitto:2`) is not pulled automatically: run
  `docker compose -p <name> -f deploy/stacks/<name>/docker-compose.yaml pull`
  and apply it again.
