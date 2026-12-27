# Incident 2026-12-16: proxmox-tower root filesystem went read-only (SATA connection fault)

**Status:** Resolved (follow-ups #2, #5, #6 still open as of 2026-12-22) · **Severity:** Medium (node management lost for ~20 h; no data loss; Sharkord stayed up apart from two short planned shutdowns)
**Node:** proxmox-tower (192.168.0.82) · **Cluster:** 3 nodes (proxmox-dell .80, proxmox-asus .81, proxmox-tower .82)

## Summary

At about 02:56 on 2026-12-16, the SATA link to proxmox-tower's **boot disk** (Intel 320 160 GB, serial `PEPR216000F3160DGN`) started failing writes with ATA bus errors. The kernel then switched the root filesystem to **read-only**, and the cluster filesystem service (`pmxcfs` / `pve-cluster`) stopped. As a result, the node's web UI (8006) stopped answering and Proxmox management of the node failed. The node still counted as a cluster member, and its containers (CT 120 Sharkord, CT 121 Caddy) **kept running**, because their disks live on the ZFS mirror `tank`, not on the boot disk.

The problem was found that evening during unrelated VLAN work, when the node's web UI was unreachable. It was fixed by **reseating the existing SATA data cable and power plug**. **No hardware was replaced: same disks, same SATA cable, same power plug.** While the case was open, the Crucial M500 (one half of `tank`) briefly lost its connection, leaving `tank` degraded. Reseating its connectors brought it back, ZFS resilvered automatically, and a full scrub finished with 0 errors.

## Impact

| Area | Impact |
|---|---|
| Sharkord (CT 120) / Caddy (CT 121) | **Stayed up all day.** Down only for two short, planned shutdowns (~22:30 and ~22:45) |
| proxmox-tower web UI / API | Down from ~02:56 to ~22:35 (`pveproxy` stuck waiting on the dead `pmxcfs`) |
| Cluster | Stayed quorate (3 votes); config changes on the tower impossible while `pmxcfs` was down |
| Data | **No loss.** Only cache files lost writes: `/var/cache/apt/*pkgcache.bin` (rebuilt) and one rrdcached journal file (a gap in the node's graphs) |
| `tank` (ZFS mirror) | Degraded for ~20 min after the first repair (M500 disconnected); resilvered 30.4 MB, 1 checksum error repaired, scrub clean |

## Timeline (local time, America/Phoenix)

| Time | Event |
|---|---|
| 02:56 | Kernel logs `ATA bus error`, `interface fatal error`, `SError {10B8B LinkSeq DevExch}` on the boot disk's link; it keeps resetting and slowing to **1.5 Gbps / UDMA/33**. Writes fail; ext4 aborts its journal; **root remounted read-only**. `pmxcfs`: "commit transaction failed: disk I/O error", cluster connection stopped |
| ~21:33 | During VLAN plan Stage 4 (switch 802.1Q change), `https://192.168.0.82:8006` is unreachable; .80 and .81 are fine. First suspicion: switch port 1 VLAN settings |
| ~21:36 | `pvecm status` shows 3 votes, so the network is fine. Ping failures turn out to be the Proxmox firewall dropping ICMP |
| ~21:40 | `ss -tlnp` shows `LISTEN 4097 4096 *:8006`: `pveproxy`'s queue of waiting connections is full and nothing is being accepted |
| ~21:47 | `pve-cluster` journal shows **disk I/O error** at 02:56 |
| ~21:53 | Confirmed: `/` is `emergency_ro`; `touch` fails with "Read-only file system" |
| 22:02–22:16 | **Data protection:** full root-filesystem archives of CT 120/121 taken with `lxc-attach … tar` onto `/mnt/tower-backup` (separate disk), copied to proxmox-dell, sha256 verified; container configs and `.fw` files copied from `/etc/pve` on proxmox-dell; clean copy of Sharkord's data taken with the service stopped |
| ~22:16 | `120.conf` / `121.conf` show `rootfs: tank:subvol-…`: the containers' disks are on ZFS `tank`, **not** on the boot disk. The leftover `unused0: local-lvm:…` copies are on the boot disk |
| ~22:19 | Kernel log + SMART: no media errors (Reallocated 0, Uncorrectable 0, wear indicator at 100), but `UDMA_CRC_Error_Count = 66` and SError 10B8B/DevExch. **Diagnosis: SATA connection (cable/power/port), not the flash storage** |
| ~22:30 | Shutdown #1; **SATA data cable reseated** (same cable). Boot: root `rw`, cluster quorate, web UI back, containers running |
| ~22:38 | Follow-up check: the boot disk (now `ata1`) still had 3 link exceptions during early boot; the **Crucial M500 was not detected** (`ata2: SATA link down`), so `tank` was **DEGRADED** on the Samsung PM863a alone |
| ~22:45 | Shutdown #2; **connectors reseated again (same SATA cable, same power plug)**, M500 connections checked |
| 22:47 | All 4 SATA disks link up once, **0 exceptions / resets**. `tank` resilvered 30.4 MB in <1 s with 0 errors; 1 CKSUM on the M500 repaired from the mirror |
| 22:49 | `zpool clear` + `zpool scrub tank`: **0 errors**. Incident resolved |
| 23:14 | Post-check: `pve-root` filesystem state `clean` (fsck ran on the 22:32 boot); no leftover `unused0` volumes on `local-lvm` |

## Root cause

> **Updated 2026-12-27:** the recurrence on 2026-12-23 showed the real root cause was the **failing Intel 320 boot disk**. See "Root cause (recurrence)" below. The original analysis is kept as written on Dec 16.

**A poorly seated SATA connection on proxmox-tower** (data and/or power at the connector). It caused link errors on the boot disk, failed writes, and an automatic read-only remount of `/`, which took `pmxcfs` and the web UI down with it.

Evidence:
- **Link-level errors, not media errors:** `ATA bus error`, SError `10B8B` (signal corruption), `LinkSeq`, `DevExch` (the device disappeared and reappeared), and the link repeatedly slowed down.
- **The disk reported no bad blocks:** sense key `Aborted Command`, never `Medium Error`.
- **SMART:** reallocated 0, uncorrectable 0, wear indicator at 100, but **CRC errors 66** (transfer errors on the cable).
- **Reseating with identical hardware fixed it:** no disk, cable or power plug was replaced.

**Contributing factor:** a single power lead feeding several disks makes one loose connector affect more than one disk. When the case was opened, the M500 also lost its connection, which suggests nearby or shared connectors are easy to disturb.

**Not the cause:** the VLAN/switch change (Stage 4). It only made the existing failure visible. The errors started at 02:56, before any switch work.

## Recurrence 2026-12-23 (boot disk failed; tower rebuilt 2026-12-26; closed 2026-12-27)

| Time | Event |
|---|---|
| before 04:15 | Root on proxmox-tower most likely went read-only overnight: the 04:15 `nightly-all` job **failed for CT 120/121** and sent a failure email, the **only alert that got through** |
| evening | Root on proxmox-tower went read-only again; node rebooted, then the boot disk's **SATA data cable was replaced with a new one** |
| 22:16:46 | Same pattern on `ata1` / sda (`PEPR216000F3160DGN`): `interface fatal error, connection status changed`, SError `10B8B LinkSeq DevExch`, hard link reset, link down to 1.5 Gbps / UDMA/33, `Aborted Command` write failures, aborted ext4 journal, `/` remounted read-only (`emergency_ro`) |
| 22:20 | CT 120/121 running, `tank` healthy, `/etc/pve` readable. SMART on sda: realloc 0, uncorrectable 0, **CRC still 66** (no new CRC errors) |
| 22:23 | Erick: reboot was **before** the cable swap; boot disk is on a **shared power lead**; **no alert email arrived**. Next: own PSU lead + different mobo SATA port |
| 22:51 | After new cable + different mobo port + own power lead: **boot disk `PEPR216000F3160DGN` no longer detected, burnt smell**. Disk considered dead. Tower down; CT 120/121 offline; `tank` disks untouched. Next: inspect power leads/PSU for heat damage, copy `/etc/pve/nodes/proxmox-tower` from a surviving node, rebuild tower on a new boot disk and `zpool import tank` |
| 23:05–00:36 | Configs saved on dell (`/root/tower-recovery/`), `pvecm delnode proxmox-tower` done; cleanup of tower's 2 old keys in `/etc/pve/priv/authorized_keys` + old node folder given. PVE reinstalled on an old 500 GB laptop HDD as stopgap, but its SMART self-test log showed **read failures on every test** → not used, tower not joined. **New 120 GB SATA SSD ordered, arriving Dec 24.** Sharkord offline until rebuild |
| Dec 24 23:03 | PVE installed on new **Inland 256 GB SSD** (`IB25ADL0256S00992`), SMART PASSED; `zpool import` shows `tank` ONLINE (not yet imported) |
| Dec 26 21:33 | Tower **rejoined cluster** (`pvecm add 192.168.0.80`; 3 nodes, quorate), `tank` imported with `-f`, `tower-backup` remounted, CT 120/121 configs restored from `/root/tower-recovery/`, **Sharkord back up**. Fresh SSH host keys + new root password (no keys restored). Next: reinstall per-node alerting + host-config backup from dell, test, lab-sync |

### Root cause (recurrence): the Intel 320 boot disk itself was failing

**The boot disk, Intel 320 160 GB `PEPR216000F3160DGN` (~2011, 21,000+ power-on hours), was failing in its own electronics.** It kept dropping off the SATA link until it died with a burnt smell and was no longer detected, not even in the BIOS.

Evidence, by elimination:
- **Data cable ruled out:** the same errors came back right after the boot disk's SATA cable was **replaced with a new one**.
- **Motherboard port and power lead ruled out:** after moving to a **different motherboard SATA port** and its **own PSU power lead** (no splitter), the drive was no longer detected at all. The power plug showed no heat damage, and the other four disks on the same PSU and controller stayed healthy.
- **The drive was the source:** the burnt smell came from the Intel 320 itself, and it disappeared from the BIOS.
- **Same signature as Dec 16:** `DevExch` / `connection status changed` (the device vanishing from the link), with **no new CRC errors** (still 66). The drive was dropping off the bus, not receiving corrupted data. That points at the drive's own controller or power circuitry rather than the cable.

**Updated reading of Dec 16:** reseating only made the symptoms go away for a week. The Intel 320 was most likely already failing then, and a loose connection was at most a contributing factor. In hindsight, "fixed by reseating, no parts replaced" was weak evidence for a cable cause.

**Contributing factor (detection):** root went read-only overnight before 04:15, but **no alert was sent**. The postfix queue and the journal live on the failing root disk, and smartd stayed quiet because CRC didn't change. Only the backup job's failure email (sent by another path) got through. Fixed by follow-up #9 (`peer-watch`).

**Resolution:** tower rebuilt on a new Inland 256 GB SSD (`IB25ADL0256S00992`), fresh PVE 9.3.1, rejoined the cluster, `tank` imported intact. No guest data lost.

## What went well
- **Containers were already off the boot disk** (moved to `tank` in the earlier storage plan), so Sharkord kept running and its data was never at risk from the boot disk.
- **The ZFS mirror** absorbed the M500 dropping out and repaired itself with a resilver and scrub.
- **Data was secured before any reboot:** two verified off-node copies plus the configs.
- **Diagnosis came from logs, not guesses:** `ss`, the `pve-cluster` journal, the kernel log for that time window, and SMART narrowed it from "network / VLAN" to "web service" to "disk" to "SATA link".

## What to improve / follow-ups

| # | Action | Why |
|---|---|---|
| 1 | ✅ **Done 2026-12-18:** `smartd` email (CRC, reallocated, pending), ZFS ZED email (pool degraded, scrub results), and a kernel-log watch (`sata-watch`) on all three nodes, via Proton SMTP. See `guides/disk-alerting.md` | The failure started at 02:56 and went unnoticed for ~19 h |
| 2 | ✅ **Closed 2026-12-27:** no longer applies, because the watched boot disk died 2026-12-23 and was replaced (smartd `-R 199!` still watches every disk, including the new SSD). Original item: **Baseline recorded 2026-12-18** (see disk map). `smartd -R 199!` now mails on any CRC change, so no manual checks. Mark done ~2026-12-25 if no CRC-change mail arrives | A rising CRC count means the connection is going bad again |
| 3 | ✅ **Done 2026-12-18:** scrub runs 2nd Sunday 00:24 via `/etc/cron.d/zfsutils-linux`; ZED mails every scrub result (`ZED_NOTIFY_VERBOSE=1`) | Catches silent errors early |
| 4 | ✅ **Done (checked 2026-12-16):** no `unused0` entries on CT 120/121 and `local-lvm` is empty. Ongoing rule: put new guests on `tank` or `nvme-lvm`, not the boot disk | A boot-disk failure then never touches guest data |
| 5 | ✅ **Done 2026-12-26 (forced):** Intel 320 boot disk died 2026-12-23; tower rebuilt on Inland 256 GB SSD `IB25ADL0256S00992`. Original item: **Plan to retire the Intel 320 as boot disk** (~2011 SSD, 21,000+ power-on hours). Open 2026-12-22: no viable replacement drive chosen yet | Healthy today, but old. Its replacement can be planned now instead of rushed later |
| 6 | ✅ **Done (reported 2026-12-27):** cable hygiene completed. Original item: **Cable hygiene in the tower:** replace the boot disk's SATA data cable (the one that failed was only reseated); label each disk by serial; avoid splitters or daisy chains where possible; secure cables so working inside the case doesn't disturb neighbours | Two disks were affected by connector problems in one evening |
| 7 | ✅ **Done 2026-12-20:** rescue copies deleted (`/root/tower-rescue/` on proxmox-dell, `/mnt/tower-backup/rescue/` on the tower), right after the first restore test PASS (#8). The protected pre-NAS vzdump baseline on `tower-backup` is kept | Don't confuse old copies with real backups |
| 8 | ✅ **Done 2026-12-20:** job `nightly-all` (all guests, 04:15, retention 14/8/12) + nightly encrypted host-config backups (04:00) to NietoNAS, failure-only email tested; **restore test PASS**: CT 120 restored on proxmox-asus/local-lvm in 30 s + 8 s boot, `sharkord` active, data folder 40 MB. See `guides/proxmox-backups.md` | So recovery never depends on a manual rescue again |
| 9 | ✅ **Done 2026-12-27:** `peer-watch` on all three nodes, each checking the other two every 5 min (SSH, writable `/` incl. write + fsync, `/etc/pve`), alert after 2 failures, 6 h repeats, RECOVERED mail. End-to-end test passed (2 PROBLEM + 2 RECOVERED emails). See `guides/disk-alerting.md` §5. Original item: **Off-box health check (new 2026-12-23):** another node (e.g. proxmox-dell) checks every 5 min that tower's `/` is writable (`ssh tower findmnt -no OPTIONS /`) and that it answers, and mails if not | On Dec 23 root went read-only and **no alert arrived**: Postfix's queue and the journal live on the failing root disk, and CRC didn't change so smartd stayed quiet |

## Disk map (proxmox-tower, after the fix: identify by serial, `sdX` names can change)

| Serial | Model | Role | SMART baseline 2026-12-18 01:21 |
|---|---|---|---|
| `IB25ADL0256S00992` | Inland SATA SSD 256 GB | **Boot disk since 2026-12-24 rebuild** | New: 0 h, realloc 0, uncorrectable 0, SMART PASSED |
| `PEPR216000F3160DGN` | Intel 320 160 GB | **DEAD 2026-12-23 (burnt, removed).** Was boot disk (LVM `pve`: root, swap, `local-lvm`) | CRC **66** (all from the incident), realloc 0, 21,261 h |
| `CVPR2080019K160DGN` | Intel 320 160 GB | `tower-backup` (`/mnt/tower-backup`) | CRC 0, realloc 0, 18,315 h |
| `14190C20C158` | Crucial M500 240 GB | `tank` mirror member | CRC **2** (likely the incident disconnect), realloc 0, pending 0, 41,686 h |
| `S2TWNX0J101827` | Samsung PM863a 240 GB | `tank` mirror member | CRC **139**, realloc **20**, reported-uncorrectable (187) **2250**: all unchanged since smartd's first log entry 2026-10-11, so historic (used drive). Pending 0, wear 99, 32,296 h. Weakest disk in `tank`; first candidate for replacement |
| `26050609621000011` | FIKWOT FX991 1 TB NVMe | `nvme-lvm` | Media errors 0, error log 0 |

Rule: these are the "before" values. Any `smartd` mail about attribute 5 or 199 means a value moved from here. A rising 199 means a cable/connector problem; a rising 5 means the flash itself is wearing out.

## Useful commands from this incident

```bash
# Is root read-only? Is the cluster filesystem alive?
findmnt -no OPTIONS /
timeout 5 ls /etc/pve >/dev/null && echo OK || echo HUNG
# Web UI stuck? (Recv-Q at or near the backlog = not accepting connections)
ss -tlnp | grep 8006
# Kernel disk/link errors in a time window
journalctl -k --since "YYYY-MM-DD HH:MM" --until "YYYY-MM-DD HH:MM" | grep -iE "ata|sd[a-z]|i/o error|ext4"
# Which files were hit (inode numbers from the EXT4 messages)
debugfs -R "ncheck <inode> <inode>" /dev/mapper/pve-root
# Disk → port → model
for d in /sys/block/sd*; do echo "$(basename $d) $(readlink -f $d | grep -o 'ata[0-9]*') $(cat $d/device/model)"; done
# SMART essentials
smartctl -A /dev/sdX | grep -iE "Reallocated|Pending|Uncorrect|CRC|Wear"
# Back up a running container without pct (when /etc/pve is down)
lxc-attach -n <id> -- tar czf - --one-file-system -C / . > /path/on/healthy/disk/ct<id>.tgz
# ZFS
zpool status tank; zpool clear tank; zpool scrub tank
```
