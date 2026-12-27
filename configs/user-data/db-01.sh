#!/bin/bash
# db-01 (app-vpc, app-db subnet, 10.2.2.10)
# A stand-in listener on the PostgreSQL port, no real database.
mkdir -p /srv/db
echo '<h1>DB tier</h1><p>db-01 - 10.2.2.10 - simulated database listener</p>' > /srv/db/index.html
systemd-run --unit=db python3 -m http.server 5432 --directory /srv/db
