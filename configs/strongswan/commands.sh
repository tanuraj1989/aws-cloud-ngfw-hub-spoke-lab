#!/usr/bin/env bash
# Run on vpn-gw after editing ipsec.conf and ipsec.secrets
set -e
sudo apt update && sudo apt install -y strongswan
sudo chmod 600 /etc/ipsec.secrets
sudo ipsec restart
sleep 5
sudo ipsec statusall      # want: ESTABLISHED (IKE SA) and INSTALLED, TUNNEL (child SA)
