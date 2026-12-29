# Switch VLANs (Netgear GS108Ev4)

Kept by hand: update this file whenever the switch changes.
U = untagged, T = tagged, - = not a member. Every port has PVID 1.

| Port | Connected to | VLAN 1 (home) | VLAN 10 (DMZ) | VLAN 20 (management) |
|---|---|---|---|---|
| 1 | proxmox-tower | U | T | T |
| 2 | proxmox-dell | U | T | T |
| 3 | proxmox-asus | U | T | T |
| 4-7 | NAS and household devices | U | - | - |
| 8 | MikroTik hAP ax2 (ether2) | U | T | T |
