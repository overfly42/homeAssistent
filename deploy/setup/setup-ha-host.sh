#!/usr/bin/env bash
# One-time setup of the Home Assistant host's deployment plumbing.
#
# Assumes Home Assistant Core is already installed (bare metal) and this
# repo is checked out at /opt/homeAssistent from the sync Pi's mirror
# (git clone git://<sync-pi-host>/homeAssistent /opt/homeAssistent).
# Afterwards the repo-pull timer keeps the checkout current. This script does
# NOT restart/reload Home Assistant and does NOT run check_config.
#
# Usage: sudo deploy/setup/setup-ha-host.sh
set -euo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
source "$REPO_DIR/deploy/setup/lib.sh"

require_root
require_checkout_at_default_path

ORIGIN="$(git -C "$REPO_DIR" remote get-url origin 2>/dev/null || true)"
[[ -n "$ORIGIN" ]] || die "checkout has no 'origin' remote"
if [[ "$ORIGIN" == *github.com* ]]; then
  die "origin is GitHub ($ORIGIN) - clone from the sync Pi's mirror instead (see readme: Git flow)"
fi
log "origin: $ORIGIN"

git -C "$REPO_DIR" pull --ff-only

if [[ -f "$REPO_DIR/secrets.yaml" ]]; then
  log "secrets.yaml already exists - leaving it alone"
else
  install -m 0600 "$REPO_DIR/secrets.yaml.example" "$REPO_DIR/secrets.yaml"
  warn "created secrets.yaml from the example - fill in real values before starting HA"
fi

log "installing repo-pull timer"
install_units repo-pull.service repo-pull.timer
systemctl enable --now repo-pull.timer

cat <<MSG

HA host plumbing is set up. Remaining manual steps:
  - Edit $REPO_DIR/secrets.yaml (git-ignored) with real values.
  - Make sure Home Assistant's config dir is $REPO_DIR.
  - Validate before relying on it (touches the live host, so do it on purpose):
      hass --script check_config -c $REPO_DIR
  - Pulls only update files; reload/restart Home Assistant yourself to apply.
MSG
