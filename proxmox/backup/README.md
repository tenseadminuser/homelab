# Backups

Two kinds of backup, one nightly routine, one status check, all on a NAS over NFS.

| What | Tool | Where | Retention |
|---|---|---|---|
| Every VM/CT (selection "all", so new guests are included automatically) | vzdump, snapshot mode, zstd | `nietonas-backup:backup` → `dump/` | 14 daily, 8 weekly, 12 monthly |
| Each node's config (`/etc`, `/etc/pve`, `/var/lib/pve-cluster`, crontabs, `/root/.ssh`, `/usr/local`) | [`bin/host-config-backup.sh`](bin/host-config-backup.sh), GPG public-key encrypted | `hostcfg/<node>/` on the same export | 120 days, always ≥ 14 newest |

## Schedule

| Time | Job | Runs on |
|---|---|---|
| 04:00 | `host-config-backup.timer` | every node |
| 04:15 | vzdump job `nightly-all` | every node, for its own guests |
| 08:30 | `backup-status.timer` (`--alert`) | proxmox-dell |
| quarterly | [`bin/restore-test.sh`](bin/restore-test.sh) | a node *other than* the guest's |

**No overlap:** `host-config-backup` takes vzdump's own global lock (`/var/run/vzdump.lock`), so on any node the two can never run at the same time. Whichever starts second waits.

**Alerting:** failed backup jobs and a failed host-config run email the admin through the cluster's notification system. Successful runs stay quiet. A daily status check emails if any backup is older than 26 h, so a job that silently never ran still gets noticed.

## Definitions

Storage (NFS, no credentials stored in the cluster; the NAS share has one NFS rule per node IP, squashes every client user to a single NAS account, and is protected by daily Btrfs snapshots that the nodes cannot reach):
```bash
pvesm add nfs nietonas-backup --server 192.168.0.142 --export /volume1/pve-backups \
  --content backup --options vers=4.1
```

Backup job:
```bash
pvesh create /cluster/backup --id nightly-all --schedule 04:15 --all 1 \
  --storage nietonas-backup --mode snapshot --compress zstd \
  --prune-backups 'keep-daily=14,keep-weekly=8,keep-monthly=12' \
  --repeat-missed 1 --notification-mode notification-system \
  --notes-template '{{guestname}} on {{node}}' --enabled 1
```

Notification routing (backup **failures** only; everything else unchanged):
```bash
pvesh set /cluster/notifications/matchers/all-to-proton \
  --match-field exact:type=vzdump --invert-match 1
pvesh create /cluster/notifications/matchers/backup-failures --target proton-smtp \
  --mode all --match-field exact:type=vzdump --match-severity error
```

The live versions of these definitions are in [`../cluster/`](../cluster/) (`storage.cfg`, `jobs.cfg`, `notifications.cfg`), pulled from the cluster by `scripts/lab-sync.sh`. Secrets stay in `/etc/pve/priv/`, which is never collected and is blocked by the pre-commit hooks.

## Restore test log

| Date | Test | Archive | Restore + boot | Result |
|---|---|---|---|---|
