#!/bin/bash
# web-01 (web-vpc, web-app subnet, 10.1.1.10)
# Paste as EC2 user data, or run as root (sudo -i) if user data was skipped.
mkdir -p /srv/www
echo '<h1>Web tier</h1><p>web-01 - 10.1.1.10 - internet-facing</p>' > /srv/www/index.html
systemd-run --unit=web python3 -m http.server 80 --directory /srv/www
