# Config Backup — Project Context

Weekly encrypted archive of what makes the server Mini the server Mini and is in no git repo and no other backup:
secrets, settings and small state files. Step 3 of `../server-mini-plan.md`; the databases, Paperless and Paprika
have their own backups.

## What the script does

Every Sunday at 06:00, after MySQL (02:00), Paprika (03:00), Paperless (04:00) and glam (05:00):

1. **Reads `paths.txt`**, the reviewed list of files and folders. A missing one is a ⚠️; the rest is still saved.
2. **Writes a snapshot** of the machine as text files: macOS, the MAC address (the UniFi reservation follows it),
   power settings, disks, apps, LaunchAgents, the JDK, Homebrew, Docker, the clones with their versions, HandBrakeCLI's signature
   (its signing date tells the release). Each command gets 60 seconds.
3. **Copies Grafana's database** and checks the copy. `sqlite3` never opens the live file: Grafana's locks are inside
   Docker's VM, out of the host's sight.
4. **Encrypts** with `tar | age` to `../recipient.txt`. The Mini cannot open its own archives. The snapshot, Grafana's
   copy and the archive are in a private temporary folder for a few seconds, removed however the script ends.
5. **Stores** `server-mini-YYYY-MM-DD.tar.gz.age` in `iCloud Drive/PrivateData/Backups/ServerMini` and
   `/Volumes/MediaOverflow/Backups/server-mini`, compared byte for byte, the newest 8 kept in each, so a replaced
   secret is gone from the archives after two months. One destination failing does not stop the other.

**A new service with an env file or settings of its own needs a line in `paths.txt`.** Nothing warns about a file that
was never listed. Removing a service means removing its line, or the ⚠️ comes every week.

## Files

| File | Committed | Purpose |
|------|-----------|---------|
| `config_backup.sh` | ✅ | The script. `--dry-run` lists what would be saved, stores and sends nothing |
| `paths.txt` | ✅ | What is saved, and the exclude patterns |
| `config_backup.conf.template` | ✅ | Config template — production values filled in, Pushover keys empty |
| `config_backup.conf` | ❌ | Local config with the Pushover keys |
| `com.jtarnvik.configbackup.plist` | ✅ | launchd agent, Sunday 06:00 |

## Setup (on the Mini)

Needs `age` (`brew install age`).

```bash
cd ~/scripts/server-mini/config-backup
cp config_backup.conf.template config_backup.conf
chmod 600 config_backup.conf
# the Pushover keys are the same as the Paperless backup's; a later line wins over the template's empty ones
grep '^PUSHOVER_' ../../paperless-backup/paperless_backup.conf >> config_backup.conf

./config_backup.sh --dry-run
cp com.jtarnvik.configbackup.plist ~/Library/LaunchAgents/
launchctl load ~/Library/LaunchAgents/com.jtarnvik.configbackup.plist
launchctl start com.jtarnvik.configbackup      # a first run the way launchd does it
tail -f config_backup.log
```

Only bash and Apple's own tools read the external disks, under `/bin/bash`'s Full Disk Access. `age` is Homebrew's
and would need a Removable Volumes grant of its own, so it gets its data through a pipe and writes to the internal disk.
**Test a change with `launchctl start`, not only by hand or over SSH:** those have other permissions. The first run
(2026-12-12) hung on `HandBrakeCLI --version`, waiting for a permission dialog on the Mini's screen, after a dry run over
SSH had passed.

## Notifications

| When | Pushover |
|------|----------|
| Archive stored in both places | quiet ✅ with the number of files and the size |
| Stored, but a listed file, a snapshot command or Grafana's database was missing | normal ⚠️ with the list |
| No archive (`tar` or `age` failed), or a destination failed | loud ❌ |

## Restoring

On any Mac with `age` (1.4.0 or later; the key is of the post-quantum kind). Copy the key from Apple Passwords, entry
*Server Mini backup key*, then:

```bash
mkdir -m 700 ~/mini-restore && cd ~/mini-restore
age -d -i <(pbpaste) /path/to/server-mini-YYYY-MM-DD.tar.gz.age | tar -xzf -
pbcopy < /dev/null
shasum -a 256 -c MANIFEST.sha256 | grep -v ': OK$'      # prints nothing when everything is intact
```

The files are under their original paths without the leading `/` (`Users/jesper/…`, `Volumes/Media/…`, `etc/caddy/…`),
beside `snapshot/` and `grafana/grafana.db`. Copy back what is needed, then delete the folder: it holds every secret
in plain text.
