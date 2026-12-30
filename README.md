# Personal Scripts

A collection of automation scripts for my personal computers and home server.

Each script lives in its own folder and is self-contained — setup instructions are in the folder's own README or CLAUDE.md file.

## Scripts

| Folder         | What it does |
|----------------|-------------|
| `mysql-backup` | Weekly automated backup of a MySQL database running in Docker. Zips the backup and syncs it to iCloud. Sends a push notification on success or failure. |
| `paperless-ingest` | Uploads documents arriving in an iCloud Drive folder to Paperless-ngx through its API, with title and date from the filename. Moves refused or failed documents aside and sends a push notification. |
| `paperless-backup` | Weekly export of Paperless-ngx to a dated zip: the last 4 kept on the MediaOverflow mirror, the latest in iCloud. Sends a push notification on success or failure. |
| `glam-backup`  | Weekly rsync mirror of a folder on the Media SSD to the MediaOverflow RAID, deletions included; deleted and changed files are kept 4 weeks. Sends a push notification on success or failure. |
| `server-mini`  | Making the home server recoverable: its Docker Compose files, and a weekly archive of its settings, encrypted with `age`, to iCloud and the MediaOverflow mirror. Sends a push notification on success or failure. |
| `raid-watch`   | Daily check and weekly heartbeat for macOS Apple RAID sets. Sends a Pushover alert if a degraded or failed RAID is detected; weekly summary is always sent. |
| `maintenance`  | Tools to run by hand when something is wrong. `mini_network.py` shows which network port of the two Minis has hung, and restarts it through the other one. `no_subs.py` takes the movies without subtitles out of the TV app. |

## General setup

Each script, except those in `maintenance`, has its own configuration file that is **not** stored in git (it contains passwords and private keys). A template is provided in each folder — copy it and fill in your values.
