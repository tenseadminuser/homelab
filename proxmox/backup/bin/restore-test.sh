#!/usr/bin/env bash
# restore-test — prove a guest's newest NAS backup actually restores and boots.
# Install as /usr/local/sbin/restore-test. Run it on the node that owns TARGET_STORAGE.
#
#   restore-test <source-vmid> <temp-vmid> <target-storage> [unit-to-check] [path-to-check]
#   restore-test 120 9120 local-lvm sharkord /home/sharkord/.config/sharkord
#
# Safety: the copy gets a new MAC (--unique), NO network (so it can't clash with
# the live guest's IP), onboot off, and a "restoretest-" hostname. The destroy
# step refuses to touch any guest whose hostname doesn't start with that prefix.
set -euo pipefail

SRC="${1:?source vmid}"; TMP="${2:?temp vmid}"; TARGET="${3:?target storage}"
UNIT="${4:-}"; CHECK_PATH="${5:-}"
STORAGE="${RT_STORAGE:-nietonas-backup}"
PREFIX="restoretest-"

die() { echo "✗ $*" >&2; exit 1; }
[[ $SRC != "$TMP" ]] || die "temp id must differ from source id"
pvesh get /cluster/nextid --vmid "$TMP" >/dev/null 2>&1 || die "ID $TMP is already in use"
pvesm status --storage "$TARGET" >/dev/null 2>&1 || die "storage $TARGET not available on $(hostname -s)"

archive=$(pvesm list "$STORAGE" --content backup --vmid "$SRC" | awk 'NR>1{print $1}' | sort | tail -1)
[[ -n $archive ]] || die "no backup of $SRC on $STORAGE"
echo "→ Newest backup: $archive"

start=$(date +%s)
echo "→ Restoring to CT $TMP on $TARGET"
pct restore "$TMP" "$archive" --storage "$TARGET" --unique 1
pct set "$TMP" --hostname "$PREFIX$SRC" --onboot 0
nets=$(pct config "$TMP" | grep -oE '^net[0-9]+' | paste -sd, || true)
[[ -n $nets ]] && pct set "$TMP" --delete "$nets"      # no network: no IP clash with the live CT
restored=$(date +%s)

echo "→ Starting CT $TMP"
pct start "$TMP"
state=""
for _ in $(seq 1 30); do
  state=$(pct exec "$TMP" -- systemctl is-system-running 2>/dev/null || true)
  [[ $state == running || $state == degraded ]] && break
  sleep 2
done
booted=$(date +%s)

ok=1
echo; echo "== Checks =="
echo "systemd state: ${state:-unknown}   (degraded is normal: there's no network)"
[[ $state == running || $state == degraded ]] || ok=0
pct exec "$TMP" -- systemctl --failed --no-legend --plain || true
if [[ -n $UNIT ]]; then
  u=$(pct exec "$TMP" -- systemctl is-active "$UNIT" 2>/dev/null || true)
  echo "unit $UNIT: $u"; [[ $u == active ]] || ok=0
fi
if [[ -n $CHECK_PATH ]]; then
  if pct exec "$TMP" -- test -e "$CHECK_PATH"; then
    echo "path $CHECK_PATH: $(pct exec "$TMP" -- du -sh "$CHECK_PATH" | cut -f1)"
  else echo "path $CHECK_PATH: MISSING"; ok=0; fi
fi

result=$([[ $ok == 1 ]] && echo PASS || echo FAIL)
echo; echo "== Result: $result =="
echo "Restore took $((restored - start)) s, boot $((booted - restored)) s."
echo "Row for the runbook's restore log:"
echo "| $(date +%F) | CT $SRC → $TMP on $(hostname -s)/$TARGET | $(basename "${archive#*:}") | $((restored - start)) s + $((booted - restored)) s | $result |"

echo
read -rp "Destroy test CT $TMP now? [y/N] " a
if [[ $a =~ ^[Yy]$ ]]; then
  h=$(pct config "$TMP" | awk '/^hostname:/{print $2}')
  [[ $h == "$PREFIX"* ]] || die "CT $TMP hostname is '$h', not $PREFIX*: refusing to destroy"
  pct stop "$TMP" >/dev/null 2>&1 || true
  pct destroy "$TMP" --purge 1
  echo "✓ CT $TMP destroyed"
else
  echo "Left CT $TMP running. Destroy later with: pct stop $TMP && pct destroy $TMP --purge 1"
  echo "(Until then, the nightly 'all guests' job will back it up too.)"
fi
[[ $ok == 1 ]]
