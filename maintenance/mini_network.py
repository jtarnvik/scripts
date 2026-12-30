#!/usr/bin/env python3
"""
Finds out which network port of the two Minis has hung, and restarts it through the other one.

    ./mini_network.py          check, then choose what to do
    ./mini_network.py --all    also offer to restart a port that answers, to rehearse or when it only half works

Needs nothing but Python 3.9 or later. See CLAUDE.md in this folder.
"""

import argparse
import re
import subprocess
import sys
import time
from collections import Counter
from concurrent.futures import ThreadPoolExecutor
from dataclasses import dataclass
from datetime import datetime
from pathlib import Path
from typing import List, Optional

# --- Settings: the addresses are reserved in UniFi ---------------------------------------------------------------------

SSH_USER = "jesper"
ROUTER = "192.168.1.1"
DETAILS_FOLDER = Path.home() / "Library/Logs/mini-network"

PINGS = 3
ANSWER_WAIT_SECONDS = 30
LOG_HOURS = 12
LOG_TIMEOUT_SECONDS = 120


@dataclass(frozen=True)
class Port:
    name: str
    device: str
    address: str
    restart_command: str


@dataclass(frozen=True)
class Mini:
    name: str
    cable: Port
    wifi: Port

    @property
    def ports(self) -> List[Port]:
        return [self.cable, self.wifi]

    def other(self, port: Port) -> Port:
        return self.wifi if port == self.cable else self.cable


def cable(address: str) -> Port:
    return Port("cable", "en0", address, "ifconfig en0 down; sleep 3; ifconfig en0 up")


def wifi(address: str) -> Port:
    return Port("Wi-Fi", "en1", address,
                "networksetup -setairportpower en1 off; sleep 3; networksetup -setairportpower en1 on")


MINIS = [
    Mini("Server Mini", cable("192.168.1.204"), wifi("192.168.1.111")),
    Mini("Media Mini", cable("192.168.1.96"), wifi("192.168.1.229")),
]

# --- The terminal -----------------------------------------------------------------------------------------------------

COLOURS = sys.stdout.isatty()


def coloured(code: str, text: str) -> str:
    return f"\033[{code}m{text}\033[0m" if COLOURS else text


def bold(text: str) -> str:
    return coloured("1", text)


def green(text: str) -> str:
    return coloured("32", text)


def yellow(text: str) -> str:
    return coloured("33", text)


def red(text: str) -> str:
    return coloured("1;31", text)


def step(text: str) -> None:
    """A brief comment on what is about to happen."""
    print(coloured("2", f"  → {text}"), flush=True)


# --- Ping -------------------------------------------------------------------------------------------------------------

@dataclass(frozen=True)
class PingResult:
    answers: int
    milliseconds: Optional[float]

    @property
    def is_up(self) -> bool:
        return self.answers > 0

    def __str__(self) -> str:
        if not self.is_up:
            return red("● DOWN")
        took = f"{self.milliseconds:.0f} ms" if self.milliseconds is not None else ""
        if self.answers < PINGS:
            return yellow(f"● unstable, {self.answers} of {PINGS} answers   {took}")
        return f"{green('● up')}   {took}"


def ping(address: str, count: int = PINGS) -> PingResult:
    result = subprocess.run(["/sbin/ping", "-n", "-c", str(count), "-i", "0.5", "-t", str(count + 2), address],
                            capture_output=True, text=True)
    return parse_ping(result.stdout)


def parse_ping(output: str) -> PingResult:
    received = re.search(r"(\d+) packets received", output)
    average = re.search(r"= [\d.]+/([\d.]+)/", output)
    return PingResult(int(received.group(1)) if received else 0, float(average.group(1)) if average else None)


def check_all() -> dict:
    """Pings the router and all the ports at once: address -> PingResult."""
    addresses = [ROUTER] + [port.address for mini in MINIS for port in mini.ports]
    with ThreadPoolExecutor(len(addresses)) as pool:
        return dict(zip(addresses, pool.map(ping, addresses)))


def show(results: dict) -> None:
    print()
    print(f"  {'Router':<13}{'':<7}{ROUTER:<16}{results[ROUTER]}")
    for mini in MINIS:
        for port in mini.ports:
            name = mini.name if port == mini.cable else ""
            print(f"  {name:<13}{port.name:<7}{port.address:<16}{results[port.address]}")
    print()


def explain(results: dict) -> None:
    """Says in words what the table means."""
    minis_up = any(results[port.address].is_up for mini in MINIS for port in mini.ports)
    if not results[ROUTER].is_up and not minis_up:
        print(red("Nothing answers, not even the router.") + " The problem is probably this computer's own network.")
        return
    if not results[ROUTER].is_up:
        print(yellow("The router does not answer") + ", though a Mini does.")
    for mini in MINIS:
        down = [port for port in mini.ports if not results[port.address].is_up]
        if len(down) == 2:
            print(f"{red(f'The {mini.name} does not answer at all.')} It is off, frozen or without network, so go to it:")
            print("  is it on, and does the screen wake? Unplug the network cable and put it back before you restart it.")
        elif down:
            print(f"The {mini.name} is running, but {red(f'its {down[0].name} port does not answer')}.")
        for port in mini.ports:
            if 0 < results[port.address].answers < PINGS:
                print(f"The {mini.name}'s {port.name} port {yellow('loses packets')}. Check again before you restart it.")
    if all(result.answers == PINGS for result in results.values()):
        print(green("Everything answers."))


# --- SSH --------------------------------------------------------------------------------------------------------------

def ssh_command(mini: Mini, via: Port, remote: str, interactive: bool = False) -> List[str]:
    options = ["-o", "ConnectTimeout=8", "-o", "ServerAliveInterval=5", "-o", "ServerAliveCountMax=3",
               # The machine's key is known by its cable address. This checks it whichever way we go in.
               "-o", f"HostKeyAlias={mini.cable.address}"]
    options += ["-t"] if interactive else ["-o", "BatchMode=yes"]
    return ["ssh", *options, f"{SSH_USER}@{via.address}", remote]


def read_over_ssh(mini: Mini, via: Port, remote: str, timeout: int) -> str:
    try:
        result = subprocess.run(ssh_command(mini, via, remote), capture_output=True, text=True, errors="replace",
                                stdin=subprocess.DEVNULL, timeout=timeout)
    except subprocess.TimeoutExpired:
        return f"(no answer within {timeout} s)\n"
    if result.returncode == 255:
        return f"(ssh failed: {result.stderr.strip()})\n"
    return result.stdout + result.stderr


# --- Details for debugging --------------------------------------------------------------------------------------------

def port_state_command(port: Port) -> str:
    """Read only. -n everywhere: a name lookup can hang when the port has."""
    device = port.device
    counters = f"netstat -n -I {device} -d | head -2"
    return "; ".join([
        "echo '== Machine'", "hostname", "date", "uptime",
        f"echo; echo '== Port {device}'", f"ifconfig {device}",
        "echo; echo '== Ethernet setting'", "networksetup -getmedia Ethernet",
        "echo; echo '== Default routes'", "netstat -rn -f inet | grep default",
        f"echo; echo '== Counters, 5 s apart, with pings to the router out through {device} in between'",
        counters, f"ping -n -c 5 -t 7 -b {device} {ROUTER}", counters,
    ])


def log_command(port: Port) -> str:
    """The port's events in the system log, and every connection that came in over it."""
    device = port.device
    predicate = (
        f'(process == "configd" AND eventMessage CONTAINS "{device}") OR (process == "kernel" AND ('
        'eventMessage CONTAINS "BCM5701" OR eventMessage CONTAINS[c] "link up" OR eventMessage CONTAINS[c] "link down" '
        f'OR (eventMessage CONTAINS "interface: {device}" AND (eventMessage BEGINSWITH "tcp connected" '
        'OR eventMessage BEGINSWITH "tcp connect incoming"))))')
    return f"/usr/bin/log show --style compact --last {LOG_HOURS}h --predicate '{predicate}' | grep '^20' | cut -c1-250"


def summarise_log(log: str) -> str:
    """When did connections stop being completed? That is when the port hung."""
    lines = log.splitlines()
    connected = [line for line in lines if "tcp connected" in line]
    incoming = [line for line in lines if "tcp connect incoming" in line]
    events = [line for line in lines if "tcp connect" not in line]
    summary = ["== When did it hang?"]
    if connected:
        summary.append(f"Last connection completed: {connected[-1][:19]}")
    else:
        summary.append(f"No connection completed in the last {LOG_HOURS} hours, or the log could not be read.")
    if incoming:
        summary.append(f"Last connection tried:     {incoming[-1][:19]}")
    if connected:
        tried, completed = Counter(line[:16] for line in incoming), Counter(line[:16] for line in connected)
        minutes = sorted(set(tried) | set(completed))
        last = minutes.index(connected[-1][:16])
        summary += ["", "Per minute around it: tried / completed"]
        summary += [f"  {minute}  {tried[minute]:>4} / {completed[minute]}" for minute in minutes[max(0, last - 5):last + 6]]
    summary += ["", f"== The port's events in the log: {len(events)}, the last 100 below", *events[-100:]]
    return "\n".join(summary) + "\n"


def save_details(mini: Mini, port: Port) -> None:
    via = mini.other(port)
    step(f"Reading the {port.name} port's state and {LOG_HOURS} hours of system log over the {via.name}. "
         "It can take two minutes; Ctrl+C skips it.")
    with ThreadPoolExecutor(2) as pool:
        state = pool.submit(read_over_ssh, mini, via, port_state_command(port), 40)
        log = pool.submit(read_over_ssh, mini, via, log_command(port), LOG_TIMEOUT_SECONDS)
        state_text, log_text = state.result(), log.result()
    summary = summarise_log(log_text)
    if log_text.startswith("("):
        summary = log_text + summary

    DETAILS_FOLDER.mkdir(parents=True, exist_ok=True)
    name = f"{datetime.now():%Y-%m-%d_%H%M%S}-{mini.name}-{port.name}.txt".lower().replace(" ", "-")
    file = DETAILS_FOLDER / name
    file.write_text(f"{mini.name}, {port.name} port ({port.device}, {port.address}), read over the {via.name}\n\n"
                    f"{state_text}\n{summary}")

    print()
    for line in state_text.splitlines():
        if re.search(r"\bup\b.*load|status:|^Active:|packets received|^\(", line):
            print(f"  {line.strip()}")
    for line in summary.splitlines():
        if line.startswith(("Last connection", "No connection", "(")):
            print(f"  {line}")
    step(f"Saved in {file}")


# --- Restart ----------------------------------------------------------------------------------------------------------

def restart(mini: Mini, port: Port) -> None:
    via = mini.other(port)
    print(f"\nThis turns the {mini.name}'s {port.name} port off for 3 seconds and on again, over the {via.name}.")
    print("File copies and films that go through it are interrupted.")
    if ask("Restart it? [y/N] ").lower() not in ("y", "yes"):
        print("Nothing was restarted.")
        return
    step(f"Logging in to {via.address}. The password asked for is the Mini's; this script does not see it.")
    # The trap: if the login were cut off half way, the port must still be turned on again.
    remote = f"sudo sh -c 'trap \"\" HUP; {port.restart_command}'"
    if subprocess.run(ssh_command(mini, via, remote, interactive=True)).returncode != 0:
        print(red("The restart command failed") + ", see above.")
        return
    wait_for_answer(mini, port)


def wait_for_answer(mini: Mini, port: Port) -> None:
    step(f"Restarted. Waiting up to {ANSWER_WAIT_SECONDS} s for {port.address} to answer.")
    started = time.monotonic()
    while time.monotonic() - started < ANSWER_WAIT_SECONDS:
        if ping(port.address, count=1).is_up:
            print(green(f"The {port.name} port answers again") + f", after {time.monotonic() - started:.0f} s.")
            return
        time.sleep(1)
    print(red(f"The {port.name} port still does not answer."))
    if port == mini.cable:
        print("  Unplug the network cable and put it back. If that does not help, restart the Mini:")
    else:
        print("  Look at the Wi-Fi menu on the Mini. If that does not help, restart it:")
    print(f"  ssh -t -o HostKeyAlias={mini.cable.address} {SSH_USER}@{mini.other(port).address} 'sudo shutdown -r now'")


# --- The menu ---------------------------------------------------------------------------------------------------------

def ask(question: str) -> str:
    return input(bold(question)).strip()


def run_menu(offer_all: bool) -> None:
    while True:
        step("Pinging the router and both Minis.")
        results = check_all()
        show(results)
        explain(results)

        choices = []
        for mini in MINIS:
            for port in mini.ports:
                is_suspect = offer_all or results[port.address].answers < PINGS
                if is_suspect and results[mini.other(port).address].is_up:
                    choices.append((f"Restart the {mini.name}'s {port.name} port (saves the details first)",
                                    mini, port, True))
                    choices.append((f"Only save the details of the {mini.name}'s {port.name} port", mini, port, False))

        print()
        for number, (text, *_) in enumerate(choices, start=1):
            print(f"  {number}) {text}")
        print("  c) Check again")
        print("  q) Quit\n")

        answer = ""
        while answer not in ("c", "q") and not (answer.isdigit() and 1 <= int(answer) <= len(choices)):
            answer = ask("Choose: ").lower()
        if answer == "q":
            return
        if answer == "c":
            continue
        _, mini, port, with_restart = choices[int(answer) - 1]
        try:
            save_details(mini, port)
        except KeyboardInterrupt:
            print("\nSkipped the details.")
        if with_restart:
            restart(mini, port)
        print()


def main() -> int:
    parser = argparse.ArgumentParser(description="Checks the network ports of the two Minis and restarts one that has hung.")
    parser.add_argument("--all", action="store_true", help="also offer to restart a port that answers")
    arguments = parser.parse_args()
    print(bold("Mini network check"))
    try:
        run_menu(arguments.all)
    except (KeyboardInterrupt, EOFError):
        print()
    return 0


if __name__ == "__main__":
    sys.exit(main())
