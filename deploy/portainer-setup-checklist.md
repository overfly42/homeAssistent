# Checklist: finish the Docker/Portainer host setup

Goal: get the stacks managed by Portainer (currently only the Mosquitto MQTT
broker) running on the Docker Pi, with the sync Pi pieces they depend on in
place. Starting point: Docker and Portainer are installed and Portainer is
up to date; nothing else is configured yet.

All hostnames below are placeholders (`<docker-pi>`, `<sync-pi-host>`). Real
values, passwords and webhook URLs never go into this repo (see CLAUDE.md).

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
      - Don't pass `--portainer-webhook` yet, see step 7.
- [x] Note the MQTT password in your password manager; you need it in step 6.
- [x] Check the result:
      - `/mnt/data/homeAssistent.git` (bare repo) and `/mnt/data/homeAssistent` (working copy) exist
      - `/mnt/data/mosquitto/config/{mosquitto.conf,passwd}` exist, owned by `1883:1883`, `passwd` mode 600
      - `systemctl status git-daemon.service` is active
      - `systemctl list-timers repo-push-github.timer` is scheduled

## 2. GitHub mirror credentials

- [ ] `repo-push-github.service` runs as SYNC_USER: give that account push
      access to the GitHub repo via an SSH deploy key with write access
      (`ssh-keygen -t ed25519`, add `~/.ssh/id_ed25519.pub` under GitHub >
      repo > Settings > Deploy keys, tick "Allow write access").
- [ ] The `github` remote must use the SSH URL (`git@github.com:<user>/<repo>.git`);
      pass `GITHUB_URL=...` to the setup script or fix it afterwards with
      `git --git-dir=/mnt/data/homeAssistent.git remote set-url github <ssh-url>`.
- [ ] Test: `git --git-dir=/mnt/data/homeAssistent.git push github main` (as SYNC_USER, no sudo)

## 3. Workstation remote (on the dev machine)

- [ ] `git remote add sync ssh://<user>@<sync-pi-host>/mnt/data/homeAssistent.git`
- [ ] Test push: `git push sync main`, then check that `/mnt/data/homeAssistent`
      on the Pi shows the new commit (`git -C /mnt/data/homeAssistent log -1`).

## 4. Create the Mosquitto stack in Portainer

Portainer's "Repository" source only takes `http(s)://` URLs, and the sync Pi
only serves `git://` so far (open point). Pick one option for now:

- [ ] **Option A: Web editor (quickest, recommended to start).**
      Stacks > Add stack > Web editor, name `mosquitto`, paste
      `deploy/mosquitto/docker-compose.yaml`, deploy.
      Downside: no GitOps; compose changes have to be pasted again by hand.
- [ ] **Option B: Repository from GitHub with polling.**
      Stacks > Add stack > Repository, URL of the GitHub mirror, reference
      `refs/heads/main`, compose path `deploy/mosquitto/docker-compose.yaml`,
      name `mosquitto`, GitOps updates: **polling** (e.g. 5 min). A private
      repo needs a read-only access token, stored in Portainer only.
      Don't use the webhook with this option: it fires before the GitHub
      mirror has caught up.

## 5. Verify the broker

- [ ] Container `mosquitto` is running and stays up: `docker ps`, Portainer > Containers.
- [ ] Logs show no errors: `docker logs mosquitto`
      (typical failures: `passwd` not readable by uid 1883, `/mnt/data` not mounted).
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

## 7. Later: webhook instead of polling

Only once the stack's repository URL points at the sync Pi itself (needs an
HTTP git endpoint there, not set up yet):

- [ ] Stack > GitOps updates > mechanism **Webhook**, copy the URL.
- [ ] Store it on the sync Pi: rerun `setup-sync-pi.sh --portainer-webhook '<url>'`
      or write it to `/etc/homeAssistent/portainer-webhook` (mode 600, owner = SYNC_USER).
- [ ] Test: `curl -k -X POST "$(cat /etc/homeAssistent/portainer-webhook)"` redeploys the stack.

## 8. Optional: Portainer MCP server (read-only, on the dev machine)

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

- Changes to `deploy/mosquitto/mosquitto.conf` are **not** picked up by the
  stack: the setup script copies it once into `/mnt/data/mosquitto/config/`.
  After changing it, rerun the setup script (or copy it by hand) and restart
  the container.
- HTTP git endpoint on the sync Pi for Portainer's repository source: not set
  up yet (readme, "Open points").
