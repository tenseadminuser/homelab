#!/usr/bin/env bash
# host-config-backup — back up THIS node's configuration to NietoNAS,
# encrypted to your GPG public key. Install as /usr/local/sbin/host-config-backup.
#
#   host-config-backup                 scheduled run (systemd timer)
#   host-config-backup "pre-upgrade"   manual run before a risky change; the
#                                      word ends up in the file name
#
# Why it runs on the node: a laptop can't be a reliable nightly scheduler.
# Only the PUBLIC key is on the node, so a stolen node can't read old backups.
# It shares vzdump's global lock, so it never overlaps a vzdump on this node.
set -uo pipefail

STORAGE="${HOSTCFG_STORAGE:-nietonas-backup}"
MNT="${HOSTCFG_MNT:-/mnt/pve/$STORAGE}"
RECIPIENT="${HOSTCFG_RECIPIENT:-/etc/homelab-backup/recipient.asc}"
LOCK="${HOSTCFG_LOCK:-/var/run/vzdump.lock}"   # same lock vzdump uses
LOCK_WAIT_S=$((3 * 3600))                       # vzdump's own default is 180 min
KEEP_DAYS=120                                   # delete archives older than this...
KEEP_MIN=14                                     # ...but always keep the newest 14
# shellcheck disable=SC2206
PATHS=(${HOSTCFG_PATHS:-/etc /etc/pve /var/lib/pve-cluster /var/spool/cron/crontabs /root/.ssh /usr/local})

host="$(hostname -s)"
tag="$(printf '%s' "${1:-scheduled}" | tr -cs 'A-Za-z0-9_-' '-' | sed 's/^-*//; s/-*$//' | cut -c1-40)"
tag="${tag:-manual}"
stamp="$(date +%Y-%m-%d_%H%M%S)"
dest="$MNT/hostcfg/$host"
out="$dest/hostcfg-$host-$stamp-$tag.tar.gz.gpg"
tmp="$out.partial"
errlog="$(mktemp)"

log()  { logger -t host-config-backup -- "$*"; echo "$*"; }
fail() {
  log "FAILED: $*"
  rm -f -- "$tmp"
  { echo "host-config-backup on $host failed: $*"; echo; tail -n 20 "$errlog"; } \
    | mail -s "[$host] host-config backup FAILED" root
  rm -f -- "$errlog"
  exit 1
}

# --- pre-flight ---------------------------------------------------------------
pvesm status --storage "$STORAGE" >/dev/null 2>&1 || fail "storage $STORAGE unknown or inactive"
mountpoint -q "$MNT"                      || fail "$MNT is not mounted (NAS down?)"
[[ -s $RECIPIENT ]]                       || fail "recipient key $RECIPIENT missing"
command -v gpg >/dev/null                 || fail "gpg not installed (apt install gnupg)"
mkdir -p -- "$dest"                       || fail "cannot create $dest"

# --- wait for vzdump to finish (and block it while we run) ----------------------
exec 9>>"$LOCK"
if ! flock -n 9; then
  log "vzdump is running on $host; waiting for the global lock"
  flock -w "$LOCK_WAIT_S" 9 || fail "timed out waiting for $LOCK"
fi

# --- archive + encrypt ---------------------------------------------------------
log "backing up ${PATHS[*]} -> $out"
# --one-file-system keeps /etc from descending into /etc/pve (listed on its own).
tar --create --gzip --file - --one-file-system --warning=no-file-changed \
    "${PATHS[@]}" 2>"$errlog" \
  | gpg --batch --yes --quiet --recipient-file "$RECIPIENT" \
        --output "$tmp" --encrypt 2>>"$errlog"
st=("${PIPESTATUS[@]}")
(( st[0] <= 1 )) || fail "tar exited ${st[0]}"          # 1 = a file changed while read: OK
(( st[1] == 0 )) || fail "gpg exited ${st[1]}"
size=$(stat -c %s -- "$tmp" 2>/dev/null || echo 0)
(( size > 10240 )) || fail "archive suspiciously small ($size bytes)"
mv -- "$tmp" "$out" || fail "could not rename $tmp"
log "OK: $(basename "$out") ($((size / 1024)) KiB)"

# --- retention -----------------------------------------------------------------
# Only this node's folder, only our own file pattern, never the newest KEEP_MIN.
mapfile -t old < <(find "$dest" -maxdepth 1 -name "hostcfg-$host-*.tar.gz.gpg" -printf '%T@ %p\n' \
                   | sort -nr | tail -n +$((KEEP_MIN + 1)) | cut -d" " -f2-)
for f in "${old[@]}"; do
  if [[ -n $(find "$f" -maxdepth 0 -mtime +"$KEEP_DAYS") ]]; then
    rm -f -- "$f" && log "pruned $(basename "$f")"
  fi
done
find "$dest" -maxdepth 1 -name '*.partial' -mmin +1440 -delete   # leftovers from crashed runs
rm -f -- "$errlog"
