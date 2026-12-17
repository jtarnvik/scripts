#!/bin/sh
# Pi-hole's heartbeat, run every 15 minutes by pihole-heartbeat.timer on the Pi (192.168.1.101).
#
# Asks Pi-hole for pi.hole, a name it always answers itself, and logs "Heartbeat" only if it gets an answer:
# so the line shows that DNS works, not just that the Pi is on. Logged to the journal as pihole-heartbeat, which
# Alloy (config.alloy beside this file) sends to Loki as service="pi-hole". Grafana's rule
# "No heartbeat from pi-hole" pushes to the phone when the line has been missing for 35 minutes.
#
# Installed as /usr/local/bin/pihole-heartbeat.sh (a copy, not a link: see README.md beside this file).

answer=$(dig +short +time=5 +tries=2 @127.0.0.1 pi.hole A)

if [ -n "$answer" ]; then
  logger -t pihole-heartbeat "Heartbeat"
else
  logger -t pihole-heartbeat -p user.warning "Pi-hole did not answer a query for pi.hole"
fi
