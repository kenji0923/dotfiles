"""Termux:Tasker entry point. One OpenSSH client per selected Windows profile."""
import asyncio
import fcntl
import ipaddress
import os
from pathlib import Path
import re
import signal
import socket
import subprocess
import sys
import time
import tomllib

HERE = Path(__file__).resolve().parent
CONFIG = HERE.parent / "ssh-tray" / "tunnels.toml"
STATE = Path.home() / ".termux" / "tunnels"
CONTROL = STATE / "control"
SELECTION = STATE / "selected"
NETWORKS = STATE / "networks"
PAUSED = STATE / "paused"
DELAYS = (5, 10, 30, 60)


def arguments(profile):
    host = profile["host"]
    if not re.fullmatch(r"[\w][\w.@-]*", host, re.ASCII):
        raise ValueError("Invalid SSH alias")
    flags = {"dynamic": "-D", "local": "-L", "remote": "-R"}
    for key in profile.keys() - {"host", *flags}:
        if key not in ("reconnect", "autostart", "use_ssh_config_forwards") or type(profile[key]) is not bool:
            raise ValueError(f"Invalid profile setting: {key}")
    rules = []
    for key, flag in flags.items():
        if not isinstance(profile.get(key, []), list):
            raise ValueError(f"Expected {key} array")
        for rule in profile.get(key, []):
            pattern = r"(?:(?:127\.0\.0\.1|localhost):)?([0-9]{1,5})"
            if key != "dynamic":
                pattern += r":[\w][\w.-]*:([0-9]{1,5})"
            match = re.fullmatch(pattern, rule, re.ASCII)
            if not match or any(not 0 < int(port) <= 65535 for port in match.groups()):
                raise ValueError(f"Invalid or non-loopback forward: {rule}")
            rules.extend([flag, rule])
    if not rules and not profile.get("use_ssh_config_forwards"):
        raise ValueError(f"No forwarding rules for {host}")
    return ["ssh", "-NTx", "-oBatchMode=yes", "-oStrictHostKeyChecking=yes",
            "-oExitOnForwardFailure=yes", "-oConnectTimeout=15", "-oControlMaster=no",
            "-oControlPath=none", "-oForkAfterAuthentication=no", "-oPermitLocalCommand=no",
            "-oServerAliveInterval=60", "-oServerAliveCountMax=3", *rules, host]


def profiles():
    data = tomllib.loads(CONFIG.read_text())
    if not data:
        raise ValueError("No profiles")
    for name, profile in data.items():
        if not re.fullmatch(r"[\w-]+", name, re.ASCII):
            raise ValueError(f"Bad profile name: {name}")
        arguments(profile)
    return data


def selected():
    return SELECTION.read_text().split() if SELECTION.exists() else ["linux2"]


def matches_vpn(output):
    # Android permits full ifconfig output even when "ifconfig tun0" fails.
    networks = NETWORKS.read_text().split() if NETWORKS.exists() else ["10.15.128.0/19"]
    tun = False
    for line in output.splitlines():
        if line and not line[0].isspace():
            tun = line.split()[0].rstrip(":") == "tun0"
        match = re.match(r"\s+inet\s+(?:addr:)?([0-9.]+)\b", line)
        if tun and match:
            addr = ipaddress.ip_address(match[1])
            return any(addr in ipaddress.ip_network(net) for net in networks)
    return False


def vpn():
    result = subprocess.run(["ifconfig"], stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
                            text=True, timeout=3)
    return matches_vpn(result.stdout)


def agent():
    return subprocess.run(["ssh-add", "-l"], stdout=subprocess.DEVNULL,
                          stderr=subprocess.DEVNULL, timeout=3).returncode == 0


async def maintain(name, profile, states):
    try:
        await connect(name, profile, states)
    except (OSError, ValueError, subprocess.SubprocessError) as exc:
        states[name] = str(exc)
        print(f"{name}: {exc}", file=sys.stderr)


async def connect(name, profile, states):
    delay = 0
    while True:
        if not vpn():
            states[name] = "VPN mismatch"
            return
        if not agent():
            states[name] = "Unlock the key in Termux (ssh-add)"
            return
        started = time.monotonic()
        states[name] = "starting"
        log = STATE / (name + ".log")
        if log.exists() and log.stat().st_size > 65536:
            log.replace(log.with_suffix(".old"))
        with log.open("ab") as errors:
            child = await asyncio.create_subprocess_exec(*arguments(profile), stderr=errors)
        states[name] = f"running (pid {child.pid})"
        try:
            code = await child.wait()
        finally:
            if child.returncode is None:
                try:
                    child.terminate()
                    await asyncio.wait_for(child.wait(), 2)
                except TimeoutError:
                    child.kill()
                    await child.wait()
                except ProcessLookupError:
                    pass
        if not profile.get("reconnect", True):
            states[name] = f"stopped ({code})"
            return
        if time.monotonic() - started >= 60:
            delay = 0
        states[name] = f"exit {code}, retry in {DELAYS[delay]}s"
        await asyncio.sleep(DELAYS[delay])
        delay = min(delay + 1, len(DELAYS) - 1)


async def supervise():
    data = profiles()
    states = {}
    tasks = {}
    loop = asyncio.get_running_loop()
    stop = asyncio.Event()
    for sig in (signal.SIGINT, signal.SIGTERM):
        loop.add_signal_handler(sig, stop.set)
    sleep_timer = None

    def start():
        for name in selected():
            if name not in tasks or tasks[name].done():
                tasks[name] = asyncio.create_task(maintain(name, data[name], states))

    async def handle(reader, writer):
        nonlocal sleep_timer
        try:
            action = await reader.readline()
            if stop.is_set():
                return
            if action == b"down\n":
                stop.set()
                return
            if action == b"screen-off\n" and not sleep_timer:
                sleep_timer = loop.call_later(60, stop.set)
            if action == b"up\n":
                if sleep_timer:
                    sleep_timer.cancel()
                    sleep_timer = None
                start()
            message = "\n".join(f"{key}: {value}" for key, value in states.items())
            writer.write((message or "starting").encode())
            await writer.drain()
        finally:
            writer.close()

    CONTROL.unlink(missing_ok=True)
    server = await asyncio.start_unix_server(handle, path=str(CONTROL))
    try:
        start()
        while not stop.is_set():
            try:
                await asyncio.wait_for(stop.wait(), 60)
            except TimeoutError:
                if not vpn() or all(task.done() for task in tasks.values()):
                    break
    finally:
        server.close()
        await server.wait_closed()
        for task in tasks.values():
            task.cancel()
        await asyncio.gather(*tasks.values(), return_exceptions=True)
        CONTROL.unlink(missing_ok=True)


def request(action):
    with socket.socket(socket.AF_UNIX) as client:
        client.settimeout(5)
        try:
            client.connect(str(CONTROL))
        except (FileNotFoundError, ConnectionRefusedError):
            return None
        client.sendall((action + "\n").encode())
        return client.recv(65536).decode()


def down():
    request("down")
    # Wait for all SSH children and the old manager to exit before rebinding ports.
    with (STATE / "worker.lock").open("w") as worker:
        for _ in range(80):
            try:
                fcntl.flock(worker, fcntl.LOCK_EX | fcntl.LOCK_NB)
                return
            except BlockingIOError:
                time.sleep(0.05)
        raise TimeoutError("Tunnel manager did not stop")


def up():
    names = selected()
    if not names or not vpn():
        down()
        return "No profiles selected" if not names else "VPN mismatch: stopped"
    data = profiles()
    if not set(names) <= data.keys():
        down()
        raise ValueError("Unknown profile, run choose again")
    status = request("up")
    if status:
        return status
    if status == "":
        down()
    if not agent():
        return "Unlock the key in Termux (ssh-add)"
    with (STATE / "manager.log").open("w") as log:
        proc = subprocess.Popen([sys.executable, __file__, "_run"], start_new_session=True,
                                stdin=subprocess.DEVNULL, stdout=log, stderr=log)
    for _ in range(60):
        time.sleep(0.05)
        if proc.poll() is not None:
            break
        status = request("status")
        if status:
            return status
    if proc.poll() is None:
        proc.terminate()
        proc.wait(timeout=4)
    raise RuntimeError(f"Startup failed: {STATE}/manager.log")


def choose():
    data = profiles()
    for i, name in enumerate(data, 1):
        mark = "x" if name in selected() else " "
        print(f"{i}. [{mark}] {name} ({data[name]['host']})")
    values = input("Numbers separated by spaces, 0 = none, Enter = cancel: ").split()
    if not values:
        sys.exit(0)
    indices = {str(i): name for i, name in enumerate(data, 1)}
    return [] if values == ["0"] else [indices[value] for value in values]


def command(action, args):
    if action == "pause":
        PAUSED.touch()
        down()
        return "Paused until next VPN connection"
    if action in ("resume", "status") and PAUSED.exists():
        return "Paused"
    if action in ("up", "restart", "down"):
        PAUSED.unlink(missing_ok=True)
    if action == "down":
        down()
        return "Stopped"
    if action in ("status", "screen-off"):
        status = request(action)
        if action == "status" and not status and selected() and vpn() and not agent():
            return "Stopped: unlock the key in Termux (ssh-add)"
        return status or "Stopped"
    if action in ("up", "resume"):
        return up()
    if action == "restart":
        down()
        return up()
    if action == "selected":
        return ",".join(selected())
    data = profiles()
    if action == "profiles":
        return ",".join(data)
    if action != "select":
        raise ValueError("Use up | down | pause | resume | screen-off | restart | status | choose | profiles | selected | select [names]")
    args = [item for arg in args for item in arg.split(",") if item]
    if not set(args) <= data.keys():
        raise ValueError("Unknown profile")
    temp = STATE / "selected.tmp"
    temp.write_text("\n".join(dict.fromkeys(args)))
    temp.replace(SELECTION)
    PAUSED.unlink(missing_ok=True)
    down()
    return up()


if __name__ == "__main__":
    os.umask(0o077)
    STATE.mkdir(parents=True, exist_ok=True)
    if not os.environ.get("SSH_AUTH_SOCK"):
        prefix = os.environ.get("PREFIX", "/data/data/com.termux/files/usr")
        os.environ["SSH_AUTH_SOCK"] = prefix + "/var/run/ssh-agent.socket"
    try:
        if sys.argv[1:] == ["_run"]:
            # Never replace the control socket of a live manager.
            with (STATE / "worker.lock").open("w") as worker:
                fcntl.flock(worker, fcntl.LOCK_EX | fcntl.LOCK_NB)
                asyncio.run(supervise())
        else:
            action = sys.argv[1] if len(sys.argv) > 1 else "status"
            args = sys.argv[2:]
            if action == "choose":
                action, args = "select", choose()
            # Serialize overlapping Tasker and terminal actions, including first startup.
            with (STATE / "lock").open("w") as lock:
                fcntl.flock(lock, fcntl.LOCK_EX)
                result = command(action, args)
                # Tasker uses these values directly as comma-separated dialog items.
                print(result, end="" if action in ("profiles", "selected") and not sys.stdout.isatty() else "\n")
    except (OSError, ValueError, KeyError, TypeError, RuntimeError, subprocess.SubprocessError) as exc:
        sys.exit(f"Tunnel error: {exc}")
