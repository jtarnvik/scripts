# Server Mini — Project Context

Making the server Mini (192.168.1.204) recoverable after a catastrophic failure: its non-secret configuration in
git, its secrets and state in a weekly encrypted archive, and a rebuild checklist in `home-infra-manual.md`
(personal repo), *Rebuilding the server Mini*. Built 2026-12-11 and 12-12 from `server-mini-plan.md` in this folder, now
done: the plan stays as the record of the decisions and why they were made (read it before changing a decision).

The manual is the owner's file: say what you change in it.

## What is here

| Path | What |
|---|---|
| `docker/<project>/docker-compose.yml` | The compose files of `flaresolverr`, `jackett`, `mysql-mini`, `paperless` and `log-retention`. On the Mini, `/Volumes/Media/production/<project>/docker-compose.yml` is a symlink to `~/scripts/server-mini/docker/<project>/docker-compose.yml`; the env files and the data are in the production folder. `transmission-vpn` is in cl-media |
| `docker/log-retention/loki-config.yaml` | Loki's config, mounted into the container straight from the Mini's checkout |
| `config-backup/` | The weekly encrypted archive: script, file list (`paths.txt`), LaunchAgent. Its own `CLAUDE.md` is the documentation, restore included |
| `recipient.txt` | The public `age` key the weekly archive is encrypted to: `age -R recipient.txt`. Replacing it makes new archives need the new private key |

## Rules

- **This repo is public.** No password in a compose file, comments included: they go in an env file beside the
  symlink on the Mini (`chmod 600`), and the compose file refers to it (`env_file`, or `${NAME:?…}` from `.env`).
- **A compose change is applied at once:** after the push, `git pull` in `~/scripts` on the Mini, then `docker compose
  up -d` in the production folder (`--no-deps` for one service; Loki's config needs `--force-recreate` too). A pull
  without it leaves a change waiting for the next `up -d`.
- **What will a change recreate?** Compare `docker compose config --hash '*'` with each container's label
  `com.docker.compose.config-hash`: equal means untouched. Never print plain `docker compose config` from the Mini:
  it shows the env files' secrets.
- **The owner reviews to learn:** explain what a change does and why.
- **When something on the Mini changes** (a new service, a new env file, a permission, an app), check `paths.txt` and
  the manual's rebuild checklist too: both are only as good as their last update.
- **Anything that changes the Mini needs the owner's go-ahead**: files, symlinks, containers, LaunchAgents,
  installs. Reading does not. SSH: `ssh jesper@192.168.1.204`, with
  `export PATH=/opt/homebrew/bin:/Applications/Docker.app/Contents/Resources/bin:$PATH;` first. A read-only check
  must not pull an image either: `docker run` of an image that is not there downloads it.
- **No secrets in git, and none through Claude.** List secret files by name, compare them by checksum; never print
  their contents. The archive's private key is in the owner's Apple Passwords only.
