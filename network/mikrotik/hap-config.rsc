/interface list add comment=defconf name=WAN
/interface list add comment=defconf name=LAN
/ip neighbor discovery-settings set discover-interface-list=LAN
/ip cloud set ddns-enabled=yes ddns-update-interval=5m
/ip dhcp-server network add address=192.168.0.0/24 comment=defconf dns-server=192.168.0.1 gateway=192.168.0.1 netmask=24
/ip dhcp-server network add address=192.168.10.0/24 comment=DMZ dns-server=192.168.10.1 gateway=192.168.10.1
/ip dns static add address=192.168.0.1 comment=defconf name=router.lan type=A
/ip dns static add comment="disable Firefox DoH" name=use-application-dns.net type=NXDOMAIN
/ip dns static add comment="manually blocked" match-subdomain=yes name=redgifs.com type=NXDOMAIN
/ip dns static add address=192.168.10.52 comment="Sharkord web (LAN)" name=chat.ragechat.app type=A
/ip dns static add address=192.168.0.51 comment="Sharkord media (LAN)" name=rtc.ragechat.app type=A
/ip firewall address-list add address=1.1.1.1 comment=Cloudflare list=doh
/ip firewall address-list add address=1.0.0.1 comment=Cloudflare list=doh
/ip firewall address-list add address=8.8.8.8 comment=Google list=doh
/ip firewall address-list add address=8.8.4.4 comment=Google list=doh
/ip firewall address-list add address=9.9.9.9 comment=Quad9 list=doh
/ip firewall address-list add address=149.112.112.112 comment=Quad9 list=doh
/ip firewall address-list add address=<PUBLIC_IP> comment=AdGuard list=doh
/ip firewall address-list add address=<PUBLIC_IP> comment=AdGuard list=doh
/ip pool add name=dhcp ranges=192.168.0.100-192.168.0.200
/ip pool add name=dmz-pool ranges=192.168.10.100-192.168.10.199
/ipv6 firewall address-list add address=::/128 comment="defconf: unspecified address" list=bad_ipv6
/ipv6 firewall address-list add address=::1/128 comment="defconf: lo" list=bad_ipv6
/ipv6 firewall address-list add address=fec0::/10 comment="defconf: site-local" list=bad_ipv6
/ipv6 firewall address-list add address=::ffff:0.0.0.0/96 comment="defconf: ipv4-mapped" list=bad_ipv6
/ipv6 firewall address-list add address=::/96 comment="defconf: ipv4 compat" list=bad_ipv6
/ipv6 firewall address-list add address=100::/64 comment="defconf: discard only " list=bad_ipv6
/ipv6 firewall address-list add address=2001:db8::/32 comment="defconf: documentation" list=bad_ipv6
/ipv6 firewall address-list add address=2001:10::/28 comment="defconf: ORCHID" list=bad_ipv6
/ipv6 firewall address-list add address=3ffe::/16 comment="defconf: 6bone" list=bad_ipv6
/interface bridge add admin-mac=38:32:7A:XX:XX:XX auto-mac=no comment=defconf name=bridge vlan-filtering=yes
/interface wifi set [ find default-name=wifi1 ] channel.skip-dfs-channels=10min-cac configuration.country="United States" .mode=ap .ssid=CyberFunk disabled=no security.authentication-types=wpa2-psk,wpa3-psk .ft=yes .ft-over-ds=yes
/interface wifi set [ find default-name=wifi2 ] channel.skip-dfs-channels=10min-cac configuration.country="United States" .mode=ap .ssid=CyberFunk disabled=no security.authentication-types=wpa2-psk,wpa3-psk .ft=yes .ft-over-ds=yes
/interface wireguard add listen-port=13231 mtu=1420 name=wg-home
/interface vlan add comment="DMZ - internet-facing homelab services (Sharkord, Caddy)" interface=bridge name=vlan10-dmz vlan-id=10
/interface vlan add comment="MGMT - admin tools (claude-ops)" interface=bridge name=vlan20-mgmt vlan-id=20
/disk settings set auto-media-interface=bridge auto-media-sharing=yes auto-smb-sharing=yes
/interface list member add comment=defconf interface=bridge list=LAN
/interface list member add comment=defconf interface=ether1 list=WAN
/interface list member add interface=wg-home list=LAN
/interface list member add interface=vlan10-dmz list=LAN
/interface wireguard peers add allowed-address=10.10.10.2/32 !client-listen-port comment=mint-laptop interface=wg-home name=peer2 public-key="<WG_KEY_REDACTED>"
/ip address add address=192.168.0.1/24 comment=defconf interface=bridge network=192.168.0.0
/ip address add address=10.10.10.1/24 interface=wg-home network=10.10.10.0
/ip address add address=192.168.10.1/24 comment="DMZ gateway" interface=vlan10-dmz network=192.168.10.0
/ip address add address=192.168.20.1/24 comment="Management gateway" interface=vlan20-mgmt network=192.168.20.0
/ip dhcp-client add comment=defconf interface=ether1 name=client1 use-peer-dns=no
/ip dhcp-server add address-pool=dhcp interface=bridge name=defconf
/ip dhcp-server add address-pool=dmz-pool interface=vlan10-dmz lease-time=1d name=lab-dhcp
/ip dhcp-server lease add address=192.168.0.156 client-id=1:60:dd:8e:XX:XX:XX mac-address=60:DD:8E:XX:XX:XX server=defconf
/ip dhcp-server lease add address=192.168.0.142 client-id=30:3a:31:XX:XX:XX:36:63:3a:XX:XX:XX:66:37:3a:XX:XX:XX:64:30:3a:39:32 comment="NietoNAS (UGREEN DHC2300) - Proxmox backup storage" mac-address=6C:1F:F7:XX:XX:XX server=defconf
/ip dns set allow-remote-requests=yes servers=<PUBLIC_IP>,<PUBLIC_IP>,2606:4700:4700::1113,2606:4700:4700::1003
/ip firewall filter add action=accept chain=input comment="defconf: accept established,related,untracked" connection-state=established,related,untracked
/ip firewall filter add action=drop chain=input comment="defconf: drop invalid" connection-state=invalid
/ip firewall filter add action=drop chain=input comment="MGMT: ping gateway only" dst-address=!192.168.20.1 in-interface=vlan20-mgmt protocol=icmp
/ip firewall filter add action=accept chain=input comment="defconf: accept ICMP" protocol=icmp
/ip firewall filter add action=accept chain=input comment="defconf: accept to local loopback (for CAPsMAN)" dst-address=127.0.0.1 in-interface=lo src-address=127.0.0.1
/ip firewall filter add action=accept chain=input comment=WireGuard dst-port=13231 protocol=udp
/ip firewall filter add action=accept chain=input comment="MGMT: DNS" dst-port=53 in-interface=vlan20-mgmt protocol=udp
/ip firewall filter add action=accept chain=input comment="MGMT: DNS over TCP" dst-port=53 in-interface=vlan20-mgmt protocol=tcp
/ip firewall filter add action=drop chain=input comment="MGMT: no router admin" in-interface=vlan20-mgmt
/ip firewall filter add action=drop chain=input comment="defconf: drop all not coming from LAN" in-interface-list=!LAN
/ip firewall filter add action=accept chain=forward comment="defconf: accept in ipsec policy" ipsec-policy=in,ipsec
/ip firewall filter add action=accept chain=forward comment="defconf: accept out ipsec policy" ipsec-policy=out,ipsec
/ip firewall filter add action=fasttrack-connection chain=forward comment="defconf: fasttrack" connection-state=established,related
/ip firewall filter add action=accept chain=forward comment="defconf: accept established,related, untracked" connection-state=established,related,untracked
/ip firewall filter add action=drop chain=forward comment="defconf: drop invalid" connection-state=invalid
/ip firewall filter add action=drop chain=forward comment="defconf: drop all from WAN not DSTNATed" connection-nat-state=!dstnat in-interface-list=WAN
/ip firewall filter add action=drop chain=forward comment="block DNS over TLS" dst-port=853 protocol=tcp
/ip firewall filter add action=drop chain=forward comment="block DnsoverHttps" dst-address-list=doh dst-port=443 protocol=tcp
/ip firewall filter add action=drop chain=forward comment="block DoH over QUIC" dst-address-list=doh dst-port=443 protocol=udp
/ip firewall filter add action=drop chain=forward comment="block DoT" dst-port=853 protocol=tcp
/ip firewall filter add action=drop chain=forward comment="block DoH" dst-address-list=doh dst-port=443 protocol=tcp
/ip firewall filter add action=drop chain=forward comment="block DoH over QUIC" dst-address-list=doh dst-port=443 protocol=udp
/ip firewall filter add action=drop chain=forward comment="DMZ: block lab -> home" dst-address=192.168.0.0/24 src-address=192.168.10.0/24
/ip firewall filter add action=drop chain=forward comment="DMZ: block lab -> WireGuard" dst-address=10.10.10.0/24 src-address=192.168.10.0/24
/ip firewall filter add action=accept chain=input comment="DMZ: DNS + DHCP" dst-port=53,67 in-interface=vlan10-dmz protocol=udp
/ip firewall filter add action=accept chain=input comment="DMZ: DNS over TCP" dst-port=53 in-interface=vlan10-dmz protocol=tcp
/ip firewall filter add action=accept chain=input comment="DMZ: ping gateway" dst-address=192.168.10.1 in-interface=vlan10-dmz protocol=icmp
/ip firewall filter add action=drop chain=input comment="DMZ: no router admin" in-interface=vlan10-dmz
/ip firewall filter add action=accept chain=forward comment="MGMT: claude-ops -> nodes" dst-address=192.168.0.80-192.168.0.82 dst-port=22,8006 protocol=tcp src-address=192.168.20.10
/ip firewall filter add action=accept chain=forward comment="MGMT: web out (Claude API, apt)" dst-port=80,443 out-interface-list=WAN protocol=tcp src-address=192.168.20.0/24
/ip firewall filter add action=drop chain=forward comment="MGMT: block everything else out" src-address=192.168.20.0/24
/ip firewall filter add action=accept chain=forward comment="MGMT: SSH from admin PC" dst-address=192.168.20.0/24 dst-port=22 protocol=tcp src-address=192.168.0.156
/ip firewall filter add action=accept chain=forward comment="MGMT: SSH over WireGuard" dst-address=192.168.20.0/24 dst-port=22 protocol=tcp src-address=10.10.10.0/24
/ip firewall filter add action=drop chain=forward comment="MGMT: block everything else in" dst-address=192.168.20.0/24
/ip firewall nat add action=masquerade chain=srcnat comment="defconf: masquerade" ipsec-policy=out,none out-interface-list=WAN
/ip firewall nat add action=redirect chain=dstnat comment="force DNS UDP" dst-address-type=!local dst-port=53 in-interface-list=LAN protocol=udp to-ports=53
/ip firewall nat add action=redirect chain=dstnat comment="force DNS TCP" dst-address-type=!local dst-port=53 in-interface-list=LAN protocol=tcp to-ports=53
/ip firewall nat add action=dst-nat chain=dstnat comment="Caddy HTTP/HTTPS" dst-port=80,443 in-interface-list=WAN protocol=tcp to-addresses=192.168.10.52
/ip firewall nat add action=dst-nat chain=dstnat comment="Sharkord media UDP" dst-address-type=local dst-port=40000 protocol=udp to-addresses=192.168.10.51 to-ports=40000
/ip firewall nat add action=dst-nat chain=dstnat comment="Sharkord media TCP" dst-address-type=local dst-port=40000 protocol=tcp to-addresses=192.168.10.51 to-ports=40000
/ipv6 firewall filter add action=accept chain=input comment="defconf: accept established,related,untracked" connection-state=established,related,untracked
/ipv6 firewall filter add action=drop chain=input comment="defconf: drop invalid" connection-state=invalid
/ipv6 firewall filter add action=accept chain=input comment="defconf: accept ICMPv6" protocol=icmpv6
/ipv6 firewall filter add action=accept chain=input comment="defconf: accept UDP traceroute" dst-port=33434-33534 protocol=udp
/ipv6 firewall filter add action=accept chain=input comment="defconf: accept DHCPv6-Client prefix delegation." dst-port=546 protocol=udp src-address=fe80::/10
/ipv6 firewall filter add action=accept chain=input comment="defconf: accept IKE" dst-port=500,4500 protocol=udp
/ipv6 firewall filter add action=accept chain=input comment="defconf: accept ipsec AH" protocol=ipsec-ah
/ipv6 firewall filter add action=accept chain=input comment="defconf: accept ipsec ESP" protocol=ipsec-esp
/ipv6 firewall filter add action=accept chain=input comment="defconf: accept all that matches ipsec policy" ipsec-policy=in,ipsec
/ipv6 firewall filter add action=drop chain=input comment="defconf: drop everything else not coming from LAN" in-interface-list=!LAN
/ipv6 firewall filter add action=fasttrack-connection chain=forward comment="defconf: fasttrack6" connection-state=established,related
/ipv6 firewall filter add action=accept chain=forward comment="defconf: accept established,related,untracked" connection-state=established,related,untracked
/ipv6 firewall filter add action=drop chain=forward comment="defconf: drop invalid" connection-state=invalid
/ipv6 firewall filter add action=drop chain=forward comment="defconf: drop packets with bad src ipv6" src-address-list=bad_ipv6
/ipv6 firewall filter add action=drop chain=forward comment="defconf: drop packets with bad dst ipv6" dst-address-list=bad_ipv6
/ipv6 firewall filter add action=drop chain=forward comment="defconf: rfc4890 drop hop-limit=1" hop-limit=equal:1 protocol=icmpv6
/ipv6 firewall filter add action=accept chain=forward comment="defconf: accept ICMPv6" protocol=icmpv6
/ipv6 firewall filter add action=accept chain=forward comment="defconf: accept HIP" protocol=139
/ipv6 firewall filter add action=accept chain=forward comment="defconf: accept IKE" dst-port=500,4500 protocol=udp
/ipv6 firewall filter add action=accept chain=forward comment="defconf: accept ipsec AH" protocol=ipsec-ah
/ipv6 firewall filter add action=accept chain=forward comment="defconf: accept ipsec ESP" protocol=ipsec-esp
/ipv6 firewall filter add action=accept chain=forward comment="defconf: accept all that matches ipsec policy" ipsec-policy=in,ipsec
/ipv6 firewall filter add action=drop chain=forward comment="defconf: drop everything else not coming from LAN" in-interface-list=!LAN
/system clock set time-zone-name=America/Phoenix
/tool mac-server set allowed-interface-list=LAN
/tool mac-server mac-winbox set allowed-interface-list=LAN
/user group add name=labsync policy=ssh,read,!local,!telnet,!ftp,!reboot,!write,!policy,!test,!winbox,!password,!web,!sniff,!sensitive,!api,!romon,!rest-api
/user ssh-keys add info="lab-sync read-only" key="ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIIqbfAIfIEZ4ikpkrt3z3m8nxSS8DOlHz5rnzQZ1XifJ" user=labsync
/interface bridge port add bridge=bridge comment=defconf interface=ether2
/interface bridge port add bridge=bridge comment=defconf interface=ether3
/interface bridge port add bridge=bridge comment=defconf interface=ether4
/interface bridge port add bridge=bridge comment=defconf interface=ether5
/interface bridge port add bridge=bridge comment=defconf interface=wifi1
/interface bridge port add bridge=bridge comment=defconf interface=wifi2
/interface bridge vlan add bridge=bridge comment="DMZ VLAN 10" tagged=bridge,ether2 vlan-ids=10
/interface bridge vlan add bridge=bridge comment="MGMT VLAN 20" tagged=bridge,ether2 vlan-ids=20
