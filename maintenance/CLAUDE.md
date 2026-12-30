# Maintenance — Project Context

Tools run by hand on the dev machine when something at home is wrong. Nothing here is scheduled or has a configuration file.

## mini_network.py

Both Mac Minis have had their wired port hang while the machine ran on and Wi-Fi worked (2026-12-13 and 2026-12-29). The script
shows which port is down, saves what can explain it, and restarts it through the other port. Background and the commands by hand:
the home infrastructure manual, *The Mini does not answer*.

```
./mini_network.py          # check, then choose
./mini_network.py --all    # also offer to restart a port that answers: to rehearse, or when it only half works
```

1. **Pings** the router and the four ports at once. No answer from any of them means this computer's own network.
2. **Offers a restart** of a port that is down or loses packets, if the Mini's other port answers. With both down there is no way
   in, so it says to go to the machine.
3. **Saves the details first**, since a restart may wipe the traces: the port's state and counters, a ping out through it, and
   12 hours of the system log, in `~/Library/Logs/mini-network/`. The files are never cleaned up. Ctrl+C skips this.
   *When did it hang?* counts connections per minute: in a hang they are still tried, but none is completed.
4. **Restarts** after a yes, and pings for 30 s until the port answers.

### Rules

- **Only Python's standard library, 3.9 or later** (macOS's own `/usr/bin/python3` is 3.9): it must work the day something is
  broken. Hence also IP addresses, never names, since DNS may be what is down.
- **The addresses are at the top of the script** and are reserved in UniFi. Change them there and in the manual together. The Minis
  have *Private Wi-Fi Address* off, or the reservation stops matching.
- **`HostKeyAlias`** checks the Mini by the key known for its cable address, so ssh never asks about the Wi-Fi address.
- **`-n` on every remote network command**: a name lookup can hang on a machine whose port has.
- **The Mini's password goes straight to `sudo`** over `ssh -t`. The script never sees it; do not add a way to store it.
- **`trap "" HUP`** in the restart: if the login is cut off between down and up, the port is still turned on again.

### Tested

2026-12-30, against the real Minis: the check, the details, and that the log summary finds the hang of 2026-12-29 (21:13:38). The
port-down cases were simulated. The owner then rehearsed a restart of a working port with `--all`, and it worked. **Not tried: a
restart of a hung port from the script** (the same command by hand fixed the media Mini on 2026-12-29).
