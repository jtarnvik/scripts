# Server Mini — Project Context

Making the server Mini (192.168.1.204) recoverable after a catastrophic failure: its non-secret configuration in
git, its secrets and state in a weekly encrypted archive, and a rebuild checklist in `home-infra-manual.md`
(personal repo). **Being built:** the plan, its decisions and its step-by-step status are in `server-mini-plan.md`
in this folder. Read it before doing anything here, and continue from the first step not marked ✅.

The manual is the owner's file: say what you change in it.

## Rules

- **The owner follows each step to review and learn.** Do one step at a time, explain what it does and why, and
  stop for review before the next.
- **Anything that changes the Mini needs the owner's go-ahead**: files, symlinks, containers, LaunchAgents,
  installs. Reading does not. SSH: `ssh jesper@192.168.1.204`, with
  `export PATH=/opt/homebrew/bin:/Applications/Docker.app/Contents/Resources/bin:$PATH;` first. A read-only check
  must not pull an image either: `docker run` of an image that is not there downloads it.
- **No secrets in git, and none through Claude.** List secret files by name, compare them by checksum; never print
  their contents. The archive's private key is in the owner's Apple Passwords only.
