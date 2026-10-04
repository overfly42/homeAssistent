# Shared helpers for deploy/setup/*.sh - sourced, not executed.

REPO_DIR_DEFAULT=/opt/homeAssistent

log()  { printf '==> %s\n' "$*"; }
warn() { printf 'WARNING: %s\n' "$*" >&2; }
die()  { printf 'ERROR: %s\n' "$*" >&2; exit 1; }

require_root() {
  [[ $EUID -eq 0 ]] || die "run as root (sudo $0 ...)"
}

# The systemd units in deploy/systemd/ hardcode /opt/homeAssistent, so the
# checkout the script is run from has to live there.
require_checkout_at_default_path() {
  [[ "$REPO_DIR" == "$REPO_DIR_DEFAULT" ]] \
    || die "checkout is at $REPO_DIR, but the systemd units expect $REPO_DIR_DEFAULT - move/clone it there first"
}

install_units() {
  local unit
  for unit in "$@"; do
    install -m 0644 "$REPO_DIR/deploy/systemd/$unit" "/etc/systemd/system/$unit"
  done
  systemctl daemon-reload
}
