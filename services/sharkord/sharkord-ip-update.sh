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
