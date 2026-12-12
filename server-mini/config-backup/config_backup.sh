#!/bin/bash
# =============================================================================
# config_backup.sh
#
# Weekly encrypted archive of what makes the server Mini the server Mini, and is
# in no git repo and no other backup: secrets, settings and small state files
# (step 3 of ../server-mini-plan.md).
#
#   1. The files to save are read from paths.txt. A missing one is a ⚠️, and the
#      rest is still saved.
#   2. A snapshot of the machine is written: Homebrew, apps, LaunchAgents, power
#      settings, Docker, the JDK, the clones and their versions.
#   3. Grafana's database is copied and the copy checked.
#   4. tar | age: the archive is encrypted to ../recipient.txt as it is written.
#      The Mini cannot open it again; the private key is in Apple Passwords.
#   5. The archive is copied to iCloud Drive and to the MediaOverflow mirror, and
#      all but the newest KEEP are deleted in each. One failing does not stop the
#      other.
#
# Pushover: a quiet ✅ on success, a ⚠️ when something was missing, a loud ❌ when
# there is no archive or a destination failed.
#
# Usage: config_backup.sh [--dry-run]
#   --dry-run  shows what would be saved; writes no archive, sends nothing.
#
# launchd: only bash and Apple's own tools read the external disks, under the
# Full Disk Access of /bin/bash. Homebrew's age gets its data through a pipe.
# =============================================================================

set -o pipefail
umask 077

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PATHS_FILE="$SCRIPT_DIR/paths.txt"
RECIPIENT_FILE="$SCRIPT_DIR/../recipient.txt"
ARCHIVE_PREFIX="server-mini-"
ARCHIVE_SUFFIX=".tar.gz.age"
SNAPSHOT_TIMEOUT=60
DRY_RUN=false
WARNINGS=()

# ── Load config ───────────────────────────────────────────────────────────────
load_config() {
  local config_file="$SCRIPT_DIR/config_backup.conf"

  if [ ! -f "$config_file" ]; then
    echo "ERROR: Config file not found: $config_file"
    echo "       Copy config_backup.conf.template to config_backup.conf and fill in the values."
    exit 1
  fi

  source "$config_file"

  local required_vars=(
    ICLOUD_DIR MIRROR_VOLUME MIRROR_DIR KEEP GRAFANA_DB PUSHOVER_USER_KEY PUSHOVER_API_TOKEN
  )
  local missing=()
  local var
  for var in "${required_vars[@]}"; do
    if [ -z "${!var:-}" ]; then
      missing+=("$var")
    fi
  done

  if [ ${#missing[@]} -gt 0 ]; then
    echo "ERROR: Missing required config variables: ${missing[*]}"
    exit 1
  fi
}

# ── Pushover notification ─────────────────────────────────────────────────────
# Usage: send_pushover <title> <message> <priority>
#   priority: -1 = quiet (no sound), 0 = normal, 1 = high
send_pushover() {
  local title="$1"
  local message="$2"
  local priority="$3"

  if [ "$DRY_RUN" = true ]; then
    echo "  (dry run — no notification: $title: $message)"
    return
  fi

  curl -s \
    --form-string "token=$PUSHOVER_API_TOKEN" \
    --form-string "user=$PUSHOVER_USER_KEY" \
    --form-string "title=$title" \
    --form-string "message=$message" \
    --form-string "priority=$priority" \
    https://api.pushover.net/1/messages.json > /dev/null
}

# Usage: fail <message> — logs, sends the ❌ and exits
fail() {
  echo "[$(date)] FAILED: $1"
  send_pushover "❌ Server Mini Backup Failed" "$1" 1
  exit 1
}

# Usage: warn <message> — logs, and is listed in the ⚠️ at the end
warn() {
  echo "  WARNING: $1"
  WARNINGS+=("$1")
}

# ── 1. What to save ───────────────────────────────────────────────────────────
# Reads paths.txt. Writes the existing paths, relative to /, to $WORK_DIR/include,
# and the "exclude" patterns to $WORK_DIR/exclude.
read_paths() {
  : > "$WORK_DIR/include"
  : > "$WORK_DIR/exclude"

  local line path
  while IFS= read -r line || [ -n "$line" ]; do
    case "$line" in
      "" | "#"*)
        continue
        ;;
      "exclude "*)
        echo "${line#exclude }" >> "$WORK_DIR/exclude"
        continue
        ;;
    esac

    path="${line/#\~/$HOME}"
    if [ -r "$path" ]; then
      echo "${path#/}" >> "$WORK_DIR/include"
    else
      warn "missing or unreadable: $line"
    fi
  done < "$PATHS_FILE"
}

# ── 2. Snapshot ───────────────────────────────────────────────────────────────
# Usage: snapshot <name> <command> [args…]
# Writes the command's output to snapshot/<name>.txt. A failing one is a ⚠️, and so is
# one that takes longer than SNAPSHOT_TIMEOUT seconds: a command waiting for a macOS
# permission dialog would otherwise hang the job for good, without any notification.
snapshot() {
  local name="$1"
  shift
  "$@" > "$CONTENT_DIR/snapshot/$name.txt" 2>&1 < /dev/null &
  local pid=$!

  local waited=0
  while kill -0 "$pid" 2>/dev/null; do
    if [ "$waited" -ge "$SNAPSHOT_TIMEOUT" ]; then
      kill "$pid"
      wait "$pid" 2>/dev/null
      warn "snapshot timed out (a permission dialog on the Mini's screen?): $name"
      return
    fi
    sleep 1
    waited=$((waited + 1))
  done

  if ! wait "$pid"; then
    warn "snapshot failed: $name"
  fi
}

clone_versions() {
  local git_dir repo
  for git_dir in "$HOME"/scripts/.git /Volumes/Media/production/*/.git; do
    repo="$(dirname "$git_dir")"
    echo "$repo  $(git -C "$repo" describe --tags --always)  $(git -C "$repo" remote get-url origin)"
  done
}

write_snapshot() {
  mkdir -p "$CONTENT_DIR/snapshot"
  snapshot macos sw_vers
  # The UniFi reservation for 192.168.1.204 is tied to this machine's MAC address
  snapshot network ifconfig en0
  snapshot power-settings pmset -g custom
  snapshot disks diskutil list
  snapshot applications ls -1 /Applications
  snapshot launch-agents ls -l "$HOME/Library/LaunchAgents"
  snapshot java /usr/libexec/java_home -V
  snapshot brew-leaves brew leaves
  snapshot brew-versions brew list --versions
  snapshot brew-pinned brew list --pinned
  snapshot brew-services brew services list
  snapshot docker-version docker version
  snapshot docker-containers docker ps -a --format '{{.Names}}  {{.Image}}  {{.Status}}'
  snapshot docker-images docker image ls --digests
  snapshot docker-volumes docker volume ls
  snapshot clones clone_versions
  # Not `HandBrakeCLI --version`: run by launchd, it needs a Removable Volumes grant of its own, and hangs on the
  # dialog. The signing date tells which release it is.
  snapshot handbrake codesign -dvv /Volumes/Media/production/cl-media/deployment/bin/HandBrakeCLI
}

# ── 3. Grafana's database ─────────────────────────────────────────────────────
# Grafana writes it from inside Docker's VM, where file locks do not reach the
# host. So sqlite3 never opens the live file (it might "repair" a transaction that
# Grafana is in the middle of): it is copied, and the copy is checked.
copy_grafana_db() {
  local copy="$CONTENT_DIR/grafana/grafana.db"
  mkdir -p "$CONTENT_DIR/grafana"

  local attempt
  for attempt in 1 2 3; do
    if [ ! -e "$GRAFANA_DB-journal" ] \
      && cp "$GRAFANA_DB" "$copy" \
      && [ "$(sqlite3 "$copy" 'PRAGMA integrity_check;' 2>&1)" = "ok" ]; then
      return
    fi
    sleep 5
  done

  rm -f "$copy"
  warn "no good copy of Grafana's database"
}

# ── 4. Archive ────────────────────────────────────────────────────────────────
# Checksums of everything saved, inside the archive, for checking a restore.
write_manifest() {
  (
    cd / && tar -cf - -X "$WORK_DIR/exclude" -T "$WORK_DIR/include" | tar -tf - | while IFS= read -r file; do
      if [ -f "/$file" ]; then
        shasum -a 256 "$file"
      fi
    done
    cd "$CONTENT_DIR" && find . -type f ! -name MANIFEST.sha256 | sed 's|^\./||' | sort | while IFS= read -r file; do
      shasum -a 256 "$file"
    done
  ) > "$CONTENT_DIR/MANIFEST.sha256"
}

# Usage: write_archive <file> — returns non-zero if tar or age failed
# The names go to tar as one list: the saved paths, relative to /, then everything in the content folder. A line
# "-C" in such a list makes tar change to the folder on the next line.
write_archive() {
  (
    cd / && { cat "$WORK_DIR/include"; printf -- '-C\n%s\n.\n' "$CONTENT_DIR"; } \
      | tar -czf - -X "$WORK_DIR/exclude" -T -
  ) | age -R "$RECIPIENT_FILE" > "$1"
}

# ── 5. Destinations ───────────────────────────────────────────────────────────
# Usage: is_mounted <volume path> — true if a file system is mounted exactly there
is_mounted() {
  mount | grep -qF " on $1 ("
}

# Usage: store <archive> <folder>
# Copies under a .partial name, compares, renames, and keeps the newest KEEP.
store() {
  local archive="$1"
  local dir="$2"
  local name
  name="$(basename "$archive")"

  if ! mkdir -p "$dir" \
    || ! cp "$archive" "$dir/$name.partial" \
    || ! cmp "$archive" "$dir/$name.partial" \
    || ! mv "$dir/$name.partial" "$dir/$name"; then
    rm -f "$dir/$name.partial"
    return 1
  fi

  # Dated names sort by date
  ls -1 "$dir" | grep -E "^$ARCHIVE_PREFIX[0-9-]{10}$ARCHIVE_SUFFIX\$" | sort -r | tail -n +"$((KEEP + 1))" \
    | while IFS= read -r old; do
      rm -f "$dir/$old"
      echo "  Deleted old archive: $dir/$old"
    done
}

# =============================================================================
# Main
# =============================================================================
main() {
  case "${1:-}" in
    "")
      ;;
    --dry-run)
      DRY_RUN=true
      ;;
    *)
      echo "Usage: $0 [--dry-run]"
      exit 1
      ;;
  esac

  load_config

  local archive_name
  archive_name="$ARCHIVE_PREFIX$(date +%Y-%m-%d)$ARCHIVE_SUFFIX"
  echo "[$(date)] Starting server Mini backup: $archive_name"

  # The snapshot, Grafana's copy and the finished archive are here for a few seconds: readable by the
  # owner only, and removed however the script ends
  WORK_DIR="$(mktemp -d)" || fail "Could not create a work folder."
  trap 'rm -rf "$WORK_DIR"' EXIT
  CONTENT_DIR="$WORK_DIR/content"
  mkdir -p "$CONTENT_DIR"

  read_paths
  if [ ! -s "$WORK_DIR/include" ]; then
    fail "None of the paths in paths.txt could be read."
  fi
  write_snapshot
  copy_grafana_db
  write_manifest

  local file_count
  file_count=$(wc -l < "$CONTENT_DIR/MANIFEST.sha256" | tr -d ' ')

  if [ "$DRY_RUN" = true ]; then
    echo "  Would save $file_count files:"
    sed -E 's/^[0-9a-f]+  /    /' "$CONTENT_DIR/MANIFEST.sha256"
    return
  fi

  local archive="$WORK_DIR/$archive_name"
  if ! write_archive "$archive"; then
    fail "Could not write the encrypted archive (tar or age failed, see the log)."
  fi
  local size
  size=$(du -h "$archive" | cut -f1 | tr -d ' ')
  echo "  Archive: $file_count files, $size"

  local failures=()
  if ! store "$archive" "$ICLOUD_DIR"; then
    failures+=("iCloud")
  fi
  if ! is_mounted "$MIRROR_VOLUME"; then
    failures+=("the mirror (not mounted)")
  elif ! store "$archive" "$MIRROR_DIR"; then
    failures+=("the mirror")
  fi

  local warning_text=""
  if [ ${#WARNINGS[@]} -gt 0 ]; then
    warning_text="$(printf '\n- %s' "${WARNINGS[@]}")"
  fi

  if [ ${#failures[@]} -gt 0 ]; then
    fail "Not stored in: $(printf '%s; ' "${failures[@]}")see the log.$warning_text"
  fi

  echo "[$(date)] Backup complete."
  if [ -n "$warning_text" ]; then
    send_pushover "⚠️ Server Mini Backup Incomplete" "$archive_name ($file_count files, $size) is stored, but:$warning_text" 0
  else
    send_pushover "✅ Server Mini Backup OK" "$archive_name: $file_count files, $size. In iCloud and on the mirror." -1
  fi
}

main "$@"
