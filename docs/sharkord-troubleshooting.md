# Sharkord on Proxmox LXC — Troubleshooting Guide

Companion to **`guides/sharkord-lxc.md`**. Each section lists the symptom, the cause and the fix. Most entries come from problems actually hit during setup. For VLAN- and DMZ-specific problems, also see the troubleshooting table in **`guides/homelab-vlan-plan.md`**.

**Reference values:**
- **Node:** `proxmox-tower` `192.168.0.82` (all `pct` commands run there)
- **DMZ (VLAN 10):** `192.168.10.0/24`, gateway `192.168.10.1`
- **Containers:** CT 120 `sharkord` `192.168.10.51`, CT 121 `proxy` `192.168.10.52`, disks on ZFS `tank`
- **Names:** `chat.ragechat.app` (home DNS answers `192.168.10.52`), DDNS `<DDNS_HOSTNAME>`
- **Media port:** `40000` TCP+UDP
- **WireGuard:** `10.10.10.0/24`

---

## Quick symptom index

| Symptom | Go to |
|---|---|
| `pct create` fails: "volume … does not exist" | T1 |
| "perl: warning: Setting locale failed" | T2 |
| A Proxmox firewall rule seems to do nothing | T3 |
| Locked out of the Proxmox web UI | T3.4 |
| `https://chat.ragechat.app` won't load | T4 |
| `curl -I` to Sharkord returns 404 | T4.4 |
| `http://chat.ragechat.app` (no "s") never loads | T4.6 |
| Page loads, but no mic or camera prompt | T4.7 |
| Voice connects but nobody hears anything | T5 |
| Want a hostname (not an IP) as the voice address | T6 |
| Works at home but not for friends outside | T7 |
| Voice stopped after Cox changed the IP | T8 |
| Choppy or delayed audio, laggy screen share | T9 |
| Calls drop, "User already in a voice channel", audio stops after ~10 s | T10 |
| Broke after a Sharkord upgrade | T11 |
| A DMZ container can't reach something, or ping fails | T12 |

---

## T1 — "volume … does not exist" on `pct create`

**Causes:**
1. A typo in the template name. It's `debian-13-standard_…`, with a hyphen between "debian" and "13".
2. The template isn't downloaded **on proxmox-tower**. Each node's `local` storage is separate.

**Fix:** run `pveam list local` and copy the name exactly, or type `local:vztmpl/deb` and press **Tab**. If nothing is listed, download it (`pveam download local …`). The failed attempt cleans up after itself, so you can reuse the same ID.

---

## T2 — "perl: warning: Setting locale failed"

**Cause:** harmless. Your terminal passes `en_US.UTF-8` into the container, but the minimal template doesn't include it.

**Fix** (inside the container, **one command per line**):
```bash
apt install -y locales
```
```bash
sed -i 's/^# *en_US.UTF-8 UTF-8/en_US.UTF-8 UTF-8/' /etc/locale.gen
```
```bash
locale-gen
```
```bash
update-locale LANG=en_US.UTF-8
```
Then `exit` and run `pct enter <ID>` again. "sed: can't read locale-gen" means two commands were pasted on one line.

---

## T3 — Proxmox firewall rules not working

### T3.1 The rule isn't enabled
**Enable** is **off by default** in the "Add: Rule" dialog. Every rule needs a tick in the **On** column.

### T3.2 The port is in "Source port" instead of "Dest. port"
The symptom is a connection that hangs with no response. **Source port** is the sender's random port; the service port belongs in **Dest. port**. Correct values:

| Container | Source | Protocol | Dest. port |
|---|---|---|---|
| CT 120 | `192.168.10.52` | tcp | `4991` |
| CT 120 | *(blank)* | tcp | `40000` |
| CT 120 | *(blank)* | udp | `40000` |
| CT 121 | *(blank)* | tcp | `80` |
| CT 121 | *(blank)* | tcp | `443` |

### T3.3 Quick "is it the firewall?" test
Set **<container> → Firewall → Options → Firewall** to **No** and retest.
- **Now it works:** it's a rule problem (T3.1 or T3.2).
- **Still fails:** it's something else. **Turn the firewall back on.**

### T3.4 Locked out of the web UI
At a node's console, run `pve-firewall stop`, fix the Datacenter rules (8006, 22, Ping from `192.168.0.0/24`, **Enable** ticked, ports in **Dest. port**), then `pve-firewall start`.

### T3.5 Can't ping the Proxmox nodes
The Datacenter firewall drops ping unless a **Ping** rule exists (`IN Ping(ACCEPT) -source 192.168.0.0/24`). If the web UI and SSH work, the network is fine.

---

## T4 — The website won't load

Note the browser's exact error first (for example `ERR_NAME_NOT_RESOLVED`, `ERR_CONNECTION_TIMED_OUT` or `ERR_SSL_PROTOCOL_ERROR`).

### T4.1 Does your PC find the right address?
`nslookup chat.ragechat.app`:
- **At home** (no VPN), it must return **`192.168.10.52`**.
- **If not,** check `/ip dns static print` on the hAP, and turn off "Use secure DNS" in Chrome or Edge.

### T4.2 Can your PC reach Caddy?
```
curl -vk --resolve chat.ragechat.app:443:192.168.10.52 https://chat.ragechat.app
```
- **Hangs:** CT 121's firewall (T3), or home → DMZ routing (the VLAN plan's troubleshooting table).
- **TLS error:** go to T4.3.
- **Returns a page:** it's DNS (T4.1).

### T4.3 Did Caddy get its certificate?
```bash
pct exec 121 -- journalctl -u caddy -n 60 --no-pager | grep -iE "certificate|error|challenge"
```
If it shows errors:
- check that the `chat` CNAME exists (`nslookup chat.ragechat.app 1.1.1.1` → your public IP),
- check that the 80/443 forward is counting packets (`/ip firewall nat print stats`),
- check for CGNAT (T7.1).

### T4.4 Can Caddy reach Sharkord?
```bash
pct exec 121 -- curl -s -o /dev/null -w "%{http_code}\n" --max-time 5 http://192.168.10.51:4991/
```
- **Any HTTP code:** the path is OK. **`curl -I` (a HEAD request) returning `404` is normal** for Sharkord.
- **Hangs:** CT 120's 4991 rule. It needs Source `192.168.10.52`, **Dest. port** 4991, and **Enable** ticked.
- **Connection refused:** go to T4.5.

### T4.5 Is Sharkord running and listening on the network?
```bash
pct exec 120 -- systemctl status sharkord --no-pager
pct exec 120 -- ss -tlnp | grep 4991       # must be 0.0.0.0:4991 or *:4991, not 127.0.0.1
```
Also check `pct config 121 | grep net0` shows `ip=192.168.10.52/24` and `tag=10`.

### T4.6 Plain `http://` never works on `.app`
Browsers force every `.app` domain to HTTPS. Always use `https://`.

### T4.7 No mic or camera prompt
These only work over HTTPS. Use `https://chat.ragechat.app`, not an IP address.

---

## T5 — Voice connects but there is no audio

Chat goes through 4991 (via Caddy). **Audio goes directly to CT 120 on 40000.**

### T5.0 Basics
- **Two devices** in the same channel (you can't hear yourself).
- Mic allowed in the browser, not muted, and the right input device selected.

### T5.1 Is Sharkord listening on 40000?
```bash
pct exec 120 -- ss -tulnp | grep 40000      # udp + tcp on 0.0.0.0:40000 (mediasoup-worker)
```

### T5.2 Firewall
CT 120 needs **both** the tcp **and** the udp 40000 rule, with the port in Dest. port and **Enable** ticked. Then try T3.3.

### T5.3 Is the announced address right?
```bash
pct exec 120 -- grep -i -A4 webrtc /home/sharkord/.config/sharkord/config.ini
```
- It should show `port=40000` and `announcedAddress=<public IP>`.
- **It must be an IP, never a hostname** (T6).
- After any change, run `systemctl restart sharkord`.

### T5.4 Can your PC reach port 40000?
From a home PC (PowerShell): `Test-NetConnection 192.168.10.51 -Port 40000`, or from Linux: `nc -zv -w3 192.168.10.51 40000`.

**Don't use ping:** CT 120 never answers ping, because its firewall drops it.

### T5.5 What is the browser doing?
1. Open `chrome://webrtc-internals` **first**.
2. Join voice and wait about 10 seconds.
3. Open each connection entry for `chat.ragechat.app`.

| What you see | Meaning |
|---|---|
| `new` and an **empty** candidate table | The browser was handed an address it won't use, such as a hostname for `announcedAddress` (T6) |
| `checking`, then `failed` | It tried port 40000 and was blocked, or sent to the wrong IP |
| `connected` | The network is fine. Check the mic and mute settings |

### T5.6 Home devices get no audio, but cellular works
Home devices also send to the **public IP**. They need:
- the two media forwards with **`dst-address-type=local`**, not `in-interface-list=WAN`. Check with `/ip firewall nat print where comment~"Sharkord media"`.
- home → DMZ allowed. Make sure nothing drops `192.168.0.0/24 → 192.168.10.0/24` in the forward chain.

**Hairpin masquerade rules are not needed** now that Sharkord is in the DMZ, a different subnet. If old ones are still there, remove them with `/ip firewall nat remove [find comment~"Sharkord hairpin"]`.

### T5.7 A phone at home gets no audio, but a PC does
Turn off Private DNS (Android), iCloud Private Relay or any VPN app, and make sure the phone is on Wi-Fi.

### T5.8 Server log and browser console
- **Server:** `pct exec 120 -- journalctl -u sharkord -f`. Look for `error`, `transport` or `ICE`.
- **Browser:** **F12 → Console**. Look for `[VOICE-PROVIDER]` errors.

---

## T6 — Using a hostname instead of an IP for voice

**What happened:** with `announcedAddress=rtc.ragechat.app`, voice "connected" but there was no audio, and webrtc-internals showed `new` with an empty candidate table. Using an IP fixed it immediately.

**Why:** browsers expect a plain IP as the media address. Firefox rejects hostnames, and Chrome appears to ignore ordinary ones. Nothing on the server side can change that.

**Current setup:** announce the **public IP** and keep it current with the cron script.

**Optional alternatives, if you want a hostname as the source of truth:**
- **Option 1, resolve the hostname on the server:** create an `rtc` CNAME → `<DDNS_HOSTNAME>` at the registrar. Then in `/usr/local/bin/sharkord-ip-update.sh`, set:
  ```bash
  NEW=$(dig +short @1.1.1.1 rtc.ragechat.app A | tail -1)
  ```
  (This needs `apt install -y dnsutils` in CT 120.) Sharkord still announces an IP, but the IP comes from your hostname.
- **Option 2, a TURN relay** (coturn at `rtc.ragechat.app`, ideally TURN-over-TLS on 443). Browsers *do* accept hostnames for TURN servers, and it gets through strict networks. The costs: another service to run, an extra hop of delay, and it only works if Sharkord lets you configure TURN servers (not confirmed).

---

## T7 — Works at home but not from outside

1. **CGNAT:** the hAP's `public-address` must match a "what is my IP" site.
2. **Forwards:** `/ip firewall nat print stats` should count up while a phone on cellular connects. If it stays at 0, check CGNAT and that the Cox gateway is still in bridge mode.
3. **Wrong IP announced:** compare `announcedAddress` with `/ip cloud print` (T8).
4. **Test properly:** use a phone with Wi-Fi **off**. Testing from home uses the home → DMZ path, not the outside one.

---

## T8 — Public IP changed / auto-update script

**Symptom:** voice suddenly fails for everyone, and the site still works.
```bash
pct exec 120 -- grep announcedAddress /home/sharkord/.config/sharkord/config.ini
pct exec 120 -- getent ahostsv4 <DDNS_HOSTNAME>
pct exec 120 -- journalctl -t sharkord-ip-update --no-pager | tail
pct exec 120 -- crontab -l
```
**Fix:** run `/usr/local/bin/sharkord-ip-update.sh` by hand. If `getent` returns nothing, check `/ip cloud print` on the hAP (`ddns-enabled: yes`). The DMZ can query the router's DNS, but not reach its other services.

---

## T9 — Lag, choppy audio or laggy screen share

| Cause | Fix |
|---|---|
| Upload saturated | Lower the share resolution (1080p30 or 720p), and use simulcast if available |
| Bufferbloat | CAKE queue shaping on the hAP at about 90% of your upload |
| Media falling back to TCP | Check the UDP 40000 forward and firewall rule |
| Sharer on Wi-Fi | Use a wired connection |
| proxmox-tower busy | Check CT 120's CPU and RAM. Raise cores or memory if they're maxed out |

---

## T10 — Known Sharkord bugs

| Symptom | Reference | Workaround |
|---|---|---|
| Voice drops on brief network blips | Issue #604 | Upgrade when it's fixed; prefer wired |
| "User already in a voice channel" / ghost user | Issue #933 (v0.0.29) | `pct exec 120 -- systemctl restart sharkord` |
| Mic stops after about 10 s | Discussion #594 | Check T5; upgrade |
| Firefox gets no audio | Firefox rejects hostname media addresses | Use an IP for `announcedAddress` (the current setup) |

---

## T11 — Broke after an upgrade
```bash
pct listsnapshot 120
pct rollback 120 pre-upgrade-YYYY-MM-DD && pct start 120
```

---

## T12 — DMZ connectivity (by design vs broken)

| Observation | Expected? | Notes |
|---|---|---|
| A DMZ container can't ping or reach `192.168.0.x` or `10.10.10.x` | ✅ by design | DMZ → home and WireGuard are blocked |
| A DMZ container can ping `192.168.10.1` only, not the router's other addresses | ✅ by design | The "DMZ: ping gateway" rule is limited to `dst-address=192.168.10.1` |
| A DMZ container can't open the router's web, SSH or Winbox | ✅ by design | "DMZ: no router admin" |
| Home or WireGuard can reach `192.168.10.52:443` | ✅ | Home and WireGuard → DMZ is allowed |
| CT 120 doesn't answer ping from anywhere | ✅ by design | CT 120's firewall allows only 4991 (from .52) and 40000 |
| The laptop on WireGuard can't reach `192.168.10.x` | ❌ | Add `192.168.10.0/24` to the tunnel's AllowedIPs |
| No internet on the laptop with WireGuard on at **home** | ❌ (expected conflict) | Don't run the VPN on the home network: same subnet as the tunnel |
| A DMZ container gets no address or has no internet | ❌ | See the troubleshooting table in `homelab-vlan-plan.md` (switch tagging, vmbr0 VLAN-aware, `dmz-dhcp`, LAN list membership) |
