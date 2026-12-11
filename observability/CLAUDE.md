# Observability — Project Context

Grafana dashboards, alert rules, data sources and the Alloy log collector for the production Mac Mini
(192.168.1.204), kept as files. **Being built:** the plan, its decisions and its step-by-step status are in
`observability-plan.md` in this folder. Read it before doing anything here, and continue from the first step not
marked ✅.

How the log stack runs (Loki, Grafana, Alloy, ports, macOS permission traps) is in `home-infra-manual.md`
(personal repo), *Log retention — Loki + Grafana + Alloy*. It is the owner's file: say what you change in it.

## Rules

- **The owner follows each step to review and learn.** Do one step at a time, explain what it does and why, and
  stop for review before the next.
- **Anything that changes the Mini needs the owner's go-ahead**: files, containers, Alloy, database users.
  Reading (SSH, `docker ps`/`logs`, Loki queries) does not. SSH: `ssh jesper@192.168.1.204`, with
  `export PATH=/opt/homebrew/bin:/Applications/Docker.app/Contents/Resources/bin:$PATH;` first.
- **Files here are the source of truth.** Build and change dashboards through the Grafana MCP in the `Drafts`
  folder, with uid `draft-<uid>`, then export them to `grafana/dashboards/json/` with the real uid
  (`./export-dashboard.sh draft-<uid> <uid>`) and delete the draft (decision 1 in the plan). Grafana refuses
  saves to a provisioned dashboard, so never draft under the real uid. The MCP cannot delete a dashboard: use
  `curl -X DELETE` on `/api/dashboards/uid/<uid>` with the token in `~/.config/mcp-grafana/editor-token`.
- **Alert rules go the same way**: drafted in `Drafts` in a group `draft-<group>` with uids `draft-<uid>`,
  exported with `./export-alert-rules.sh draft-<group> <group>` to `grafana/alerting/rules-<group>.yaml`
  (folder *Overlord & co*), then the drafts deleted (the script's header has the curl). The contact point and
  the notification policy hold secrets or are one tree: they are written as files directly, never drafted.
  A heartbeat rule needs `or vector(0)`: a stopped service gives no series, and no series never fires.
- **An Alloy change is validated before the commit and deployed at once.** Alloy is not installed on the dev
  machine: copy the file to an empty folder in `/tmp` on the Mini and run `alloy validate` on it. After the push:
  `git pull`, `alloy validate /opt/homebrew/etc/alloy`, then `curl -X POST http://127.0.0.1:9320/-/reload`
  (`config.alloy`) or `brew services restart grafana/grafana/alloy` (`extra-args.txt`). A pulled change left
  unloaded goes live unattended at the next restart. `/-/reload` reloads on any method, a GET too.
- **The Loki image has no shell tools** (`cat`, `grep`, `rm`): check its config with `loki -verify-config` and
  `curl http://127.0.0.1:9310/config` on the Mini.
- **No secrets in git.** Passwords and Pushover keys live in `grafana.env` in the base folder (`chmod 600`,
  loaded by the compose file) and are written as `$NAME` in the provisioning files: that works in all of
  them, while `$__env{NAME}` works in data source files but not in alerting files. Database users for
  Grafana are read only, made by `create-grafana-users.sh`, which the owner runs on the Mini.
- **A change to `grafana.env` needs `docker compose up -d --no-deps grafana`** (recreates the container).
  `docker compose restart grafana` keeps the old environment: enough for changed provisioning files, not for
  new or changed variables.
- **Alerting files are read only at startup** (unlike dashboards): deploy them with `docker compose restart
  grafana` in the base folder. In alerting files every `$` outside rule annotations is taken as a variable:
  write `$$` for a literal one (e.g. `{{ $$labels.service }}` in a contact point's message).
