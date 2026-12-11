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
  folder, with uid `draft-<uid>`, then export them to `grafana/dashboards/json/` with the real uid and delete the
  draft (decision 1 in the plan). Grafana refuses saves to a provisioned dashboard, so never draft under the real
  uid. The MCP cannot delete a dashboard: use `curl -X DELETE` on `/api/dashboards/uid/<uid>` with the token in
  `~/.config/mcp-grafana/editor-token`.
- **No secrets in git.** Passwords and Pushover keys are `$__env{…}` references to the env file in the base folder.
