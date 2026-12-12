# Observability Plan — dashboards, heartbeats and alerts

*Written 2026-12-09. Each step is marked ✅ when it is done and reviewed. **All done 2026-12-11**; the plan stays as the record of the decisions.*

The Mini already collects the logs of every Java service in Loki, and Grafana shows them, but there are no
dashboards and no alerts. This plan adds:

- **Two dashboards:** *Health* (errors, warnings, and whether every service still logs) and *Activity* (what has
  happened: recodes, downloads, auto-searched torrents, Paperless imports, …).
- **Heartbeats**, so a quiet service can be told apart from a dead one, and **Grafana alerts** to Pushover when one
  goes missing.
- **The Docker containers' logs** (Paperless, Transmission, gluetun, MySQL, Jackett, FlareSolverr, …) and the
  Paperless ingest script's log in Loki, beside the Java services.
- **Everything as files under source control** in this folder: dashboards, alert rules, data sources and Alloy's
  config. The Mini runs them from its clone of this repo (`~/scripts`).

How the log stack itself runs (Loki, Grafana, Alloy, ports, the macOS permission traps) is in
`home-infra-manual.md` (personal repo), under *Log retention — Loki + Grafana + Alloy*. Read that section first.
It is the owner's file, and each step below says what changes in it.

## Working agreement

- **Claude does as much as it can; the owner follows each step, reviews it and learns from it.** A step is a
  unit worth reviewing on its own: big enough to mean something, small enough to understand in one sitting. Each
  step ends with a short *What to review* list.
- **Anything that changes the Mini is asked for first**, as everywhere else (cl-media's `CLAUDE.md`, *Live
  systems*): editing files there, restarting containers or Alloy, creating database users. Reading is free.
- **Steps 1–2 must come first; after that the order is a suggestion.** Steps that touch another repo (cl-media,
  publicbackend, priceengine-bill-splitter) are done in that repo's own session, released and deployed the usual
  way.

## Decisions

1. **The files in this repo are the source of truth; Grafana is where drafts are made.** Grafana loads
   *provisioned* dashboards and alert rules from files, and refuses UI saves to them. So the work loop is:
   Claude builds or changes a dashboard **through the Grafana MCP in a `Drafts` folder** (fast, visible at once, no
   deploy) → the owner looks at it → Claude **exports it to a JSON file here** → commit → `git pull` on the Mini →
   Grafana replaces the provisioned copy → the draft is deleted. A draft never lives long, so the UI and the files
   cannot drift apart for long.
   **A draft's uid is `draft-<uid>`**: Grafana refuses every save to a provisioned dashboard, through the API too
   (`Cannot save provisioned dashboard`), so a change to an existing dashboard is drafted as a copy, and a draft
   with the real uid would be taken over by the provisioned one. The export puts the real uid back, sets `id` to
   `null` and drops `version` (Grafana's save counter). It takes the dashboard as saved, from
   `/api/dashboards/uid/<uid>`, not the MCP's migrated view, so a diff shows only what was changed.
2. **Claude gets write access through a separate Grafana account and a separate MCP registration in this project
   only.** The `claude-code` account (Viewer) and its registration in every project stay as they are, read only.
   A local-scope registration with the same name `grafana` overrides the user-scope one, so in this project the
   same tools can write and everywhere else they cannot. The extra tools (dashboards, folders, alerting) cost
   context only in this project.
3. **The Mini's clone `~/scripts` is mounted into Grafana**, read only, as its provisioning folder. A deploy is
   `git pull`. Directories are mounted, never single files: Docker keeps a single-file bind mount pointing at the
   old file once `git pull` replaces it.
4. **Alloy's config moves into this repo too** (`/opt/homebrew/etc/alloy/config.alloy` becomes a symlink to it), so
   every collector change is a reviewed commit. Loki's config and the compose file stay in the base folder
   (`/Volumes/Media/production/log-retention`): they change about once a year.
5. **Secrets never go into git.** Data-source passwords and Pushover keys live in an env file in the base folder
   (`grafana.env`, `chmod 600`), and the provisioning files refer to them as `$NAME`.
6. **Loki keeps six months to start with, not 30 days.** 30 days took 8.8 MB (2026-12-09), so six months of the
   Java services alone is about 55 MB. The Docker containers (step 5) and paperless-ingest (step 6) add an unknown
   amount, so the period is set short first and raised towards a year once their volume is measured (step 13).
   The logs themselves are the history for the Activity dashboard.
7. **A heartbeat is one fixed log line every 15 minutes**, `Heartbeat`, written through the service's normal
   logging. It proves the whole chain (app → file → Alloy → Loki, or app → Loki4j → Loki), which is the question:
   *is anything stuck?* Silence alone proves nothing: pbs wrote 6 lines in the week before this plan.
8. **Statistics come from three places, each used for what it is good at:** log lines for events (a recode
   finished, a torrent added), MySQL `cl_prod` for current state (subscribed shows, unhandled shows, the watch
   list), Paperless's Postgres for document totals including the 2,528 imported before any log reached Loki.
   Panels that count log lines move to **dedicated statistics lines** (step 12), so rewording a human message
   can no longer silently zero a panel.

## Layout of this folder (when done)

| Path | What |
|---|---|
| `observability-plan.md` | This plan |
| `CLAUDE.md` | How to work in this folder |
| `alloy/config.alloy` | Alloy's config; `/opt/homebrew/etc/alloy/config.alloy` on the Mini links here |
| `alloy/extra-args.txt` | Alloy's flags, one per line; `/opt/homebrew/etc/alloy/extra-args.txt` links here |
| `grafana/datasources/*.yaml` | Loki (moved from the base folder), MySQL, Paperless Postgres |
| `grafana/dashboards/providers.yaml` | Tells Grafana where the dashboard JSON is |
| `grafana/dashboards/json/*.json` | One file per dashboard, each with a fixed `uid` |
| `grafana/alerting/*.yaml` | `contact-points.yaml`, `policies.yaml`, and `rules-<group>.yaml` per rule group |
| `export-dashboard.sh` | Exports a draft to `grafana/dashboards/json/<uid>.json` (decision 1) |
| `export-alert-rules.sh` | Exports a draft rule group to `grafana/alerting/rules-<group>.yaml` (decision 1) |
| `grafana/plugins/` | Empty (a `.gitkeep`): Grafana logs an error at start for a missing provisioning folder |

`grafana/` is what is mounted as Grafana's `/etc/grafana/provisioning`.

---

## Steps

### Step 1 — Write access for Claude ✅

**Goal:** Claude can create, change and delete dashboards, folders and alert rules, in this project only.

The owner, in Grafana (http://192.168.1.204:9300, as `admin`):
1. *Administration → Users and access → Service accounts → Add*: name `claude-code-editor`, role **Editor**.
2. *Add service account token*, no expiry, and copy it.

Claude, on the dev machine (with the owner's go-ahead):
3. `pbpaste | tr -d '[:space:]' > ~/.config/mcp-grafana/editor-token` and `chmod 600` it (the owner runs the
   `pbpaste` line, since the token is on their clipboard).
4. Check the tool category names with `mcp-grafana --help`, then register, from this repo's root:
   ```
   claude mcp add grafana -s local \
     -e GRAFANA_URL=http://192.168.1.204:9300 \
     -e GRAFANA_SERVICE_ACCOUNT_TOKEN_FILE=$HOME/.config/mcp-grafana/editor-token \
     -e GRAFANA_USAGE_STATS=disabled \
     -- /opt/homebrew/bin/mcp-grafana --enabled-tools=loki,datasource,search,dashboard,folder,alerting
   ```
   No `--disable-write`. `-s local` stores it in `~/.claude.json` for this project's path only, and nothing is
   committed.
5. In a new session in this project: `claude mcp list` shows `grafana` connected, and Claude creates a folder
   `Drafts` with a one-panel test dashboard, then deletes the dashboard.

**What to review:** what an Editor can and cannot do (dashboards, folders, alert rules: yes; data sources, users,
server settings: no, those need Admin); why local scope wins over user scope; that cl-media's sessions still
get 403 on a write.

**Manual:** *Claude Code access via MCP* gets the second account and registration.

**Done 2026-12-11.** Folder `Drafts` (uid `drafts`) created and kept for drafts; the test dashboard was created and
deleted. Learned: the MCP has **no tool that deletes a dashboard**, so a draft is deleted through Grafana's HTTP API
with the editor token (`curl -X DELETE …/api/dashboards/uid/<uid>`, in the manual) rather than by enabling the
catch-all `api` tool category. Links the MCP returns say `localhost:3000` (Grafana's `root_url` is unset). The
"defined in multiple scopes" warning from `claude mcp list` is the intended overlap.

### Step 2 — Dashboards as files: the provisioning pipeline ✅

**Goal:** a dashboard committed here appears in Grafana after `git pull` on the Mini, and a change to it after the
next pull, with no restart.

Claude:
1. Creates the folder layout above, with `grafana/datasources/loki.yaml` copied from the base folder (unchanged:
   uid `loki`), `grafana/dashboards/providers.yaml` (a file provider, folder `Overlord & co`, `allowUiUpdates:
   false`, re-read every 30 s), and one tiny dashboard, `json/hello.json`, with a fixed `uid` and one Loki panel.
2. Builds that dashboard as a draft through the MCP first and exports it, to try the loop in decision 1 once,
   small. **To check while doing it:** which dashboard schema Grafana 13 writes, and that the file provider
   accepts the exported JSON as is (`id` must be `null`, data sources referred to by uid).

The owner commits and pushes; then, with the owner's go-ahead, on the Mini:
3. `git pull` in `~/scripts`; in the compose file, replace `./grafana/provisioning:/etc/grafana/provisioning:ro`
   with `/Users/jesper/scripts/observability/grafana:/etc/grafana/provisioning:ro` (a `.bak-observability` copy
   first); `docker compose up -d grafana` (add `--no-deps`: without it, Loki is restarted too).
4. Change the panel title in the file, push, pull: the title changes in Grafana within a minute. **Docker Desktop
   file sharing is what showed Alloy stale files in October**, so this is the thing to watch. If a pull is not
   seen, the fallback is `docker compose restart grafana` as part of the deploy.

**What to review:** provisioning vs. a UI-made dashboard; why a provisioned dashboard cannot be saved from the UI;
what the `uid` is for (stable links, and what makes the file and the Grafana copy the same dashboard); why a
directory mount and not a file mount.

**Manual:** *Where things are* (provisioning now comes from `~/scripts`) and *Operating it* (deploying a dashboard).

**Done 2026-12-11.** Grafana 13 kept the draft as classic v1 JSON (`isV2: false`), and the file provider took the
export as is. The change test was picked up 3 s after the pull, with no restart: the directory mount sees new
files at once. Saving the provisioned dashboard through the MCP was refused, which led to the `draft-<uid>` rule
in decision 1. The base folder's `docker-compose.yml.bak-observability` and old `grafana/provisioning` are the
fallback. `hello` stays as a smoke test of the pipeline until Health exists (step 7), then goes. Empty
`alerting/` and `plugins/` folders were added, since Grafana logs `level=error` for each missing one at start.

### Step 3 — Keep six months of logs ✅

**Goal:** Loki keeps 183 days and answers queries over all of them.

With the owner's go-ahead, in `loki/loki-config.yaml` in the base folder (`.bak` first):
- `retention_period: 183d`.
- `max_query_length` raised to `4416h` (184 days; it defaults to 721 h, so a 30-day limit would stay on every query
  even with the logs kept longer), and any other limit that rejects a six-month range, found by trying one.
  Raising retention later (decision 6) means raising this with it.
- `docker compose restart loki`.

**Check:** a **range** query over 60 days, e.g. `sum(count_over_time({service="cl-media"}[1d]))` with start
`now-60d`, is accepted, and one over 200 days is refused; `du -sh data/loki` is noted, to see the growth a month
later. (An *instant* query with `[60d]` is no check: it has no range, so the limit never applies to it.)

**What to review:** keeping data (retention, enforced by the compactor) and querying it (limits) are separate
settings; why an instant query gets past the limit and a dashboard does not; the 30 days already lost are lost.

**Manual:** the retention bullet.

**Done 2026-12-11.** `retention_period: 183d`, `max_query_length: 4416h`; validated with `loki -verify-config`
before the restart, `loki-config.yaml.bak-observability` kept. Six months answers in 0.25 s (daily step) and 1.1 s
(hourly, all services), so `split_queries_by_interval` stays at its default. `data/loki` was 8.8 MB holding 30 days
(oldest line 2026-11-11). Learned: the Loki image has no `cat`, `grep` or `rm`, so checks go through Loki itself
(`-verify-config`, `/config`); Loki takes about 35 s to be ready after a restart, and Alloy loses nothing meanwhile.

### Step 4 — Alloy's config into the repo ✅

**Goal:** the same collection as today, but read from a reviewed file in git. No change in behaviour.

1. Claude copies `/opt/homebrew/etc/alloy/config.alloy` here as `alloy/config.alloy`, unchanged, and commits.
2. With the owner's go-ahead, on the Mini: `git pull`; keep the original as `config.alloy.bak-observability`
   (**not** ending in `.alloy`, since every `*.alloy` in that folder is loaded); replace it with a symlink to
   `~/scripts/observability/alloy/config.alloy`; `alloy validate` on the folder; `brew services restart
   grafana/grafana/alloy`. `extra-args.txt` (Alloy's flags) is moved the same way, and gets `--disable-reporting`.
3. **Check:** `alloy.err.log` says `start tailing file` for all three files, the Alloy UI shows every component
   healthy, and the count check in the manual (*Checking that a service's entries all arrived*) agrees for
   cl-media.

**What to review:** how a change to Alloy is deployed from now on (validate → commit → pull → validate → reload,
or restart for a flag, at once); that the symlink and its target are on the internal disk, so no new macOS
permission is asked for.

**Manual:** *Where things are* and *Adding a service*.

**Done 2026-12-11.** Both files byte-identical in the repo (`b73fd44`), then `--disable-reporting` alone
(`a13f4fd`). A throwaway Alloy on the Mini showed first that a symlink in the loaded folder is followed. After the
restart: all three files tailed, 9 components healthy, the cl-media count check 1,465 = 1,465 across the restart.
`alloy validate` replaced `alloy fmt`, which would only turn the indentation into tabs. Learned: `/-/reload`
reloads on a plain GET too.

### Step 5 — The Docker containers' logs ✅

**Goal:** every container on the Mini logs into Loki with the same labels as the Java services.

Claude writes, in `alloy/config.alloy`:
- `discovery.docker` + `loki.source.docker` on `unix:///var/run/docker.sock` (a link to the socket Docker Desktop
  gives `jesper`, the user Alloy runs as). This reads through Docker's API, **not** through file sharing, so the
  October problem does not return.
- `service` = the container's name (`paperless-webserver`, `transmission`, `gluetun`, `mysql-mini`, `jackett`,
  `flaresolverr`, `grafana`, `loki`, …). Proposed: all of them, and drop the noisy ones after a look at the volume.
- `level` parsed for the formats that matter (Paperless `[ts] [INFO] [logger]`, gluetun, MySQL), and otherwise
  Loki's own detected level.

Deploy as in step 4. **Check:** `{service="paperless-webserver"}` shows its mail check every 10 minutes, which is
Paperless's built-in heartbeat; a day later, `sum by (service) (count_over_time({service=~".+"}[24h]))` shows
whether any container is too chatty.

**What to review:** a Docker API source vs. a file source; how labels come from container metadata (relabelling).

**Manual:** *Services feeding it* gets the containers; *Paperless* loses "Paperless does not feed Loki".

**Done 2026-12-11** (`d2db602`). Every container but Jackett (see step 5b), `service` without compose's `-1`. A
`level` label is parsed for paperless-webserver, paperless-db, gluetun, mysql-mini and Transmission and mapped to
the Java services' words; the others rely on `detected_level` (`unknown` for Valkey). Lines older than 167 h are
dropped in Alloy: the first read took 288,946 lines and kept 9,048, a week. Counts per container in Loki matched
`docker logs` exactly. A dry run with `loki.echo` in a throwaway Alloy came first. Learned: a first read's old
lines can stay invisible for about 30 minutes (gluetun's three `ERROR`s did: Loki answers for anything older than
3 h from disk only); a very long query makes Loki log a warning per one-hour piece (1,337 for a 400-day search).

### Step 5b — Log rotation for the containers ✅

*Added 2026-12-11, at the owner's request, from what step 5 found.*

**Goal:** no container's Docker log grows without limit, and each container's settings are written down so it can
be recreated.

Found in step 5: Jackett, mysql-mini, FlareSolverr and all five Paperless containers use the `json-file` driver
with no `max-size`, so their logs inside Docker Desktop's VM only grow (Jackett: about a million lines since
2025-06; Paperless: 266,000 in five weeks). Transmission and gluetun already have `max-size: 10m`, `max-file: 3`;
Grafana and Loki use Docker's `local` driver, which rotates by default.

**Only after step 5 is verified:** a new log setting means recreating the container, which throws its Docker log
away. Loki holds the lines by then (the last seven days and everything after).

**Jackett first, and it is more than tidying:** its Docker log cannot be read forwards past 2026-02-26 (a day of
262,850 lines; reading from the start stops there, only `--tail` reaches today), so Alloy's Docker source, which
reads forwards, can never collect it. Step 5 leaves it out with `discovery.relabel "without_jackett"` in
`alloy/config.alloy`; once Jackett is recreated with a new, rotated log, that rule goes and Jackett's `level` is
checked like the others'. Its lines from before the recreate are not in Loki and are lost with the old log.

1. Per compose project (or `docker run` command, where a container has no compose file), with the owner's
   go-ahead: a `.bak-observability` copy first, then `logging: {driver: json-file, options: {max-size: 10m,
   max-file: "3"}}` (Transmission's values), `docker compose up -d <service>` one container at a time.
2. **Check:** `docker inspect -f '{{.HostConfig.LogConfig}}'` shows the options; the service answers; Alloy picks up
   the recreated container (its id changes) and its lines keep arriving in Loki.

**What to review:** where Docker keeps a container's log and why it is lost on recreate; `json-file` vs. `local`.

**Manual:** for **each container**, its section gets what is needed to recreate it: where its compose file (or
`docker run` command) is, image and tag, ports, volumes, environment (secrets named, not written), network, and the
log settings.

**Done 2026-12-11.** Jackett, mysql-mini and FlareSolverr got compose files in
`/Volumes/Media/production/<name>/` (from `docker inspect`, kept beside them; bind mounts with
`create_host_path: false`); Paperless's five containers a shared `x-logging`. All eight log with `local`,
3 × 10 MB. Each old container was renamed, not removed, until its successor checked out. Same images, no data
lost; MySQL stopped with `-t 60` (clean in 4 s), Overlord and publicbackend reconnected by themselves. Jackett's
exclusion rule went (`a529bd8`) and its level is parsed. Learned: a recreate sends Jackett's self-updated app back
to the image's version (v0.22.2035; YTS failed), so it is updated through its API at once; MySQL's root password
is lost, which costs nothing, since `jesper` has every privilege root has. The manual got *Docker containers —
how each is defined*, a *Jackett* section and container details for MySQL, FlareSolverr and Paperless.

### Step 6 — The Paperless ingest log, with a heartbeat ✅

**Goal:** the ingest job's events (uploaded, consumed, refused, alerts) are in Loki, and its being alive can be seen.

1. Claude changes `paperless-ingest/paperless_ingest.py` to write one `Heartbeat` line an hour (it runs every 60
   s and is quiet when idle), and gives each line a level (`INFO`, or `ERROR` for the `❌` alerts). The owner
   reviews it, then `git pull` on the Mini.
2. Claude adds a file source for `~/scripts/paperless-ingest/paperless_ingest.log` to `alloy/config.alloy`
   (`service="paperless-ingest"`) with a small parser for its `[2026-12-03 07:55:58] Consumed: …` lines. The file
   is on the internal disk, so no Removable Volumes grant is needed. **Check how the log is rotated**, if at all,
   since Alloy reads one fixed file name.
3. The backup log stays out (weekly, and it already alerts).

**What to review:** a parser for a format of our own; why the hourly heartbeat lives in the script and not in launchd.

**Manual:** *Services feeding it*; `paperless-ingest/CLAUDE.md` gets the heartbeat.

**Done 2026-12-11** (`23428d9`). Every line is `[time] LEVEL message` (INFO/WARN/ERROR; the wrapper's too), and
`Heartbeat` is logged at most once an hour after a run that did not crash, its time kept in `state.json`. The log is
not rotated and need not be (about 350 KB a year). Alloy reads it as `service="paperless-ingest"`, time from the
line, a traceback as one entry, lines older than 167 h dropped; a dry run on a copy with sample lines came first.
The first heartbeat reached Loki at 09:55:19, a minute after the deploy.

### Step 7 — Dashboard 1: Health ✅

**Goal:** one page answering "is anything wrong?".

Built as a draft, reviewed on screen, then exported (decision 1). **First:** a small `export-dashboard.sh
<draft-uid> <uid>` that does the export of decision 1 the same way every time, and deletes `hello`. Proposed
panels, settled at review:
- **Last line per service**, as a table: minutes since each service's latest line. Until the heartbeats exist
  (step 8) it is information, not a verdict.
- **Errors and warnings over time**, per service (stacked bars, one bar per hour).
- **Most frequent errors**, the last 24 hours, grouped by message pattern.
- **Latest errors and warnings**, a log panel with a service selector (a dashboard variable) at the top.
- Links from each row to *Explore* or *Drilldown → Logs* for that service.

**What to review:** a LogQL metric query (`count_over_time`, `sum by`), dashboard variables, and how the panel's
time range relates to the `[1h]` in a query.

**Done 2026-12-11.** `export-dashboard.sh` written (refuses a draft uid without `draft-`, a real uid with it, and an
unknown draft). `health.json` in *Overlord & co*, six panels: last line per service (an instant query over a fixed
7 days, `max_over_time` of each line's timestamp via `label_format ts={{ __timestamp__ | unixEpoch }}` and
`unwrap`, shown as "x minutes ago"), errors and warnings per hour (`detected_level`, min interval 1 h), activity
per hour (status history, an empty cell = a silent hour), the 20 most frequent errors in the time range (numbers,
ids and timestamps stripped with `regexReplaceAll` in `label_format`), and the latest errors and warnings. A service
selector (`${service:regex}`, All = `.+`) drives every panel; services and bars link to Logs Drilldown. `hello`
removed. Learned: a table fed by a Loki instant query names its value column `Value #A` after the merge (or after
the legend, if the query has a legend format), so a rename or override must match that name. Kept as a first
version; the owner will use it a while before asking for changes.

### Step 8 — Heartbeats in the Java services ✅

**Goal:** every Java service writes `Heartbeat` every 15 minutes, and Health shows a verdict per service.

Done in each repo's own session, as a small scheduled job (about ten lines), released and deployed the usual way:
- **cl-media**: Overlord and the media-importer (one repo, one release; the importer sends through Loki4j, so its
  heartbeat also proves that path).
- **publicbackend** (`sl-dashboard`) and **priceengine-bill-splitter** (`pbs`).

Then the Health dashboard's *last line* table becomes **last heartbeat**: green under 20 minutes, red over 35.

**What to review:** the job itself in one repo (the other two are copies); that the line goes through the normal
logger and appender, not around them.

**Done 2026-12-11.** Claude wrote `HeartbeatJob` (`@Scheduled(fixedRate = 15, timeUnit = MINUTES)`, `log.info
("Heartbeat")`, the first at startup) in publicbackend, pbs, Overlord and the media-importer (which also got
`SchedulingConfig` with `@EnableScheduling`), and a note in each repo's `CLAUDE.md`; builds and tests passed; the owner
reviewed, committed and deployed. First heartbeats in Loki 10:30–10:38. The ingest job's heartbeat went from hourly to
every 15 minutes (`263c547`) so one threshold fits all. Health's first panel is now **Last heartbeat**: minutes since
each service's last `Heartbeat` (or Paperless's mail check), `(${__to} - max_over_time(… | unwrap ts [7d]) * 1000) /
60000`, green / orange from 20 / red from 35. The line filter is `Heartbeat\s*$`: the media-importer's lines arrive
through Loki4j with a trailing newline, which `Heartbeat$` missed.

### Step 9 — Alerts to Pushover ✅

**Goal:** a push when a heartbeat stops, when Loki stops answering, and (proposed) when errors spike.

1. The owner makes a Pushover application `Grafana` (its own name and icon in the notifications) and puts its
   token and the user key in an env file in the base folder, which the compose file loads (`chmod 600`).
2. Claude drafts, through the MCP: the Pushover **contact point**, the **notification policy**, and the **alert
   rules**: one per heartbeat (cl-media, media-importer, sl-dashboard, pbs, paperless-ingest, plus Paperless's
   mail check), and one on errors per hour above a threshold, if wanted. Then exports them as provisioning YAML
   into `grafana/alerting/` (Grafana's alert export gives that format directly).
3. **Test:** a rule with a 2-minute window on a service that does not exist fires and resolves; then real windows.

**The trap to understand:** a service that has stopped produces **no series at all**, so a rule like "count < 1"
never sees a value below 1. Absence alerts must treat *No data* as firing (or use `absent_over_time`). This is the
most common mistake with heartbeat alerts.

**Known limit:** Grafana cannot report its own death or the Mini's. UptimeRobot cannot reach the LAN. Whether that
gap matters is a question for the last step.

**What to review:** contact point → notification policy → rule; *pending period* (how long before it fires) and
repeat interval; why secrets are env references.

**Manual:** a new *Alerts* subsection: what alerts, where, and how to silence one during maintenance.

**Done 2026-12-11** (`5a77cab`, `64280f0`). `grafana.env` in the base folder (`chmod 600`) holds the Pushover keys,
and the admin password moved there from the compose file (moved by script, never typed); the compose file loads
it with `env_file` (backup `docker-compose.yml.bak-alerting`). Provisioning files take `$NAME`, not `$__env{NAME}`
(that is the `.ini` syntax), and alerting files are read only at startup, so they deploy with `docker compose
restart grafana`. The contact point and the policy are files written directly (secrets, and one tree); the rules
were drafted in *Drafts* and exported with the new `export-alert-rules.sh`. Six rules, one per heartbeat: `sum(
count_over_time(…[30m])) or vector(0) < 1` for 5 minutes, so a push after 35 minutes without one, matching
Health's red; `or vector(0)` turns a stopped service's *no series* into 0 (checked against a service that does
not exist). No separate Loki rule: when Loki fails, every rule raises Grafana's `DatasourceError`, and the policy
groups those by alert name into one push. Tested: a 2-minute rule on a missing service pushed to the phone, and
pushed "OK" when pointed at pbs. The error-spike rule was left out until Health has shown what is normal.

### Step 10 — Data sources for MySQL and Paperless ✅

**Goal:** Grafana can read `cl_prod` and Paperless's database, read only.

With the owner's go-ahead:
1. **MySQL:** a user `grafana_ro` with `SELECT` on `cl_prod` only. Grafana reaches `mysql-mini` the way Overlord
   does, through `192.168.1.204:3306`.
2. **Paperless Postgres:** a role `grafana_ro` with `SELECT` on Paperless's tables. Its port is not published
   today. **Proposed:** publish it on `127.0.0.1` only (e.g. `127.0.0.1:5433:5432`), reached from Grafana as
   `host.docker.internal:5433`. The alternative, joining Grafana to Paperless's Docker network, would stop Grafana
   from starting whenever Paperless's stack is down. Decide at the step.
3. Claude writes `grafana/datasources/mysql.yaml` and `paperless.yaml` with passwords as `$NAME` from the env
   file of step 9.

**Check:** a test query in each from *Explore*.

**What to review:** why read-only users even on the LAN (a dashboard query is SQL text; a typo must not be able to
change anything); what `host.docker.internal` is.

**Manual:** MySQL and Paperless sections (new user, new port).

**Done 2026-12-11** (`fba677e`). Data sources *Overlord MySQL* (uid `cl-prod`, `host.docker.internal:3306`) and
*Paperless Postgres* (uid `paperless`, `host.docker.internal:5433`), each with `maxOpenConns: 3`. The users come
from `create-grafana-users.sh`, run by the owner on the Mini: it generates the passwords into `grafana.env`
(never printed) and passes them over stdin. MySQL `grafana_ro@'%'`: `SELECT` on `cl_prod`, 3 connections.
Postgres `grafana_ro`: `SELECT` on all tables and default privileges for new ones, 3 connections,
`statement_timeout=30s`, `default_transaction_read_only=on`. Paperless's Postgres published on
`127.0.0.1:5433` only (`docker-compose.yml.bak-grafana`; closed from the LAN, checked). Checked through Grafana:
reads work (2,542 documents; `cl_prod` the only database visible); writes refused by both (`UPDATE command
denied`, `read-only transaction`); a 35 s Postgres query stopped at 30 s. **MySQL has no time limit** (owner's
choice, option 1 of 3): Grafana strips SQL comments (`SELECT /*!50000 1 + */ 1` returned 1), so a
`MAX_EXECUTION_TIME` hint never arrives, and `init_connect` or a global limit would reach Overlord too.
**Lesson:** `docker compose restart` keeps a container's environment; a changed `env_file` needs `up -d`.

### Step 11 — Dashboard 2: Activity, first version ✅

**Goal:** "what has happened" over a chosen period, from what exists today.

Built as a draft, reviewed, exported. Proposed panels, all verified against real data before review:
- **Work orders finished, by result** (from `Work order N finished as Done|…`; 142 done and 7
  `PreparationError` in the week before this plan).
- **Recodes and average recode time** (from `Recode: Completed. - Total time: 00:09:47`).
- **Torrents added by the auto-search** (from `added torrents: N`; 67 that week).
- **Malware rejections, stalled-torrent restarts, automatic clean-ups** (from their INFO lines).
- **Media-importer:** files sent, items removed from Watched.
- **Paperless:** documents imported per month and in total (Postgres); the inbox size.
- **Current state (MySQL):** subscribed shows, unhandled shows, watch-list rows; manual torrent picks per week
  (`torrent_choice_batch`).

Each panel's description names the log line or table it reads, so a broken one can be traced.
MySQL queries must be cheap on their own (step 10: no time limit reaches MySQL): indexed columns and
`$__timeFilter`, tried in *Explore* first.

**What to review:** `| regexp` and `| unwrap` (turning a number in a line into a value), a SQL panel with
Grafana's time macros (`$__timeFilter`), mixing sources on one dashboard.

**Done 2026-12-11.** `activity.json`, uid `activity`, last 7 days by default. *Now* (MySQL and Postgres: subscribed
shows, new shows to triage (`tv_show.state = 'NEW'`), watch list, Paperless documents and inbox), *In the period*
(totals over `$__range`: work orders by result, recodes and their average time, torrents added by the auto-search
(Loki) and by hand (MySQL, a Mixed panel), the media-importer's adds and removals, torrent and show housekeeping,
Paperless documents added), *Over time* (work per hour, stacked). Changes from the list above:
- **Totals, not daily bars:** Loki labels a 1-day step by its end, `$__timeGroup` by its start, so mixed daily
  bars sit a day apart. Totals have no buckets; the timeline is hourly, where the offset does not matter.
- **Malware** is two rows in *Housekeeping* (no malware line in 180 days, so a panel of its own would be empty);
  "clean-ups" are `Auto clean-up of` and the ended-show clean-up. Paperless shows documents added in the period,
  not per month (all but a few came with November's import).
- **Every Loki total has `or vector(0)`**, so an empty period shows 0, not *No data* (as the heartbeat rules).
- **Overlord's DATETIME columns are Stockholm time**, MySQL's clock UTC: `CONVERT_TZ(…, 'Europe/Stockholm',
  '+00:00')` in a subquery, then `$__timeFilter` on the result (MySQL has the time-zone tables).
- **Grafana quirks, again:** a Loki *instant* query ignores `legendFormat` (fields are `Value #A`): names are set
  per query with `byFrameRefID` overrides. Several series of one instant query reach the browser as rows of one
  table: `partitionByValues` on `result` splits them, one bar each.
- The recode time `00:09:52` becomes a duration with `` label_format recode=`{{.h}}h{{.m}}m{{.s}}s` ``, `| keep
  recode` (one series), `| unwrap duration(recode)`.

### Step 12 — Statistics lines in Overlord and the media-importer ✅

**Goal:** Activity no longer depends on the wording of human log messages.

In cl-media's session: a dedicated logger (e.g. `STATS`) writing one logfmt line per event, for example
`event=recode kind=tv result=done seconds=587` or `event=torrent_added origin=AUTO_SEARCH`. Exact events and fields
are settled in that session: at least work order finished (type, result, duration), recode (kind, seconds), torrent
added (origin), episode marked downloaded, malware rejected, sent to the TV app, removed from Watched. Released and
deployed as usual; then Claude moves the Activity panels to `| logfmt`, keeping the old queries for the period
before the release, if wanted.

**What to review:** logfmt and why `key=value` beats prose for machines; that a statistics line is an interface,
like a REST field: changing it breaks a panel, so cl-media's `CLAUDE.md` gets a rule for it.

**Done 2026-12-11** (cl-media `d6dd8d07`, released as 3.20.6, deployed 15:16 / 15:19; first line 15:24). Done from
this session, the owner reviewing, committing and deploying, as in step 8. A `Stats` class in each app logs
`event=<name> key=value …` at INFO on the logger `STATS`; cl-media's `CLAUDE.md` (*Processing pipeline* →
*Statistics lines*) has the rule and the table of events and keys. Ten events: `work_order_finished` (type, result,
seconds since created), `recode` (kind, resolution, seconds), `torrent_add` (origin, outcome ADDED/BLOCKED/FAILED,
episode: every origin, so hand picks no longer need MySQL), `malware_removed` (stage), `stalled_torrent_restarted`,
`auto_cleanup`, `show_removed` (reason), `watched_removal_requested`, and the importer's `sent` (tv_app, complete,
seconds) and `removed_from_tv_app` (kind, removal). Activity reads them as
`{service="cl-media"} | logger="STATS" |= "event=recode" | logfmt event, seconds | event="recode"`: both apps put
the logger in Loki's structured metadata, so `| logger="STATS"` needs no text match, and `| logfmt` parses
Spring Boot's line prefix without an error (checked on 20 heartbeat lines each; an error would fail a metric query).
**New lines only** (owner's choice): a period before 2026-12-11 15:19 shows too little; each panel's description
names the old sentence for a search. Checked with a real line: `torrent_add` (panel and timeline). The other events'
queries run and return 0; the result grouping and the recode average await their first real lines.

### Step 13 — Wrap up ✅

- The manual's *Log retention* section is read through and brought up to date (it has been edited step by step).
- This folder's `CLAUDE.md` describes the finished setup and the draft-and-export loop; this plan is marked done.
- **Who watches the watcher?** Decide whether the gap from step 9 needs closing (e.g. a weekly "all well"
  Pushover from Grafana, like raid-watch's weekly heartbeat, so a missing one is noticed).
- **The Mini's disk and the retention period:** check `data/loki` a month after step 3 and step 5 against the
  estimate, and decide whether to raise retention from six months towards a year (decision 6).

**Done 2026-12-11** (`b8a095c` and the commit marking this). **Who watches the watcher: a dead man's switch** (the
owner's choice). The rule `Watchdog` (`rules-watchdog.yaml`) always fires while Grafana can ask Loki (`vector(1)`);
a route on `watchdog=true` sends it only to the webhook contact point `healthchecks.io`, every 5 minutes; the
check `grafana-mini` there (owner's account, period 10 min, grace 10 min) pushes through healthchecks.io's own
Pushover integration when the pings stop. The ping URL is `HEALTHCHECKS_PING_URL` in `grafana.env`. On a Loki
error the rule turns Normal (`execErrState: OK`), not Error, so no `DatasourceError` with its label keeps pinging.
Written as a file, not drafted: a draft fires at once and would have gone to the phone. First ping 18:15:07,
received (owner checked). **UptimeRobot stays:** it is the only check of the public path (DNS, Cloudflare, the
router, Caddy); the manual's *Monitoring* now sets the three monitors side by side. The manual's *Log retention*
was read through (30 days → 183 where stale, the Watchdog in *Alerts*, today's *Last updated* entries folded into
one), and this folder's `CLAUDE.md` rewritten for the finished setup. **Loki's size baseline: 10 MB** (2026-12-11
evening, every container feeding it; the Mini's disk 15 % used); the manual has the reminder.

**Left open, each small:**
- **2027-01-11:** measure `data/loki` again and decide on retention (decision 6). The reminder is in the manual.
- ~~**The first `work_order_finished` and `recode` statistics lines**~~ **Checked 2026-12-12**, with 62 statistics lines:
  every log query of *Activity*, run through Grafana, equalled an independent count of the raw lines (23 work orders: 22
  `Done`, 1 `PreparationError`; 3 recodes, 4.4 minutes on average), and the results show as bars of their own. Not seen on a
  real line yet: the importer's `sent` (nothing sent since its update), `malware_removed`, `show_removed` and a `BLOCKED`
  torrent.
- ~~**The Mini's `~/scripts` has a stray local commit**~~ **Done 2026-12-11:** `git reset --hard origin/main` there
  dropped `b93a083 chmod` (2026-05-24, only a file mode; nothing uncommitted, files equal to GitHub's), so a
  `git pull` fast-forwards again. `mysql_backup.sh` stays non-executable, which is fine: its LaunchAgent runs it
  with `/bin/bash`.
- **Paperless's Postgres superuser `paperless` keeps the compose template's password**, reachable from the Mini
  itself since step 10's loopback port. Changing it means Postgres and `docker-compose.env` together.
