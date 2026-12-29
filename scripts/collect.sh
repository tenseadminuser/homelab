#!/usr/bin/env bash
# collect.sh — pull the lab's current configs into a PRIVATE raw folder.
#
# The raw folder is OUTSIDE the repo on purpose: unsanitized files never touch
# the repo's working tree, so `git add .` can't publish them by accident.
# Nothing here changes the lab; every remote command is read-only.
set -euo pipefail

RAW="${HOMELAB_RAW:-$HOME/homelab-raw}"

# Proxmox access. Today this mirrors your backup script (root + id_ed25519.1).
# When your non-root admin account is live, switch PVE_USER and prefix the
# remote commands with `sudo` (NOPASSWD limited to these read commands).
PVE_USER="${PVE_USER:-root}"
PVE_KEY="${PVE_KEY:-$HOME/.ssh/id_ed25519.1}"
NODES=(proxmox-dell:192.168.0.80 proxmox-asus:192.168.0.81 proxmox-tower:192.168.0.82)
CT_NODE=192.168.0.82                # node that runs CT 120/121 (pct exec must run there)
declare -A CTS=([120]=sharkord [121]=proxy [130]=claude-ops)

# MikroTik: "hap" is an alias in ~/.ssh/config for a read-only router user
# whose group lacks the "sensitive" policy, so it can never export secrets.
ROUTER="${ROUTER:-hap}"

pve() { ssh -i "$PVE_KEY" -o BatchMode=yes -o ConnectTimeout=10 "$PVE_USER@$1" "$2"; }

umask 077                                   # raw files readable by you only
tmp="$(mktemp -d "${RAW}.new.XXXXXX")"
trap 'rm -rf -- "$tmp"' EXIT                # only ever removes this run's temp dir
mkdir -p "$tmp"/network/mikrotik "$tmp"/proxmox/{interfaces,containers,firewall} \
         "$tmp"/services/{sharkord,caddy}

echo "→ MikroTik export (RouterOS 7 hides passwords and private keys by default — never add show-sensitive)"
ssh -o BatchMode=yes -o ConnectTimeout=10 "$ROUTER" '/export terse' \
  > "$tmp/network/mikrotik/hap-config.rsc"

first_ip="${NODES[0]#*:}"
echo "→ Proxmox cluster firewall"
pve "$first_ip" 'cat /etc/pve/firewall/cluster.fw' > "$tmp/proxmox/cluster.fw"

for n in "${NODES[@]}"; do
  name="${n%%:*}" ip="${n#*:}"
  echo "→ $name network interfaces"
  pve "$ip" 'cat /etc/network/interfaces' > "$tmp/proxmox/interfaces/$name.interfaces"
done

for id in "${!CTS[@]}"; do
  echo "→ CT $id config"
  # /etc/pve is cluster-wide, so any node can read any container's config.
  pve "$first_ip" "cat /etc/pve/nodes/*/lxc/$id.conf" \
    > "$tmp/proxmox/containers/$id-${CTS[$id]}.conf"
  # Not every container has its own firewall file, so check first.
  if pve "$first_ip" "test -f /etc/pve/firewall/$id.fw"; then
    pve "$first_ip" "cat /etc/pve/firewall/$id.fw" \
      > "$tmp/proxmox/firewall/$id-${CTS[$id]}.fw"
  fi
done

echo "→ Cluster storage, backup jobs, notification routing"
# Secrets (NAS/SMTP passwords) live in /etc/pve/priv/ — this script must NEVER read it.
mkdir -p "$tmp"/proxmox/cluster "$tmp"/proxmox/backup/{bin,systemd}
for f in storage.cfg jobs.cfg notifications.cfg; do
  pve "$first_ip" "cat /etc/pve/$f" > "$tmp/proxmox/cluster/$f"
done
pve "$first_ip" 'cat /etc/vzdump.conf' > "$tmp/proxmox/cluster/vzdump.conf"

echo "→ Backup scripts and timers"
for s in host-config-backup backup-status restore-test; do
  pve "$first_ip" "cat /usr/local/sbin/$s" > "$tmp/proxmox/backup/bin/$s.sh"
done
for u in host-config-backup.service host-config-backup.timer \
         backup-status.service backup-status.timer; do
  pve "$first_ip" "cat /etc/systemd/system/$u" > "$tmp/proxmox/backup/systemd/$u"
done

echo "→ Sharkord service files (CT 120)"
pve "$CT_NODE" 'pct exec 120 -- cat /etc/systemd/system/sharkord.service' \
  > "$tmp/services/sharkord/sharkord.service"
pve "$CT_NODE" 'pct exec 120 -- cat /usr/local/bin/sharkord-ip-update.sh' \
  > "$tmp/services/sharkord/sharkord-ip-update.sh"
pve "$CT_NODE" 'pct exec 120 -- cat /home/sharkord/.config/sharkord/config.ini' \
  > "$tmp/services/sharkord/config.ini.example"

echo "→ Caddyfile (CT 121)"
pve "$CT_NODE" 'pct exec 121 -- cat /etc/caddy/Caddyfile' > "$tmp/services/caddy/Caddyfile"

# Swap in the new snapshot; keep the previous one for comparison.
if [[ -d "$RAW" ]]; then
  rm -rf -- "${RAW:?}.prev"
  mv -- "$RAW" "$RAW.prev"
fi
mv -- "$tmp" "$RAW"
echo "✓ Raw configs in $RAW (private — never commit this folder)"
