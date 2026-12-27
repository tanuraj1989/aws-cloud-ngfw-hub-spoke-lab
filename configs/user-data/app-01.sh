#!/bin/bash
# app-01 (app-vpc, app-backend subnet, 10.2.1.10)
# Paste as EC2 user data, or run as root (sudo -i) if user data was skipped.
# eicar.com.txt is the standard, harmless EICAR antivirus test string.
mkdir -p /srv/www
echo '<h1>Backend API</h1><p>app-01 - 10.2.1.10 - internal only</p>' > /srv/www/index.html
echo 'X5O!P%@AP[4\PZX54(P^)7CC)7}$EICAR-STANDARD-ANTIVIRUS-TEST-FILE!$H+H*' > /srv/www/eicar.com.txt
systemd-run --unit=web python3 -m http.server 80 --directory /srv/www
