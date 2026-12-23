# Sharkord (Discord-style voice + screen sharing) on Proxmox LXC — Setup Guide

**Goal:** A small, private, Discord-like server with voice channels, text chat and screen sharing, running in two unprivileged LXC containers in the homelab **DMZ** (VLAN 10). Friends join from their browser with an invite link. Their login lives only on your server, not with Discord or any other outside service.

> ⚠️ **Sharkord is alpha software.** Expect bugs and breaking changes between releases. Snapshot before every upgrade (Phase 8).

> 🛠️ **Troubleshooting:** `guides/sharkord-troubleshooting.md` · 🌐 **Network/VLAN setup:** `guides/homelab-vlan-plan.md` · 🗺️ **Diagram:** https://claude.ai/artifact/FdP5ecjnrKMnYPToRxU9JN

**Current state (2026-12-17):** built and running. CT 120 and CT 121 are in the DMZ (VLAN 10) on proxmox-tower, with their disks on ZFS `tank`. This guide is written so you can rebuild it from scratch.

---

## How it fits together

```
Friends' browsers ──internet──> Cox modem (bridge) ──> MikroTik hAP ax² (192.168.0.1 · DMZ gw 192.168.10.1)
                                   │ TCP 80, 443       → CT 121 "proxy"    192.168.10.52  (Caddy, HTTPS)
                                   │ TCP+UDP 40000     → CT 120 "sharkord" 192.168.10.51  (voice/video media)
                                   ▼
   proxmox-tower (192.168.0.82), DMZ VLAN 10:
        CT 121 proxy ──(TCP 4991)──> CT 120 sharkord (web app + chat)

Home devices (192.168.0.0/24) ──routed by the hAP──> DMZ   (home → DMZ allowed; DMZ → home blocked)
```

- **Port 4991:** Sharkord's web app and chat. It's reached only through Caddy, which adds HTTPS (browsers block the mic and camera without it). CT 120 accepts 4991 only from `192.168.10.52`.
- **Port 40000 (TCP + UDP):** the voice, webcam and screen-share streams. These go **directly** to CT 120, not through Caddy.
- **Public IP announcement:** Sharkord tells every browser to send voice and video to your **public IP**:40000, because browsers accept only an IP address there, not a hostname. Friends outside reach it through the port forward. Home devices send to the public IP too: the hAP rewrites the destination to `192.168.10.51` and **routes** the traffic into the DMZ. Home and DMZ are different subnets, so **no hairpin NAT is needed**. A cron script keeps the announced IP current if Cox changes it.
- **Isolation:** the DMZ can reach the internet, plus DNS, DHCP and ping on its own gateway (`192.168.10.1`). It **cannot** reach the home network, WireGuard clients, or the router's admin services.

## Values

| Item | Value | Notes |
|---|---|---|
| Proxmox node | `proxmox-tower` · `192.168.0.82` | `vmbr0` VLAN-aware |
| Container storage | `tank` (ZFS mirror) | Keep guest disks off the boot disk |
| Sharkord container | ID `120`, `192.168.10.51/24`, `tag=10` | DMZ |
| Proxy container | ID `121`, `192.168.10.52/24`, `tag=10` | DMZ |
| DMZ gateway / DNS | `192.168.10.1` (hAP, `vlan10-dmz`) | |
| Domain / web address | `ragechat.app` / `https://chat.ragechat.app` | `.app` only works over HTTPS |
| MikroTik DDNS name | `<DDNS_HOSTNAME>` | Always points to your current public IP |
| Public IP | `<your public IP>` | `public-address` in `/ip cloud print` |

---

## Phase 0 — Prerequisites

- [x] **0.1 DMZ network exists:** `homelab-vlan-plan.md` Stages 1–5 (the `vlan10-dmz` interface, the DMZ firewall rules, the switch carrying VLAN 10, and `vmbr0` VLAN-aware on proxmox-tower).
- [x] **0.2 MikroTik dynamic DNS on**, and you've noted your public IP:
  ```
  /ip cloud set ddns-enabled=yes ddns-update-interval=5m
  ```
  ```
  /ip cloud print
  ```
- [x] **0.3 Not behind CGNAT:** the `public-address` matches a "what is my IP" site.
- [ ] **0.4 Upload speed measured** (wired). Screen sharing is limited by upload, not by the server (Appendix A).
- [x] **0.5 Domain:** `ragechat.app`.

---

## Phase 1 — Create the two containers (shell on proxmox-tower)

- [ ] **1.1 Template** (on proxmox-tower; templates are stored separately on each node):
  ```bash
  pveam update
  pveam available --section system | grep debian-13
  pveam download local debian-13-standard_<version>_amd64.tar.zst
  pveam list local      # copy the exact name (debian-13-standard_…), or type local:vztmpl/deb + Tab
  ```
- [ ] **1.2 Sharkord container (CT 120), in the DMZ, disk on `tank`**
  ```bash
  pct create 120 local:vztmpl/debian-13-standard_<version>_amd64.tar.zst \
    --hostname sharkord \
    --unprivileged 1 --features nesting=1 \
    --cores 2 --memory 2048 --swap 512 \
    --rootfs tank:16 \
    --net0 name=eth0,bridge=vmbr0,tag=10,ip=192.168.10.51/24,gw=192.168.10.1,firewall=1 \
    --nameserver 192.168.10.1 \
    --onboot 1 --startup order=2,up=10 \
    --password
  ```
- [ ] **1.3 Proxy container (CT 121), in the DMZ, disk on `tank`**
  ```bash
  pct create 121 local:vztmpl/debian-13-standard_<version>_amd64.tar.zst \
    --hostname proxy \
    --unprivileged 1 --features nesting=1 \
    --cores 1 --memory 512 --swap 256 \
    --rootfs tank:4 \
    --net0 name=eth0,bridge=vmbr0,tag=10,ip=192.168.10.52/24,gw=192.168.10.1,firewall=1 \
    --nameserver 192.168.10.1 \
    --onboot 1 --startup order=1,up=10 \
    --password
  ```
  The proxy starts first (`order=1`) so the web address is ready when Sharkord comes up.
- [ ] **1.4 Start both and test networking**
  ```bash
  pct start 120 && pct start 121
  pct exec 120 -- ping -c 2 192.168.10.1 && pct exec 120 -- ping -c 2 deb.debian.org
  pct exec 121 -- ping -c 2 deb.debian.org
  ```

**Checkpoint:** both containers are running, and both can reach the gateway and the internet.

---

## Phase 2 — Install Sharkord and announce the public IP (inside CT 120)

- [ ] **2.1 Basics, language pack and automatic updates**
  ```bash
  pct enter 120
  apt update && apt full-upgrade -y
  apt install -y curl cron locales unattended-upgrades
  dpkg-reconfigure -plow unattended-upgrades     # answer "Yes"
  ```
  One command per line:
  ```bash
  sed -i 's/^# *en_US.UTF-8 UTF-8/en_US.UTF-8 UTF-8/' /etc/locale.gen
  ```
  ```bash
  locale-gen
  ```
  ```bash
  update-locale LANG=en_US.UTF-8
  ```
  Then `exit` and run `pct enter 120` again.
- [ ] **2.2 Service user + binary**
  ```bash
  useradd -m -s /usr/sbin/nologin sharkord
  mkdir -p /opt/sharkord
  curl -L https://github.com/sharkord/sharkord/releases/latest/download/sharkord-linux-x64 -o /opt/sharkord/sharkord
  chmod +x /opt/sharkord/sharkord
  chown -R sharkord: /opt/sharkord
  ```
- [ ] **2.3 systemd service**
  ```bash
  cat > /etc/systemd/system/sharkord.service <<'EOF'
  [Unit]
  Description=Sharkord
  After=network-online.target
  Wants=network-online.target

  [Service]
  User=sharkord
  WorkingDirectory=/opt/sharkord
  ExecStart=/opt/sharkord/sharkord
  Restart=on-failure
  RestartSec=5

  [Install]
  WantedBy=multi-user.target
  EOF
  systemctl daemon-reload && systemctl enable --now sharkord
  ```
- [ ] **2.4 Save the owner token** in your password manager. It's printed on the first start:
  ```bash
  journalctl -u sharkord -n 100 --no-pager
  ```
- [ ] **2.5 Config file:** `/home/sharkord/.config/sharkord/config.ini`. This folder holds all of Sharkord's data: settings, database and uploads.

### Public IP announcement
- [ ] **2.6 Media port and announced address.** In `[webRtc]`:
  ```ini
  [webRtc]
  port=40000
  announcedAddress=<your public IP>
  ```
  **Use the IP, never a hostname.** Browsers won't use a hostname here, and voice then connects with no audio (troubleshooting T6).
  ```bash
  systemctl restart sharkord
  ss -tulpn | grep -E '4991|40000'     # 4991/tcp, 40000/tcp, 40000/udp on 0.0.0.0
  ```
- [ ] **2.7 Keep the announced IP current** (checks every 10 minutes; restarts Sharkord only when the IP has changed):
  ```bash
  cat > /usr/local/bin/sharkord-ip-update.sh <<'EOF'
  #!/bin/bash
  CONF=/home/sharkord/.config/sharkord/config.ini
  NEW=$(getent ahostsv4 <DDNS_HOSTNAME> | awk 'NR==1{print $1}')
  CUR=$(grep -oP '^announcedAddress=\K.*' "$CONF")
  [[ "$NEW" =~ ^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$ ]] || exit 0
  if [ "$NEW" != "$CUR" ]; then
    sed -i "s/^announcedAddress=.*/announcedAddress=$NEW/" "$CONF"
    systemctl restart sharkord
    logger -t sharkord-ip-update "announcedAddress $CUR -> $NEW"
  fi
  EOF
  chmod 755 /usr/local/bin/sharkord-ip-update.sh
  /usr/local/bin/sharkord-ip-update.sh && grep announcedAddress /home/sharkord/.config/sharkord/config.ini
  (crontab -l 2>/dev/null; echo "*/10 * * * * /usr/local/bin/sharkord-ip-update.sh") | crontab -
  ```
  Changes are logged under `journalctl -t sharkord-ip-update`.

---

## Phase 3 — Router and DNS (MikroTik hAP ax² + ragechat.app)

- [ ] **3.1 Public DNS** at the registrar:

| Type | Name | Target |
|---|---|---|
| CNAME | `chat` | `<DDNS_HOSTNAME>` |

- [ ] **3.2 Home DNS answer** (home devices reach Caddy directly):
  ```
  /ip dns static add name=chat.ragechat.app address=192.168.10.52 comment="Sharkord web (DMZ)"
  ```
- [ ] **3.3 Port forwards** (one line each):
  ```
  /ip firewall nat add chain=dstnat in-interface-list=WAN protocol=tcp dst-port=80,443 action=dst-nat to-addresses=192.168.10.52 comment="Caddy HTTP/HTTPS"
  ```
  ```
  /ip firewall nat add chain=dstnat dst-address-type=local protocol=udp dst-port=40000 action=dst-nat to-addresses=192.168.10.51 to-ports=40000 comment="Sharkord media UDP"
  ```
  ```
  /ip firewall nat add chain=dstnat dst-address-type=local protocol=tcp dst-port=40000 action=dst-nat to-addresses=192.168.10.51 to-ports=40000 comment="Sharkord media TCP"
  ```
  - **`dst-address-type=local`** matches traffic sent to *any* of the router's own addresses, including your public IP, whether it comes from the internet or from home. That's what lets home devices use the announced public IP.
  - **No hairpin (srcnat masquerade) rules:** they're only needed when client and server share a subnet, and home (`192.168.0.0/24`) and the DMZ (`192.168.10.0/24`) don't.
  - **Never forward** 4991, 22, 8006 or 8291.
- [ ] **3.4 Verify:**
  - From outside: `chat.ragechat.app` resolves to your public IP.
  - At home: `nslookup chat.ragechat.app 192.168.0.1` → `192.168.10.52`.

---

## Phase 4 — HTTPS with Caddy (inside CT 121)

- [ ] **4.1 Install** (plus the three language-pack commands from 2.1):
  ```bash
  pct enter 121
  apt update && apt full-upgrade -y
  apt install -y caddy locales unattended-upgrades
  dpkg-reconfigure -plow unattended-upgrades
  ```
- [ ] **4.2 `/etc/caddy/Caddyfile`:**
  ```
  chat.ragechat.app {
      reverse_proxy 192.168.10.51:4991
  }
  ```
  ```bash
  systemctl reload caddy
  journalctl -u caddy -n 50 --no-pager     # "certificate obtained successfully"
  ```
  **What Caddy does:**
  - listens on 80/443 for `chat.ragechat.app`,
  - gets and renews the Let's Encrypt certificate,
  - redirects http to https,
  - decrypts the HTTPS traffic and forwards it, including WebSockets, as plain HTTP to Sharkord on 4991.
- [ ] **4.3 Test:** `https://chat.ragechat.app` loads with a valid padlock.

---

## Phase 5 — Set up the server (in the browser)

- [ ] **5.1** Create your login, then claim **Owner** with the owner token.
- [ ] **5.2** Create text and voice channels.
- [ ] **5.3** Create a "Member" role. Decide who may share screens and upload files, and set upload quotas.
- [ ] **5.4** Make invite links with a **use limit** and an **expiry**, one per friend.
- [ ] **5.5** *(Optional)* Install the desktop app (Windows/macOS/Linux).

---

## Phase 6 — Proxmox firewall

> ✅ **For every rule you add:** tick **Enable** (new rules start disabled), put the service port in **Dest. port**, and leave **Source port** blank.

### 6.1 Datacenter firewall (all nodes)
Under **Datacenter → Firewall**:
1. **IPSet `management`** containing `192.168.0.0/24` (Proxmox lets those addresses reach the web UI and SSH).
2. **Rules:**

| On | Direction | Action | Source | Macro / Protocol | Dest. port | Comment |
|---|---|---|---|---|---|---|
| ✅ | in | ACCEPT | `192.168.0.0/24` | tcp | `8006` | Proxmox web UI from home LAN |
| ✅ | in | ACCEPT | `192.168.0.0/24` | tcp | `22` | SSH from home LAN |
| ✅ | in | ACCEPT | `192.168.0.0/24` | Macro `Ping` | | Ping from home LAN |

3. **Options:** Firewall **Yes**, Input Policy **DROP**. Add the rules **before** turning the firewall on, and check right away that all three nodes still load.

Or, from any node's shell, put the same rules in `/etc/pve/firewall/cluster.fw`:
```
[OPTIONS]
enable: 1

[IPSET management]
192.168.0.0/24 # Home LAN

[RULES]
IN ACCEPT -source 192.168.0.0/24 -p tcp -dport 8006 -log nolog # Proxmox web UI from home LAN
IN ACCEPT -source 192.168.0.0/24 -p tcp -dport 22 -log nolog # SSH from home LAN
IN Ping(ACCEPT) -source 192.168.0.0/24 -log nolog # Ping from home LAN
```

### 6.2 CT 120 (sharkord): proxmox-tower → 120 → Firewall

| Direction | Action | Source | Protocol | Dest. port | Comment |
|---|---|---|---|---|---|
| in | ACCEPT | `192.168.10.52` | tcp | `4991` | Web from Caddy only |
| in | ACCEPT | *(blank)* | tcp | `40000` | Media TCP |
| in | ACCEPT | *(blank)* | udp | `40000` | Media UDP |

Options: Firewall **Yes**, Input Policy **DROP**. **CT 120 doesn't answer ping. That's by design.**

### 6.3 CT 121 (proxy): proxmox-tower → 121 → Firewall

| Direction | Action | Source | Protocol | Dest. port | Comment |
|---|---|---|---|---|---|
| in | ACCEPT | *(blank)* | tcp | `80` | HTTP (certificates) |
| in | ACCEPT | *(blank)* | tcp | `443` | HTTPS |

Options: Firewall **Yes**, Input Policy **DROP**.

### 6.4 Re-test
```bash
pct exec 121 -- curl -s -o /dev/null -w "%{http_code}\n" --max-time 5 http://192.168.10.51:4991/
```
Any HTTP code means the path works. A `HEAD` request (`curl -I`) returns **404**, which is normal for Sharkord. Then `https://chat.ragechat.app` should load at home.

---

## Phase 7 — Test with real people

- [ ] **7.1 Home ↔ home:** two devices on home Wi-Fi (no VPN), same voice channel, talk, then screen share.
- [ ] **7.2 Outside ↔ home:** a phone on cellular (Wi-Fi off) plus your home PC.
- [ ] **7.3 Counters** during a call:
  ```
  /ip firewall nat print stats where comment~"Sharkord|Caddy"
  ```
  "Sharkord media UDP" should count up.
- [ ] **7.4 Friend test:** share at 1080p, then 720p, and ask which is smoother.
- [ ] **7.5 Reboot test:** reboot proxmox-tower. Both containers should start on their own, and the site and voice should work again.

---

## Phase 8 — Keep it running

- [ ] **8.1 Backups:** **Datacenter → Backup → Add**: node `proxmox-tower`, CT 120 + 121, daily, Snapshot mode, keep 3 or more, stored **off the node** (NietoNAS via NFS or SMB storage).
- [ ] **8.2 Upgrade procedure:**
  ```bash
  pct snapshot 120 pre-upgrade-$(date +%F)          # on proxmox-tower
  pct enter 120
  systemctl stop sharkord
  curl -L https://github.com/sharkord/sharkord/releases/latest/download/sharkord-linux-x64 -o /opt/sharkord/sharkord
  chmod +x /opt/sharkord/sharkord && chown sharkord: /opt/sharkord/sharkord
  systemctl start sharkord && journalctl -u sharkord -n 50 --no-pager
  grep -A4 -i webrtc /home/sharkord/.config/sharkord/config.ini   # port + announcedAddress survived
  ```
  To roll back: `pct rollback 120 pre-upgrade-YYYY-MM-DD`. Read the release notes first, and delete old snapshots after a week.
- [ ] **8.3 Monthly check:**
  - `apt update && apt list --upgradable` in both containers,
  - the Sharkord logs,
  - free disk space with `df -h`,
  - IP changes with `journalctl -t sharkord-ip-update`.
- [ ] **8.4 Domain renewal:** turn on auto-renew for `ragechat.app`.
- [ ] **8.5 Leftover disks:** remove the old `unused0` disks of CT 120 and CT 121 (left on `local-lvm` from before the move to `tank`): **proxmox-tower → 120 → Resources → Unused Disk 0 → Remove**, and the same for 121.

---

## Remote admin over WireGuard

- **Laptop tunnel `wg-home`:** address `10.10.10.2`, **AllowedIPs `10.10.10.0/24, 192.168.0.0/24, 192.168.10.0/24`**, managed by NetworkManager with autoconnect off.
- **What you can reach:** the Proxmox UI, SSH, and DMZ services such as `192.168.10.52:443`.
- **Use it only away from home.** At home, the laptop is already on `192.168.0.0/24`, and the tunnel claiming the same network breaks the internet.

---

## Appendix A — Latency

1. **Every stream goes through your server**, not peer-to-peer. Each friend's delay is their distance to *your house* plus your connection's health. Under about 100 ms round trip feels instant, and quality drops past about 200 ms mouth-to-ear.
2. **No re-encoding on the server**, so its CPU adds very little delay.
3. **Your upload is the bottleneck.** The server sends a separate copy of every active stream to every listener: a screen share at 4–8 Mbps × 5 viewers is 20–40 Mbps. The default cap is 30 Mbps per connection. If your Cox upload saturates, *everyone's* audio lags.
4. **Browser audio processing** adds a few tens of milliseconds.
5. **TCP fallback:** if UDP 40000 is blocked somewhere, media falls back to TCP, which brings lag spikes.

**Tuning:**
- Use 1080p30 or 720p for group screen shares, and simulcast if your version offers it.
- Use wired connections for whoever is sharing.
- CAKE queue shaping on the hAP at about 90% of your upload keeps voice smooth during heavy shares.
- Check the round-trip time in Sharkord's voice stats.
