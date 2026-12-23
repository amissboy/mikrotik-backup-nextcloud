#!/usr/bin/env bash
# mikrotik-backup.sh - Back up MikroTik RouterOS configs over SSH and upload them to Nextcloud (WebDAV).
#
#  * text export (.rsc) of every router, uploaded only when the config actually changed
#  * optional encrypted binary backup (.backup)
#  * local copies with retention, upload with a Nextcloud app password (no full account password)
#
# Usage:  mikrotik-backup.sh [-c /etc/mikrotik-backup.conf] [-n]   (-n = dry run, no upload)
# https://github.com/amissboy/mikrotik-backup-nextcloud  -  MIT License

set -euo pipefail

CONF=/etc/mikrotik-backup.conf
DRY_RUN=0
while getopts "c:n" opt; do
  case "$opt" in
    c) CONF=$OPTARG ;;
    n) DRY_RUN=1 ;;
    *) echo "usage: $0 [-c config] [-n]" >&2; exit 2 ;;
  esac
done

[[ -r "$CONF" ]] || { echo "config not readable: $CONF" >&2; exit 2; }
# shellcheck source=/dev/null
source "$CONF"

: "${ROUTERS:?ROUTERS is empty}"
: "${NC_URL:?}" "${NC_USER:?}" "${NC_APP_PASSWORD:?}"
NC_DIR=${NC_DIR:-MikroTik}
LOCAL_DIR=${LOCAL_DIR:-/var/backups/mikrotik}
KEEP_DAYS=${KEEP_DAYS:-30}
SSH_KEY=${SSH_KEY:-/root/.ssh/id_ed25519}
EXPORT_CMD=${EXPORT_CMD:-/export terse}
BINARY_BACKUP=${BINARY_BACKUP:-no}
BACKUP_PASSWORD=${BACKUP_PASSWORD:-}

SSH_OPTS=(-i "$SSH_KEY" -o BatchMode=yes -o ConnectTimeout=15 -o StrictHostKeyChecking=accept-new)
STAMP=$(date +%Y-%m-%d_%H%M)
DAV="${NC_URL%/}/remote.php/dav/files/${NC_USER}"
FAILED=0

log() { echo "[$(date '+%F %T')] $*"; }

dav_mkdir() {
  # MKCOL returns 405 when the folder already exists - that is fine.
  local code
  code=$(curl -sS -o /dev/null -w '%{http_code}' -u "$NC_USER:$NC_APP_PASSWORD" -X MKCOL "$DAV/$1") || true
  [[ "$code" == 201 || "$code" == 405 ]] || { log "MKCOL $1 -> HTTP $code"; return 1; }
}

dav_put() {
  local file=$1 remote=$2
  if (( DRY_RUN )); then log "dry-run: would upload $file -> $remote"; return 0; fi
  curl -fsS -u "$NC_USER:$NC_APP_PASSWORD" -T "$file" "$DAV/$remote" -o /dev/null
}

if (( ! DRY_RUN )); then
  dav_mkdir "$NC_DIR" || exit 1
fi

# ROUTERS: one router per line ->  name  host  [port]  [user]
while read -r name host port user; do
  [[ -z "${name:-}" || "$name" == \#* ]] && continue
  port=${port:-22}
  user=${user:-backup}
  dir="$LOCAL_DIR/$name"
  mkdir -p "$dir"
  chmod 700 "$LOCAL_DIR" "$dir"

  log "$name ($user@$host:$port)"
  tmp=$(mktemp)
  if ! ssh "${SSH_OPTS[@]}" -p "$port" "$user@$host" "$EXPORT_CMD" </dev/null | tr -d '\r' >"$tmp"; then
    log "  ERROR: export failed"; rm -f "$tmp"; FAILED=1; continue
  fi
  if [[ ! -s "$tmp" ]]; then
    log "  ERROR: empty export"; rm -f "$tmp"; FAILED=1; continue
  fi

  # The first line holds the export date ("# ... by RouterOS ..."); ignore it when comparing.
  changed=1
  if [[ -f "$dir/last.rsc" ]] && diff -q <(sed '1{/by RouterOS/d}' "$tmp") <(sed '1{/by RouterOS/d}' "$dir/last.rsc") >/dev/null; then
    changed=0
  fi

  if (( changed )); then
    cp "$tmp" "$dir/${name}_${STAMP}.rsc"
    if (( ! DRY_RUN )); then dav_mkdir "$NC_DIR/$name" || { FAILED=1; rm -f "$tmp"; continue; }; fi
    if dav_put "$dir/${name}_${STAMP}.rsc" "$NC_DIR/$name/${name}_${STAMP}.rsc"; then
      # Remember this version only after a real upload, so a failed upload is retried on the next run.
      if (( ! DRY_RUN )); then
        cp "$tmp" "$dir/last.rsc"
        log "  config changed -> uploaded ${name}_${STAMP}.rsc"
      fi
    else
      log "  ERROR: upload failed"; FAILED=1
    fi
  else
    log "  no config change"
  fi
  rm -f "$tmp"

  if [[ "$BINARY_BACKUP" == yes ]]; then
    bname="hermit-auto"
    if [[ -n "$BACKUP_PASSWORD" ]]; then
      save="/system backup save name=$bname password=\"$BACKUP_PASSWORD\""
    else
      save="/system backup save name=$bname dont-encrypt=yes"
    fi
    if ssh "${SSH_OPTS[@]}" -p "$port" "$user@$host" "$save" </dev/null >/dev/null \
       && sleep 3 \
       && scp -q "${SSH_OPTS[@]}" -P "$port" "$user@$host:$bname.backup" "$dir/${name}_${STAMP}.backup"; then
      if (( ! DRY_RUN )); then dav_mkdir "$NC_DIR/$name" || true; fi
      dav_put "$dir/${name}_${STAMP}.backup" "$NC_DIR/$name/${name}_${STAMP}.backup" \
        && log "  binary backup uploaded" || { log "  ERROR: binary upload failed"; FAILED=1; }
    else
      log "  ERROR: binary backup failed"; FAILED=1
    fi
  fi

  find "$dir" -type f \( -name '*.rsc' -o -name '*.backup' \) ! -name last.rsc -mtime +"$KEEP_DAYS" -delete
done <<< "$ROUTERS"

exit $FAILED
