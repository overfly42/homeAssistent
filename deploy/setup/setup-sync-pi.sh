#!/usr/bin/env bash
# One-time setup of the sync Pi (local git mirror + MQTT broker).
#
# All data lives on the attached drive mounted at /mnt/data (never on the SD
# card); the script aborts if it is not a mount point.
#
# Assumes this repo is already checked out from GitHub on the sync Pi (any
# path - it only seeds the bare repo). Afterwards:
#   /mnt/data/homeAssistent.git  bare repo, push target for local development
#   /mnt/data/homeAssistent      working copy kept current by post-receive; the
#                                HA host and satellites pull from it via git://
#   /mnt/data/mosquitto          config/data for the Mosquitto container; the
#                                container itself is a Portainer stack
#                                (deploy/mosquitto/)
#   git-daemon                   serves the working copy read-only on the LAN
#   repo-push-github.timer       one-way mirror to GitHub
#
# Requires Docker (with Portainer) to already be installed on this Pi.
# Usage: sudo deploy/setup/setup-sync-pi.sh [--mqtt-user <name>] [--skip-mqtt]
#                                   [--portainer-webhook <url>]
# Env:   SYNC_USER   account that owns the repos and receives pushes over SSH
#                    (default: the user who invoked sudo)
#        GITHUB_URL  mirror target (default: this checkout's `origin`)
set -euo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
source "$REPO_DIR/deploy/setup/lib.sh"

BARE_REPO=/mnt/data/homeAssistent.git
WORK_TREE=/mnt/data/homeAssistent
SYNC_USER="${SYNC_USER:-${SUDO_USER:-}}"
MQTT_USER=homeassistant
SKIP_MQTT=0
PORTAINER_WEBHOOK=

while [[ $# -gt 0 ]]; do
  case "$1" in
    --mqtt-user) MQTT_USER="${2:?--mqtt-user needs a value}"; shift 2 ;;
    --skip-mqtt) SKIP_MQTT=1; shift ;;
    --portainer-webhook) PORTAINER_WEBHOOK="${2:?--portainer-webhook needs a URL}"; shift 2 ;;
    *) die "unknown argument: $1" ;;
  esac
done

require_root
[[ -n "$SYNC_USER" && "$SYNC_USER" != root ]] \
  || die "set SYNC_USER to the non-root account that will receive pushes"
id "$SYNC_USER" >/dev/null 2>&1 || die "user $SYNC_USER does not exist"

GITHUB_URL="${GITHUB_URL:-$(git -C "$REPO_DIR" remote get-url origin 2>/dev/null || true)}"
[[ -n "$GITHUB_URL" ]] || die "no GitHub URL: this checkout has no 'origin' - set GITHUB_URL"

mountpoint -q /mnt/data \
  || die "/mnt/data is not a mount point - mount the data drive first (fstab: UUID=..., ext4, nofail)"

command -v git >/dev/null || apt-get install -y git

# --- bare repo (seeded from this checkout) ---------------------------------
if [[ -d "$BARE_REPO" ]]; then
  log "$BARE_REPO already exists - leaving it alone"
else
  log "creating $BARE_REPO from $REPO_DIR"
  git clone --bare "$REPO_DIR" "$BARE_REPO"
  git --git-dir="$BARE_REPO" remote remove origin
fi
git --git-dir="$BARE_REPO" config receive.denyCurrentBranch ignore
if git --git-dir="$BARE_REPO" remote get-url github >/dev/null 2>&1; then
  git --git-dir="$BARE_REPO" remote set-url github "$GITHUB_URL"
else
  git --git-dir="$BARE_REPO" remote add github "$GITHUB_URL"
fi

# --- working copy ------------------------------------------------------------
if [[ -d "$WORK_TREE/.git" ]]; then
  log "$WORK_TREE already exists - leaving it alone"
else
  log "creating working copy $WORK_TREE"
  git clone "$BARE_REPO" "$WORK_TREE"
fi
# post-receive updates the working copy by fetching from its origin, so origin
# must be the bare repo (not GitHub, e.g. if the repo was cloned straight here).
git -C "$WORK_TREE" remote set-url origin "$BARE_REPO"

# --- post-receive hook -------------------------------------------------------
install -m 0755 "$REPO_DIR/deploy/git-hooks/post-receive" "$BARE_REPO/hooks/post-receive"

# The pushing user runs the hook, which writes into the working copy.
chown -R "$SYNC_USER": "$BARE_REPO" "$WORK_TREE"

# --- optional Portainer webhook (called by post-receive after each push) -----
if [[ -n "$PORTAINER_WEBHOOK" ]]; then
  log "storing Portainer webhook URL"
  install -d -m 0755 /etc/homeAssistent
  install -m 0600 -o "$SYNC_USER" /dev/null /etc/homeAssistent/portainer-webhook
  printf '%s\n' "$PORTAINER_WEBHOOK" > /etc/homeAssistent/portainer-webhook
fi

# --- systemd units -----------------------------------------------------------
log "installing systemd units"
sed "s/@SYNC_USER@/$SYNC_USER/" "$REPO_DIR/deploy/systemd/git-daemon.service" \
  > /etc/systemd/system/git-daemon.service
sed "s/@SYNC_USER@/$SYNC_USER/" "$REPO_DIR/deploy/systemd/repo-push-github.service" \
  > /etc/systemd/system/repo-push-github.service
install -m 0644 "$REPO_DIR/deploy/systemd/repo-push-github.timer" /etc/systemd/system/
systemctl daemon-reload
systemctl enable --now git-daemon.service repo-push-github.timer

# --- MQTT broker (Mosquitto in Docker, deployed as a Portainer stack) -------
if [[ $SKIP_MQTT -eq 1 ]]; then
  log "skipping MQTT broker prep (--skip-mqtt)"
else
  command -v docker >/dev/null || die "docker not found - Portainer/Docker must be installed first (or use --skip-mqtt)"
  log "preparing /mnt/data/mosquitto for the broker container"
  install -d /mnt/data/mosquitto/config /mnt/data/mosquitto/data
  install -m 0644 "$REPO_DIR/deploy/mosquitto/mosquitto.conf" /mnt/data/mosquitto/config/mosquitto.conf
  if [[ ! -f /mnt/data/mosquitto/config/passwd ]]; then
    log "creating MQTT user '$MQTT_USER' (you will be prompted for a password)"
    # Run mosquitto_passwd from the broker image so nothing is installed on the host.
    docker run --rm -it -v /mnt/data/mosquitto/config:/mosquitto/config eclipse-mosquitto:2 \
      mosquitto_passwd -c /mosquitto/config/passwd "$MQTT_USER"
  fi
  # uid/gid 1883 is the user the official image runs the broker as.
  chown -R 1883:1883 /mnt/data/mosquitto
  chmod 600 /mnt/data/mosquitto/config/passwd
fi

cat <<MSG

Sync Pi is set up. Remaining manual steps:
  - GitHub push runs as $SYNC_USER (repo-push-github.service): give that
    account an SSH key with write access to the repo (deploy key) and make
    sure GITHUB_URL is the SSH form (git@github.com:<user>/<repo>.git).
    Test: sudo -u $SYNC_USER git --git-dir=$BARE_REPO push github main
  - On your workstation: git remote add sync ssh://$SYNC_USER@<sync-pi-host>/mnt/data/homeAssistent.git
  - Satellites / HA host clone from: git://<sync-pi-host>/homeAssistent
  - git-daemon is unauthenticated and read-only: keep it LAN-only (no port
    forwarding), and never commit secrets.
  - Start the broker: in Portainer, Stacks > Add stack > Web editor, paste
    $REPO_DIR/deploy/mosquitto/docker-compose.yaml, name it 'mosquitto', deploy.
  - The MQTT password you chose goes into secrets.yaml (HA) and
    /etc/satellite/mqtt.env (satellites).
MSG
