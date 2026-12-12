# Server Mini Plan — recoverable after a catastrophic failure

*Written 2026-12-11. Each step is marked ✅ when it is done and reviewed. **All done 2026-12-12**; the plan stays as the
record of the decisions.*

The server Mini (192.168.1.204, `MediaCreator`) runs Docker, MySQL, Caddy, GoDNS, the log stack, Paperless and the
three Java programs. Its code is on GitHub and its data is backed up (MySQL, Paperless and Paprika weekly to
iCloud), and `home-infra-manual.md` (personal repo) describes nearly every piece. What is missing:

- **No copy of its configuration and secrets.** Time Machine is not set up. The internal disk holds the
  `.conf` files of the `scripts` jobs, GoDNS's Cloudflare token, Caddy's origin certificate, the Paperless token
  and the GitHub deploy key; the Media SSD holds the compose files, every `.env` file (publicbackend, pbs,
  Transmission's WireGuard key, Paperless, Grafana), Jackett's indexers and Grafana's database. None of it is
  in git or in a backup.
- **No rebuild procedure.** The steps exist, spread over some 20 sections of the manual, and the
  non-obvious ones (the UniFi address reservation follows the MAC address, the macOS permission grants that must
  be clicked at the screen) appear nowhere as steps.

The goal is not a one-click restore but a rebuild that can be carried out mechanically, with Claude, from a
checklist, GitHub, iCloud and the password manager.

## What a failure costs today

| Scenario | Lost | Gaps |
|---|---|---|
| **A. The Mini dies, its disks survive** (likeliest) | The internal disk | Its secrets and settings, the setup |
| **B. The Media SSD dies** (1 TB, external) | `/Volumes/Media` | Compose and `.env` files, Jackett, Grafana's database; MySQL back to Sunday |
| **C. Fire or theft** | The Mini, the SSD, the MediaOverflow RAID | B, plus Paperless's MediaOverflow copy (iCloud's remains) |

## Decisions (the owner's, 2026-12-11)

1. **Non-secret configuration goes into git**, in this folder: the compose files of the Docker projects that are
   in no repo yet (`flaresolverr`, `jackett`, `mysql-mini`, `paperless`, `log-retention`) and Loki's config. Used in
   place, through symlinks from their folders on the Mini, as Alloy's config already is. `transmission-vpn` stays
   in cl-media, where it is.
2. **Secrets and state go into one encrypted archive, weekly**, by a launchd job of the usual kind (script,
   `.conf`, plist, Pushover, log), to iCloud (`PrivateData/Backups/ServerMini`) and to MediaOverflow. Well under
   50 MB; iCloud has room (1.5 TB free). Old archives pruned to the latest 8, so a replaced secret does not live on.
3. **Encrypted with `age` to a public key.** The Mini holds only the public key (in git, it is not secret), so no
   passphrase sits beside the archive. The private key is in **Apple Passwords** and nowhere else: without it the
   archives are useless, so it must be there before the first archive counts.
4. **MySQL stays weekly.** Up to a week of Overlord's and the SL app's changes can be lost; accepted.
5. **Not saved:** `cl-media/deployment/media` (`done`, `_later`: temporary), pbs's `deployment/recordings`, Loki's
   logs, Grafana's plugins (reinstalled), the built jars (rebuilt from tags), gluetun's server list (downloaded).
6. **glam needs no off-site copy** (its loss is accepted). iCloud would be acceptable only as one copy, never on
   another computer — which iCloud Drive cannot promise: it syncs to every Mac on the account, and the Mini would
   first write the 59 GB locally (89 GB free). So no, unless the owner decides otherwise.

## Steps

### Step 1 — Compose files into git ✅

Copy the five compose files (with their comments) and `loki-config.yaml` into `server-mini/docker/<project>/`,
replace each on the Mini with a symlink, and prove nothing changed: `docker compose config` before and after must be
identical, for every project. No container is recreated. Paths are relative to the project folder on the Mini, so
check that compose resolves them there and not in the repo. `.env`-style files and the
`docker-inspect-*.json`/`.bak-*` files stay where they are, out of git. Update the manual's *Docker containers*
table and `observability/CLAUDE.md`.

**Done 2026-12-12** (`fe71b00` and the commit marking this). The five compose files are symlinks on the Mini; the files
before are `docker-compose.yml.bak-server-mini` beside them. Checked with `docker compose config --hash '*'` against
each running container's `config-hash` label: nine of ten services equal, so untouched. Differences from the plan:
- **Two secrets taken out first, since this repo is public:** Paperless's `POSTGRES_PASSWORD`, now in
  `paperless/.env` on the Mini (`${POSTGRES_PASSWORD:?…}` in the file, same hash), and a login in a comment in
  log-retention's file.
- **Loki was recreated** (the tenth service; ready after 35 s, logs kept). Its config is mounted from `~/scripts`
  directly, like Grafana's provisioning, since a symlink as a bind mount source was not trusted to resolve inside
  Docker Desktop's VM. A change to it is deployed with `--force-recreate`: it is a single-file mount, and `git pull`
  replaces the file.

### Step 2 — The archive's key ✅

On the dev machine, `brew install age`; **the owner** runs `age-keygen -o key.txt`, stores the line
`AGE-SECRET-KEY-1…` in Apple Passwords (an entry *Server Mini backup key*), then deletes `key.txt`. The public key
(`age1…`, printed by `age-keygen`) goes into this folder as `recipient.txt`. The private key never passes through
Claude. `brew install age` on the Mini as well.

**Done 2026-12-12.** `age` 1.4.0 on both machines. The owner made the key with
`age-keygen 2>recipient.txt | grep '^AGE-SECRET-KEY' | tr -d '\n' | pbcopy`, so the private key was never on disk or
on screen, only on the clipboard, and checked the copy saved in Apple Passwords against `recipient.txt` with
`age-keygen -y` (match). Encrypting with `age -R recipient.txt` was tested on both machines. The key is of age's
post-quantum kind (`age1pq1…`, nearly 2,000 characters), so decrypting needs a recent `age`: 1.4.0 made it.

### Step 3 — The weekly archive job ✅

`server-mini/config-backup/`: `config_backup.sh`, `.conf.template` (Pushover keys), a plist
(`com.jtarnvik.configbackup`, Sunday 06:00, after the other backups), and **`paths.txt`, the list of what is
saved**, reviewable in git:

- the `scripts` jobs' `.conf` files; `~/.config/godns/config.json` and `com.godns.plist`; `~/.config/paperless/token`;
  `/etc/caddy/certs/`; `~/.ssh/github`, `~/.ssh/config`
- the `.env` files: `publicbackend.env`, `pbs.env`, `transmission-vpn/.env`, `paperless/docker-compose.env`,
  `paperless/.env` (since step 1), `log-retention/grafana.env`, `mysql-mini/mysql-root.env` (compose refuses to start
  without the file)
- state: Jackett's config without its logs, Grafana's `grafana.db`, Transmission's `/config` (torrent list,
  resume data), HandBrakeCLI's version
- a snapshot written by the script: `brew leaves`, `brew list --pinned`, `/Applications`, the LaunchAgents,
  `pmset -g`, `docker image ls`, the JDK, the clones and the tags they stand on

A missing path is an ⚠️, not a silent skip. First run by hand, then the owner reads the push.

**Done 2026-12-12** (`4f334a1`, `2803a79` and the commit marking this). 76 files, 212 KB, in both places; documented in
`config-backup/CLAUDE.md`. Saved beyond the list above: the Caddyfile, MySQL's `conf`, the three `build.just`, the shell's
files, `authorized_keys`, the Paperless ingest's `state.json`, and a checksum manifest for step 4. Learned:
- **A run by launchd is the only real test.** The dry run over SSH passed; the first launchd run hung on
  `HandBrakeCLI --version`, waiting for a Removable Volumes dialog on the Mini's screen. Its signing date is read with
  `codesign` instead, and every snapshot command is stopped after 60 s with a ⚠️: a hang sends no notification at all.
- Grafana's database is copied and the copy checked; `sqlite3` never opens the live file, whose locks are inside
  Docker's VM.

### Step 4 — Restore test ✅

The owner decrypts the first archive on the dev machine (`age -d -i <key from Passwords>`) into a scratch folder;
Claude compares checksums with the files on the Mini, without reading the secrets, and checks the snapshot.
Then the scratch copy is deleted.

**Done 2026-12-12**, with the archive of the same day, which had reached the dev machine through iCloud and equalled the
mirror's copy. The owner decrypted it with the key from Apple Passwords, following `config-backup/CLAUDE.md`. All 76 files
matched the manifest inside; 57 of the 58 saved files equalled the Mini's, the last being the Paperless ingest's
`state.json`, which changes as the job runs. File modes were kept (`600` on the keys). Grafana's database opened: 3 users, 2 tokens,
2 dashboards (in the table `resource`; the old `dashboard` table is empty). The snapshot has the MAC address, the
packages, the pins and the clones' versions. The restored folder was deleted.

### Step 5 — *Rebuilding the server Mini*, in the manual ✅

A new section: for each scenario, an ordered checklist, each step pointing at the section that already explains
it. Roughly: macOS and its settings (automatic login, `autorestart`, `sleep 0`, Remote Login) → **the UniFi
reservation moved to the new MAC address**, so it is 192.168.1.204 again → Homebrew and the snapshot's packages,
Oracle JDK, Docker Desktop → the archive restored, the `scripts`, cl-media, publicbackend and pbs clones →
MySQL from its dump, Paperless from its export → the Docker projects → LaunchAgents → **at the screen:** Full Disk
Access for `/bin/bash`, Removable Volumes for Alloy and rsync → the Java programs → the checks (UptimeRobot,
Grafana's Health, healthchecks.io).

**Done 2026-12-12.** The section has 14 steps and a table of which ones each scenario needs. Its names were checked against
the Mini, and its folder, symlink and copy-back commands were run in a scratch copy; the checklist as a whole has never been
carried out. What writing it turned up:
- **The MySQL dumps hold neither users nor `CREATE DATABASE`**, which no document said. The section has the SQL for both.
  **Restore tested the same day** (added to the plan on the owner's word), in a throwaway `mysql:8` container on the Mini
  with the backup of 2026-12-06 and the section's own commands: all four databases came back, 26 + 26 + 22 + 22 tables, and
  a new dump of them equalled the original in every line but the order of tables and how the character set is spelled.
- **The backup jobs go on last:** the Paperless backup keeps only its latest zip in iCloud, so one run against an empty
  Paperless would replace the good export.
- **Paperless needs its restore in every scenario:** its database is on the internal disk, its documents on the SSD.
- The three `build.just` are in git, so step 3's list no longer has them: an old copy would block the next `just pull`.
  HandBrakeCLI is downloaded by Overlord's `just build`, at the version pinned in its pom.

### Step 6 — Tidy up ✅

The unused Docker volume `transmission-vpn-config` (80 MB, most likely the old haugene setup: look inside, then
remove). The manual's *Last updated*.

**Done 2026-12-12.** The volume was the old haugene setup's, as the manual already said, and used by no container. It and that
setup's state folder `cl-media/deployment/torrent/transmission-home` (settings, no torrents) were deleted; Transmission and
gluetun ran on undisturbed.

**Left open:**
- **The rebuild checklist has never been carried out as a whole.** Correct it when it is used, and when the Mini changes.
- **A new service** needs a line in `config-backup/paths.txt` (the manual's *Adding Another Project*, step 7).
- **Paperless's Postgres superuser keeps the compose template's password** (from the observability plan). It is in
  `paperless/.env` since step 1; changing it means Postgres, `.env` and `docker-compose.env` together.
