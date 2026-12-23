# Homelab: 3-node Proxmox cluster with a segmented network

A home infrastructure lab where I practice running real services the way production teams do: segmented networks, least-privilege access, written change plans with rollbacks, and blameless postmortems.



## What's running

| Layer   | What                                                | Notes                                                                            |
| ------- | --------------------------------------------------- | -------------------------------------------------------------------------------- |
| Compute | Proxmox VE 9, 3-node cluster                        | LVM-thin + ZFS mirror, host config backups encrypted off-box                     |
| Network | MikroTik hAP ax² (RouterOS 7), Netgear GS108Ev4     | Flat home LAN today (VLAN/DMZ Segmentation in progress), Wireguard Remote Access |
| Edge    | Caddy reverse proxy (LXC)                           | Automatic Let's Encrypt TLS for `chat.ragechat.app`                              |
| App     | Sharkord, a self-hosted voice and chat server (LXC) | Unprivileged container,  default-deny firewall                                   |
| Backups | NietoNAS                                            | Nightly vzdump + GPG-Encrypted host configs to NFS, scheduled restore tests      |

## Highlights (start here)

- **[Incident postmortem: Proxmox SATA failure](docs/incidents/2026-12-16-proxmox-tower-sata.md)**: timeline, root cause, and follow-ups. Alerting and nightly backups are done; cable replacement, disk labeling and retiring the aging boot SSD are still open.
- **[Staged VLAN/DMZ rollout with rollbacks](docs/homelab-vlan-plan.md)**: how I changed a live network without locking myself out.
- **[Sharkord build guide](docs/sharkord-lxc.md)** and **[troubleshooting runbook](docs/sharkord-troubleshooting.md)**: from container to public HTTPS, with symptoms mapped to fixes.
- **[Secret-safe publishing pipeline](scripts/)**: configs are pulled from the lab, sanitized, scanned by gitleaks (locally and in CI), reviewed, then committed with SSH-signed commits.

## Repository layout

```
docs/        Guides, runbooks, change plans, postmortems
network/     Sanitized RouterOS export, switch VLAN/port table
proxmox/     Cluster firewall, node interfaces, container configs
services/    systemd units, Caddyfile, example app config
scripts/     collect → sanitize → scan → commit tooling
```

## How configs get here

```
lab (SSH, read-only) → ~/homelab-raw (private, never committed)
                     → sanitize.py (placeholders for IPs, keys, emails)
                     → gitleaks + custom checks (pre-commit and CI)
                     → reviewed diff → signed commit
```
Placeholders like `<PUBLIC_IP>`, `<WG_KEY_REDACTED>` and `<DDNS_HOSTNAME>` mark values removed on purpose. Private RFC 1918 addresses are left in so the configs still read like real configs.

## Roadmap

- [ ] Ansible: rebuild the Sharkord and Caddy containers from a playbook
- [ ] OpenTofu: declare the containers and their firewall rules
- [ ] Monitoring and alerting dashboards

## Contact

Erick Nieto, contact info will be provided soon.
