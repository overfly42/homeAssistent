#!/usr/bin/env bash
# Apply the Docker Compose stacks under deploy/stacks/ on the sync Pi.
#
# Each directory deploy/stacks/<name>/ with a docker-compose.yaml is one stack;
# <name> is its compose project name. Config files are bind-mounted from this
# working copy, secrets from /mnt/data/<name>/ (never from the repo).
#
#   deploy/apply-stacks.sh                 apply every stack
#   deploy/apply-stacks.sh <name>...       apply only these stacks
#   deploy/apply-stacks.sh --since <rev>   apply stacks changed since <rev> and
#                                          remove stacks deleted since then
#
# post-receive calls it with --since after every push to main, from the
# freshly updated working copy. "Apply" means `up -d --force-recreate`, so
# changed config files take effect. A failing stack doesn't stop the others;
# the exit code is non-zero if any failed. Needs the docker group (or root).
set -uo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
STACKS_DIR="$REPO_DIR/deploy/stacks"

log() { printf 'apply-stacks: %s\n' "$*"; }

all_stacks() {
  local f
  for f in "$STACKS_DIR"/*/docker-compose.yaml; do
    [[ -e "$f" ]] && basename "$(dirname "$f")"
  done
}

apply=()
remove=()
case "${1:-}" in
  "")
    mapfile -t apply < <(all_stacks) ;;
  --since)
    since="${2:?--since needs a revision}"
    # deploy/stacks/<name>/... -> <name>; files directly in deploy/stacks/ are ignored.
    mapfile -t changed < <(git -C "$REPO_DIR" diff --name-only "$since" HEAD -- deploy/stacks/ \
      | awk -F/ 'NF >= 4 { print $3 }' | sort -u)
    for s in "${changed[@]}"; do
      if [[ -f "$STACKS_DIR/$s/docker-compose.yaml" ]]; then apply+=("$s"); else remove+=("$s"); fi
    done ;;
  -*)
    echo "usage: $0 [--since <rev> | <stack>...]" >&2; exit 2 ;;
  *)
    apply=("$@") ;;
esac

# `docker compose -p <name> down` must not pick up a compose file from the cwd.
cd /

rc=0
for s in "${apply[@]}" "${remove[@]}"; do
  [[ "$s" =~ ^[a-z0-9][a-z0-9_-]*$ ]] \
    || { log "invalid stack name '$s' (lowercase letters, digits, - and _ only)"; exit 2; }
done

for s in "${apply[@]}"; do
  f="$STACKS_DIR/$s/docker-compose.yaml"
  if [[ ! -f "$f" ]]; then
    log "no such stack: $s"; rc=1; continue
  fi
  log "applying $s"
  docker compose -p "$s" -f "$f" up -d --force-recreate --remove-orphans \
    || { log "FAILED: $s"; rc=1; }
done

for s in "${remove[@]}"; do
  log "removing $s (deleted from the repo)"
  docker compose -p "$s" down --remove-orphans \
    || { log "FAILED to remove $s"; rc=1; }
done

[[ ${#apply[@]} -eq 0 && ${#remove[@]} -eq 0 ]] && log "no stack changes"
exit $rc
