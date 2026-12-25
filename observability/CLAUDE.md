# Observability — Project Context

Grafana dashboards, alert rules, data sources and the Alloy log collector for the production Mac Mini
(192.168.1.204), kept as files. Built 2026-12-09 to 12-11 from `observability-plan.md` in this folder, now done:
the plan stays as the record of the decisions and why they were made (read it before changing a decision).

How the log stack runs (Loki, Grafana, Alloy, ports, secrets, alerts, macOS permission traps) is in
`home-infra-manual.md` (personal repo), *Log retention — Loki + Grafana + Alloy* and *Monitoring*. It is the
owner's file: say what you change in it.

## What is here

| Path | What |
|---|---|
| `alloy/config.alloy`, `alloy/extra-args.txt` | Alloy's config and flags; `/opt/homebrew/etc/alloy/` on the Mini links here. Which log files and containers go to Loki, and how their lines are parsed |
| `alloy-pi/` | Alloy on the Pi-hole Pi (192.168.1.101, since 2026-12-17): its config (`raspberry-pi` and `pi-hole`), Pi-hole's heartbeat (script and systemd timer), and a `README.md` with the install, how to change it and how to dry-run a change. Changes to the Pi need the owner's go-ahead too; SSH `pi@192.168.1.101`, sudo without a password |
| `grafana/datasources/` | Loki, *Overlord MySQL* (`cl-prod`), *Paperless Postgres* (`paperless`): the two databases through read-only users |
| `grafana/dashboards/json/` | *Health* (`health`: heartbeats, errors, warnings) and *Activity* (`activity`: what was done, from the statistics lines and the databases), in the folder *Overlord & co* |
| `grafana/alerting/` | Contact points (Pushover, healthchecks.io), the policy tree, the heartbeat rules and the Watchdog |
| `export-dashboard.sh`, `export-alert-rules.sh` | A draft in Grafana's *Drafts* folder → its file here |
| `create-grafana-users.sh` | The two read-only database users; the owner runs it on the Mini |

`~/scripts/observability/grafana` is mounted read only as Grafana's `/etc/grafana/provisioning`. The compose file
and Loki's config are in `server-mini/docker/log-retention/` in this repo. `grafana.env` and the data stay in the
base folder, `/Volumes/Media/production/log-retention` (no git), where the docker commands run.

## Rules

- **Anything that changes the Mini needs the owner's go-ahead**: files, containers, Alloy, database users.
  Reading (SSH, `docker ps`/`logs`, Loki queries) does not. SSH: `ssh jesper@192.168.1.204`, with
  `export PATH=/opt/homebrew/bin:/Applications/Docker.app/Contents/Resources/bin:$PATH;` first. The owner reviews
  to learn: explain what a change does and why.
- **Files here are the source of truth.** Build and change dashboards through the Grafana MCP in the `Drafts`
  folder, with uid `draft-<uid>`, then export them to `grafana/dashboards/json/` with the real uid
  (`./export-dashboard.sh draft-<uid> <uid>`) and delete the draft (decision 1 in the plan). Grafana refuses
  saves to a provisioned dashboard, so never draft under the real uid. The MCP cannot delete a dashboard: use
  `curl -X DELETE` on `/api/dashboards/uid/<uid>` with the token in `~/.config/mcp-grafana/editor-token`.
  Dashboards are re-read every 30 s: `git pull` on the Mini is the whole deploy.
- **Alert rules go the same way**: drafted in `Drafts` in a group `draft-<group>` with uids `draft-<uid>`,
  exported with `./export-alert-rules.sh draft-<group> <group>` to `grafana/alerting/rules-<group>.yaml`
  (folder *Overlord & co*), then the drafts deleted (the script's header has the curl). The contact points and
  the policy hold secrets or are one tree, and the Watchdog would push to the phone as a draft: those are
  written as files directly. A heartbeat rule needs `or vector(0)`: a stopped service gives no series, and no
  series never fires. A new service with a heartbeat gets a rule in `heartbeats`. A new scheduled job gets a line
  in `local.file_match "scripts"` in `config.alloy` and a rule in `backups`.
- **Alerting and data source files are read only at startup** (unlike dashboards): deploy them with
  `docker compose restart grafana` in the base folder. In alerting files every `$` outside rule annotations and
  rule queries is taken as a variable: write `$$` for a literal one.
- **A change to `grafana.env` needs `docker compose up -d --no-deps grafana`** (recreates the container).
  `docker compose restart grafana` keeps the old environment. Without `--no-deps`, Loki is restarted too.
- **No secrets in git.** Passwords, the Pushover keys and the healthchecks.io ping URL live in `grafana.env` in
  the base folder (`chmod 600`) and are written as `$NAME` in the provisioning files: that works in all of them,
  while `$__env{NAME}` works in data source files but not in alerting files. Never print a value from it; read
  the variable names with `cut -d= -f1`.
- **SQL in a dashboard must be cheap on its own.** MySQL has no time limit for `grafana_ro` (Grafana strips SQL
  comments, so a `MAX_EXECUTION_TIME` hint never arrives); Postgres stops a statement after 30 s. Overlord's
  DATETIME columns are Stockholm time on a UTC MySQL: `CONVERT_TZ(col, 'Europe/Stockholm', '+00:00')` first.
- **Activity reads cl-media's statistics lines** (`| logger="STATS" | logfmt`), which are an interface: their
  events and keys are listed in cl-media's `CLAUDE.md`, *Statistics lines*. A renamed key there empties a panel
  here.
- **Grafana quirks met along the way:** a Loki *instant* query ignores `legendFormat` (fields are `Value #A`):
  name them with a `byFrameRefID` override; several series of one instant query reach the browser as rows of one
  table (`partitionByValues` splits them); a unit in the defaults also hits string columns (put it in an override).
- **An Alloy change is validated before the commit and deployed at once.** Alloy is not installed on the dev
  machine: copy the file to an empty folder in `/tmp` on the Mini and run `alloy validate` on it. After the push:
  `git pull`, `alloy validate /opt/homebrew/etc/alloy`, then `curl -X POST http://127.0.0.1:9320/-/reload`
  (`config.alloy`) or `brew services restart grafana/grafana/alloy` (`extra-args.txt`). A pulled change left
  unloaded goes live unattended at the next restart. `/-/reload` reloads on any method, a GET too.
- **The Loki image has no shell tools** (`cat`, `grep`, `rm`): check its config with `loki -verify-config` and
  `curl http://127.0.0.1:9310/config` on the Mini.
