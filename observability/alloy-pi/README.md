# Alloy on the Pi-hole Pi

Sends the Raspberry Pi's logs (192.168.1.101, Pi-hole) to Loki on the server Mini, since 2026-12-17. How the log
stack itself runs is in `home-infra-manual.md` (personal repo), *Log retention*.

| `service` | What | Source |
|---|---|---|
| `raspberry-pi` | The system log: boots, SSH logins, updates, disk and power warnings. Without cron's hourly routine lines and systemd's lines about the heartbeat | systemd's journal |
| `pi-hole` | Pi-hole's own log: starts, warnings, errors, block list trouble; and the heartbeat | `/var/log/pihole/FTL.log`, the journal (`pihole-heartbeat`) |

Not `pihole.log`, the log of every DNS lookup (tens of MB a day). Both services get `level` as a label
(`ERROR`, `WARN`, `INFO`, `DEBUG`); `logger` and `unit` (journal) or `thread` (FTL) are structured metadata.

## Files

| File | On the Pi |
|---|---|
| `config.alloy` | `/etc/alloy/config.alloy` is a symlink to `/opt/scripts/observability/alloy-pi/config.alloy` |
| `pihole-heartbeat.sh` | Copied to `/usr/local/bin/pihole-heartbeat.sh` |
| `pihole-heartbeat.service`, `pihole-heartbeat.timer` | Copied to `/etc/systemd/system/` |

`/opt/scripts` is a read-only clone of this repo (public, over HTTPS, no key), owned by `pi`. The heartbeat files are
copies, not links: systemd units and a script run by them should not change by themselves on a `git pull`.

Alloy's flags are in `/etc/default/alloy`, not in git: `CUSTOM_ARGS="--server.http.listen-addr=0.0.0.0:9320
--disable-reporting"` (the UI on the LAN at http://192.168.1.101:9320, as on the Mini; no usage reports).

## Install (as done on 2026-12-17)

```
# Alloy from Grafana's apt repository, the same version as on the Mini (1.23.0 since 2026-12-23), held there
sudo mkdir -p /etc/apt/keyrings
curl -fsSL https://apt.grafana.com/gpg.key | gpg --dearmor | sudo tee /etc/apt/keyrings/grafana.gpg >/dev/null
echo "deb [signed-by=/etc/apt/keyrings/grafana.gpg] https://apt.grafana.com stable main" | sudo tee /etc/apt/sources.list.d/grafana.list
sudo apt-get update && sudo apt-get install alloy=1.23.0-1 && sudo apt-mark hold alloy
sudo usermod -aG pihole alloy             # FTL.log is pihole:pihole 640; systemd-journal it has already

# The config
sudo git clone https://github.com/jtarnvik/scripts /opt/scripts && sudo chown -R pi:pi /opt/scripts
sudo ln -sf /opt/scripts/observability/alloy-pi/config.alloy /etc/alloy/config.alloy
sudo sed -i 's|^CUSTOM_ARGS=.*|CUSTOM_ARGS="--server.http.listen-addr=0.0.0.0:9320 --disable-reporting"|' /etc/default/alloy
sudo systemctl enable --now alloy

# The heartbeat
cd /opt/scripts/observability/alloy-pi
sudo install -m 755 pihole-heartbeat.sh /usr/local/bin/
sudo install -m 644 pihole-heartbeat.service pihole-heartbeat.timer /etc/systemd/system/
sudo systemctl daemon-reload && sudo systemctl enable --now pihole-heartbeat.timer
```

## Change

- **The config:** test on the Pi before the commit: copy `config.alloy` into an empty folder in `/tmp` and run
  `alloy validate` on it. For a parsing change, also a dry run: point every `forward_to` at a `loki.echo "out" { }`
  instead of `loki.write.mini`, and run it as the alloy user for half a minute with its own storage and port:
  `sudo -u alloy timeout 25 alloy run --storage.path=<tmp>/data --server.http.listen-addr=127.0.0.1:12399 <tmp>/test.alloy`.
  It prints each entry with its labels instead of sending it. Then commit and push, and at once on the Pi:
  `cd /opt/scripts && git pull`, `sudo -u alloy alloy validate /etc/alloy/config.alloy`,
  `curl -X POST http://127.0.0.1:9320/-/reload`. Never leave a pulled change unloaded.
- **The heartbeat:** `git pull`, then the two `install` lines and `daemon-reload` above.
- **Upgrade Alloy:** together with the Mini's, in the manual's upgrade round:
  `sudo apt-mark unhold alloy && sudo DEBIAN_FRONTEND=noninteractive apt-get install -y -o Dpkg::Options::=--force-confold alloy=<version>-1 && sudo apt-mark hold alloy`.
  The package counts `/etc/alloy/config.alloy` (our link) and `/etc/default/alloy` (our `CUSTOM_ARGS`) as its own
  config files: `--force-confold` keeps ours instead of asking. It restarts Alloy itself. Then *Check*, below.

## Check

- `systemctl status alloy`, and http://192.168.1.101:9320: every component healthy.
- What it has sent and dropped: `curl -s http://127.0.0.1:9320/metrics | grep -E '^loki_(write_(sent|dropped)_entries_total|process_dropped_lines_total)'`.
- Grafana Explore: `{service=~"raspberry-pi|pi-hole"}`; the heartbeat: `{service="pi-hole"} |~ "Heartbeat\\s*$"`.
- The heartbeat by hand: `sudo systemctl start pihole-heartbeat.service`, then `journalctl -t pihole-heartbeat -n 3`.
