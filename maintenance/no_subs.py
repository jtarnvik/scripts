#!/usr/bin/env python3
"""
Takes the movies of one genre that have no subtitles out of the TV app, and moves their files to Movies/no-subs, where they
wait to be given subtitles. Their backups are left alone.

    ./no_subs.py --list       only show which movies it would take
    ./no_subs.py --limit 1    take one movie, as a trial
    ./no_subs.py              take them all

Run it in Terminal on the media Mini, at its screen or through screen sharing: never over SSH, where macOS's question about
controlling the TV app cannot be answered. It shows the list and asks before it changes anything. See CLAUDE.md in this folder.
"""

import argparse
import json
import os
import struct
import subprocess
import sys
import unicodedata
from datetime import datetime
from pathlib import Path
from typing import BinaryIO, Dict, Iterator, List, Optional, Tuple

GENRE = "Jesper"
LIBRARY = Path("/Volumes/MediaStore/Movies/Library")
TARGET = Path("/Volumes/MediaStore/Movies/no-subs")
BACKUPS = Path("/Volumes/MediaBack2/Movies/Library")
RECORDS = Path.home() / "Library/Logs/no-subs"

OSASCRIPT_TIMEOUT_SECONDS = 180

# --- The TV app -------------------------------------------------------------------------------------------------------

READ_TRACKS = """
function run() {
  const tracks = Application('TV').libraryPlaylists[0].fileTracks;
  if (tracks.length === 0) {
    return '[]';
  }
  // One question per property, each answered for every track at once.
  const id = tracks.persistentID();
  const name = tracks.name();
  const genre = tracks.genre();
  const playedCount = tracks.playedCount();
  const dateAdded = tracks.dateAdded();
  const location = tracks.location();
  return JSON.stringify(id.map((_, i) => ({
    id: id[i],
    name: name[i],
    genre: genre[i],
    playedCount: playedCount[i],
    dateAdded: dateAdded[i] ? dateAdded[i].toISOString() : null,
    location: location[i] ? location[i].toString() : null
  })));
}
"""

# The same delete as the media-importer's tv-app-delete.js: the TV app leaves the file on disk.
DELETE_TRACK = """
function run(argv) {
  const tv = Application('TV');
  const library = tv.libraryPlaylists[0];
  const matches = library.fileTracks.whose({persistentID: argv[0]});
  if (matches.length !== 1) {
    throw new Error(matches.length + ' tracks with ID ' + argv[0] + ' in the TV app, not one');
  }
  tv.delete(matches[0]);
  return JSON.stringify(library.fileTracks.whose({persistentID: argv[0]}).length);
}
"""


class Problem(Exception):
    """Something that stops the script, worded for the person running it."""


def run_in_tv_app(script: str, *arguments: str):
    try:
        result = subprocess.run(["/usr/bin/osascript", "-l", "JavaScript", "-e", script, *arguments],
                                capture_output=True, text=True, timeout=OSASCRIPT_TIMEOUT_SECONDS)
    except subprocess.TimeoutExpired:
        raise Problem("The TV app did not answer. Is there a question on the screen?")
    if result.returncode != 0:
        if "-1743" in result.stderr:
            raise Problem("Terminal may not control the TV app. Allow it in System Settings → Privacy & Security → "
                          "Automation.")
        raise Problem(f"The TV app said no: {result.stderr.strip()}")
    return json.loads(result.stdout)


# --- Subtitles in a file ----------------------------------------------------------------------------------------------

SUBTITLE_HANDLERS = (b"sbtl", b"subt", b"clcp")  # Not "text": those are chapter names


def atoms(data: bytes) -> Iterator[Tuple[bytes, bytes]]:
    """The atoms directly in this data, as (type, content)."""
    offset = 0
    while offset + 8 <= len(data):
        size, kind = struct.unpack(">I4s", data[offset:offset + 8])
        header = 8
        if size == 1:
            size, header = struct.unpack(">Q", data[offset + 8:offset + 16])[0], 16
        elif size == 0:
            size = len(data) - offset
        if size < header:
            raise ValueError(f"an atom of {size} bytes")
        yield kind, data[offset + header:offset + size]
        offset += size


def read_moov(file: BinaryIO, file_size: int) -> bytes:
    """The atom that describes the tracks, without reading the picture and sound around it."""
    offset = 0
    while offset + 8 <= file_size:
        file.seek(offset)
        header = file.read(16)
        size, kind = struct.unpack(">I4s", header[:8])
        header_size = 8
        if size == 1:
            size, header_size = struct.unpack(">Q", header[8:16])[0], 16
        elif size == 0:
            size = file_size - offset
        if size < header_size:
            break
        if kind == b"moov":
            file.seek(offset + header_size)
            return file.read(size - header_size)
        offset += size
    raise ValueError("no moov atom")


def has_subtitles(path: Path) -> bool:
    with open(path, "rb") as file:
        moov = read_moov(file, path.stat().st_size)
    for kind, trak in atoms(moov):
        if kind != b"trak":
            continue
        for trak_kind, media in atoms(trak):
            if trak_kind != b"mdia":
                continue
            for media_kind, content in atoms(media):
                if media_kind == b"hdlr" and content[8:12] in SUBTITLE_HANDLERS:
                    return True
    return False


# --- Choosing the movies ----------------------------------------------------------------------------------------------

def same_text(text: str) -> str:
    """macOS may write "ö" as one character or as two."""
    return unicodedata.normalize("NFC", text)


def choose(tracks: List[dict]) -> List[dict]:
    """The genre's tracks in the Library folder whose files have no subtitles."""
    of_genre = [track for track in tracks if track["genre"] == GENRE]
    without, with_subtitles, elsewhere = [], 0, []
    for track in of_genre:
        path = Path(track["location"]) if track["location"] else None
        if path is None or same_text(str(path.parent)) != str(LIBRARY):
            elsewhere.append(track)
            continue
        try:
            if has_subtitles(path):
                with_subtitles += 1
            else:
                without.append(track)
        except (OSError, ValueError, struct.error) as error:
            print(f"  Left alone, its file cannot be read ({error}): {path.name}")
    print(f"{len(of_genre)} movies have the genre {GENRE}: {with_subtitles} with subtitles, {len(without)} without.")
    for track in elsewhere:
        print(f"  Left alone, not in {LIBRARY}: {track['name']} ({track['location'] or 'its file is gone'})")
    return sorted(without, key=lambda track: same_text(track["name"]).lower())


def leave_out_unsafe(movies: List[dict], tracks: List[dict]) -> List[dict]:
    uses: Dict[str, int] = {}
    for track in tracks:
        if track["location"]:
            uses[same_text(track["location"])] = uses.get(same_text(track["location"]), 0) + 1
    safe = []
    for movie in movies:
        path = Path(movie["location"])
        if (TARGET / path.name).exists():
            print(f"  Left alone, already in {TARGET.name}: {path.name}")
        elif uses[same_text(movie["location"])] > 1:
            print(f"  Left alone, in the TV app more than once: {path.name}")
        else:
            safe.append(movie)
    return safe


def names_with_backup() -> Optional[set]:
    try:
        return {same_text(Path(name).stem) for name in os.listdir(BACKUPS)}
    except OSError:
        return None


def show(movies: List[dict]) -> None:
    backups = names_with_backup()
    if backups is None:
        print(f"  Note: {BACKUPS} cannot be read, so it is not known which have a backup.")
    print()
    for number, movie in enumerate(movies, start=1):
        stem = same_text(Path(movie["location"]).stem)
        note = "" if backups is None or stem in backups else "   (no backup)"
        print(f"  {number:>3}  {Path(movie['location']).name}{note}")
    print()


# --- Moving them ------------------------------------------------------------------------------------------------------

def save_record(movies: List[dict]) -> Path:
    """What the TV app forgets about them: played count and the date they were added."""
    RECORDS.mkdir(parents=True, exist_ok=True)
    file = RECORDS / f"{datetime.now():%Y-%m-%d_%H%M%S}.json"
    file.write_text(json.dumps(movies, ensure_ascii=False, indent=2))
    return file


def take(movie: dict) -> None:
    source = Path(movie["location"])
    target = TARGET / source.name
    # Looked at again: a rename onto a file would replace it without a word.
    if target.exists():
        raise Problem(f"{target} exists already.")
    if not source.is_file():
        raise Problem(f"{source} is gone.")
    if run_in_tv_app(DELETE_TRACK, movie["id"]) != 0:
        raise Problem(f"{movie['name']} is still in the TV app. Its file was not moved.")
    try:
        source.rename(target)
    except OSError as error:
        raise Problem(f"{movie['name']} is out of the TV app, but its file is still in {LIBRARY}: {error}")


def run(arguments: argparse.Namespace) -> None:
    if not LIBRARY.is_dir():
        raise Problem(f"{LIBRARY} is not there. This script is for the media Mini, with MediaStore mounted.")
    print("→ Reading the TV app's library. If macOS asks whether Terminal may control TV, allow it.")
    tracks = run_in_tv_app(READ_TRACKS)
    print("→ Looking for subtitles in the files.")
    movies = leave_out_unsafe(choose(tracks), tracks)
    if arguments.limit is not None:
        movies = movies[:arguments.limit]
    if not movies:
        print("Nothing to move.")
        return
    show(movies)
    if arguments.list:
        print("Only a list: nothing was changed.")
        return

    print(f"These {len(movies)} are removed from the TV app, and their files moved to {TARGET}.")
    print("The TV app forgets their played status, date added and places in playlists. Backups are not touched.")
    if input(f"Type {len(movies)} to go ahead, anything else to stop: ").strip() != str(len(movies)):
        print("Nothing was changed.")
        return

    TARGET.mkdir(exist_ok=True)
    print(f"→ What the TV app knew about them is saved in {save_record(movies)}")
    done = 0
    try:
        for movie in movies:
            take(movie)
            done += 1
            print(f"  {done:>3} of {len(movies)}  {Path(movie['location']).name}", flush=True)
    finally:
        print(f"{done} of {len(movies)} moved to {TARGET}.")


def main() -> int:
    parser = argparse.ArgumentParser(description=f"Moves the {GENRE} movies without subtitles out of the TV app.")
    parser.add_argument("--list", action="store_true", help="only show which movies it would take")
    parser.add_argument("--limit", type=int, metavar="N", help="take no more than N movies")
    arguments = parser.parse_args()
    if arguments.limit is not None and arguments.limit < 1:
        parser.error("--limit must be at least 1")
    if "SSH_CONNECTION" in os.environ:
        print("Run this at the media Mini's screen, not over SSH: macOS asks its permission questions there.")
        return 1
    try:
        run(arguments)
    except Problem as problem:
        print(f"Stopped: {problem}")
        return 1
    except (KeyboardInterrupt, EOFError):
        print("\nStopped.")
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
