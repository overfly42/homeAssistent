#!/usr/bin/env bash
# One-time setup of a room satellite Pi.
#
# Assumes this repo is already checked out at /opt/homeAssistent from the
# sync Pi's mirror (git clone git://<sync-pi-host>/homeAssistent
# /opt/homeAssistent) - satellites have no internet access, so GitHub is not
# an option.
#
# Usage: sudo deploy/setup/setup-satellite.sh <room> <mqtt-broker> <mqtt-user>
#   <room>  must match a directory under rooms/ (e.g. kitchen)
# The MQTT password is read from the MQTT_PASSWORD env var, or prompted for.
set -euo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
source "$REPO_DIR/deploy/setup/lib.sh"

[[ $# -eq 3 ]] || die "usage: $0 <room> <mqtt-broker> <mqtt-user>"
ROOM="$1"
MQTT_BROKER="$2"
MQTT_USERNAME="$3"

[[ "$ROOM" =~ ^[a-z][a-z0-9_]*$ ]] || die "room must be lowercase ASCII (a-z, 0-9, _): $ROOM"

require_root
require_checkout_at_default_path
[[ -d "$REPO_DIR/rooms/$ROOM" ]] || die "rooms/$ROOM does not exist in the repo"

if [[ -z "${MQTT_PASSWORD:-}" ]]; then
  read -r -s -p "MQTT password for $MQTT_USERNAME: " MQTT_PASSWORD
  echo
fi
[[ -n "$MQTT_PASSWORD" ]] || die "empty MQTT password"

log "installing dependencies"
apt-get install -y git rsync python3-paho-mqtt

log "writing /etc/satellite/{role,mqtt.env}"
install -d -m 0755 /etc/satellite
printf 'ROOM=%s\n' "$ROOM" > /etc/satellite/role
chmod 0644 /etc/satellite/role
umask 077
printf 'MQTT_BROKER=%s\nMQTT_USERNAME=%s\nMQTT_PASSWORD=%s\n' \
  "$MQTT_BROKER" "$MQTT_USERNAME" "$MQTT_PASSWORD" > /etc/satellite/mqtt.env
chmod 0600 /etc/satellite/mqtt.env
umask 022

log "installing systemd units"
install_units satellite-deploy.service satellite-deploy.timer satellite-agent.service
systemctl enable satellite-deploy.timer

# deploy.sh syncs rooms/$ROOM + common/ into /opt/satellite/config and
# restarts satellite-agent, so run it once now instead of waiting for a
# timer tick. It exits early when the pull brought nothing new, hence the
# explicit first sync below.
log "initial config sync"
install -d /opt/satellite/config
rsync -a --delete "$REPO_DIR/rooms/$ROOM/" /opt/satellite/config/
rsync -a "$REPO_DIR/common/" /opt/satellite/config/common/

systemctl enable --now satellite-agent.service
systemctl start satellite-deploy.timer

log "done - room '$ROOM' (check: systemctl status satellite-agent)"
