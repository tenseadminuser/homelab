#!/usr/bin/env bash
# backup-status — one place to check BOTH backups (guest vzdumps + host configs).
# Install as /usr/local/sbin/backup-status on every node; run on any node.
#
#   backup-status           print the table
#   backup-status --alert   print, and mail root (-> Proton) only if something is wrong
#
# The --alert run is the "dead man's switch": failed jobs already email you, but
# a job that silently never ran sends nothing. This catches that.
set -uo pipefail

STORAGE="${BS_STORAGE:-nietonas-backup}"
MNT="${BS_MNT:-/mnt/pve/$STORAGE}"
MAX_AGE_H="${MAX_AGE_H:-26}"
WARN_PCT=85
alert=0; [[ ${1:-} == --alert ]] && alert=1

now=$(date +%s)
problems=()
out=()
# shellcheck disable=SC2059  # add() is a printf wrapper; formats are literals at call sites
add()  { out+=("$(printf "$@")"); }
fmt_age() { local h=$(( (now - $1) / 3600 )); if (( h < 48 )); then echo "${h}h"; else echo "$((h / 24))d"; fi; }

# newest file in $1 matching extended regex $2 -> "epoch name"
newest() { find "$1" -maxdepth 1 -type f -regextype posix-extended -regex "$2" \
             -printf '%T@ %f\n' 2>/dev/null | sort -nr | head -1; }

if ! mountpoint -q "$MNT"; then
  problems+=("$STORAGE is not mounted on $(hostname -s)")
fi

add "%-28s %-8s %s" "ITEM" "AGE" "NEWEST FILE"
add "%-28s %-8s %s" "----" "---" "-----------"

# Guests: every non-template VM/CT in the cluster, so new guests show up automatically.
while read -r vmid name; do
  [[ -z $vmid ]] && continue
  line=$(newest "$MNT/dump" ".*/vzdump-(lxc|qemu)-$vmid-[0-9_-]+\.(tar|vma)(\.zst|\.gz|\.lzo)?")
  if [[ -z $line ]]; then
    add "%-28s %-8s %s" "guest $vmid ($name)" "NONE" "-"; problems+=("guest $vmid ($name): no backup")
    continue
  fi
  ts=${line%%.*}; file=${line#* }
  add "%-28s %-8s %s" "guest $vmid ($name)" "$(fmt_age "$ts")" "$file"
  (( now - ts > MAX_AGE_H * 3600 )) && problems+=("guest $vmid ($name): newest backup is $(fmt_age "$ts") old")
done < <(pvesh get /cluster/resources --type vm --output-format json \
         | python3 -c 'import json,sys
for r in sorted(json.load(sys.stdin), key=lambda r: r["vmid"]):
    if not r.get("template"): print(r["vmid"], r.get("name", "?"))')

# Host configs: one folder per cluster node.
while read -r node; do
  [[ -z $node ]] && continue
  line=$(newest "$MNT/hostcfg/$node" ".*/hostcfg-$node-.*\.tar\.gz\.gpg")
  if [[ -z $line ]]; then
    add "%-28s %-8s %s" "hostcfg $node" "NONE" "-"; problems+=("hostcfg $node: no backup")
    continue
  fi
  ts=${line%%.*}; file=${line#* }
  add "%-28s %-8s %s" "hostcfg $node" "$(fmt_age "$ts")" "$file"
  (( now - ts > MAX_AGE_H * 3600 )) && problems+=("hostcfg $node: newest backup is $(fmt_age "$ts") old")
done < <(pvesh get /cluster/resources --type node --output-format json \
         | python3 -c 'import json,sys
for r in sorted(json.load(sys.stdin), key=lambda r: r["node"]): print(r["node"])')

# Failed vzdump tasks in the last MAX_AGE_H hours (any node).
while read -r line; do
  [[ -n $line ]] && problems+=("vzdump task failed: $line")
done < <(pvesh get /cluster/tasks --output-format json | python3 -c "import json,sys,time
cut = time.time() - $MAX_AGE_H * 3600
for t in json.load(sys.stdin):
    if t.get('type') == 'vzdump' and t.get('starttime', 0) > cut and t.get('status') not in (None, 'OK'):
        print(t.get('node'), time.strftime('%Y-%m-%d %H:%M', time.localtime(t['starttime'])), t.get('status'))")

# NAS space.
read -r _ _ _ total used _ pct _ < <(pvesm status --storage "$STORAGE" 2>/dev/null | awk 'NR==2')
if [[ -n ${pct:-} ]]; then
  pct=${pct%\%}; pct=${pct%%.*}
  add ""
  add "NAS %s: %s GiB used of %s GiB (%s%%)" "$STORAGE" "$((used / 1048576))" "$((total / 1048576))" "$pct"
  (( pct >= WARN_PCT )) && problems+=("$STORAGE is ${pct}% full")
fi

printf '%s\n' "${out[@]}"
echo
if (( ${#problems[@]} )); then
  printf '✗ %s\n' "${problems[@]}"
  if (( alert )); then
    { printf '%s\n' "${problems[@]}"; echo; printf '%s\n' "${out[@]}"; } \
      | mail -s "[$(hostname -s)] BACKUP PROBLEM: ${#problems[@]} item(s)" root
  fi
  exit 1
fi
echo "✓ All backups newer than ${MAX_AGE_H}h, no failed jobs."
