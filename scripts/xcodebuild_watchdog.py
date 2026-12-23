#!/usr/bin/env python3
"""Run xcodebuild with a hard timeout and always leave a readable log."""

import os
import signal
import subprocess
import sys
import threading
import time


def tail(path: str, count: int = 80) -> None:
    print(f"----- last {count} lines of {path} -----", flush=True)
    try:
        with open(path, "r", errors="replace") as handle:
            lines = handle.readlines()
    except FileNotFoundError:
        print(f"{path} was not created", flush=True)
        return
    for line in lines[-count:]:
        print(line, end="", flush=True)
    print(f"----- end of {path} -----", flush=True)


def shutdown_simulators() -> None:
    try:
        subprocess.run(["xcrun", "simctl", "shutdown", "all"], check=False, timeout=30)
    except FileNotFoundError:
        print("xcrun is not available; skipped simulator shutdown", flush=True)
    except subprocess.TimeoutExpired:
        print("WATCHDOG: simctl shutdown exceeded 30 seconds", flush=True)


def kill_group(pid: int, sig: signal.Signals) -> None:
    try:
        os.killpg(pid, sig)
    except ProcessLookupError:
        pass


def main() -> int:
    if len(sys.argv) < 4:
        print("usage: xcodebuild_watchdog.py <seconds> <log-path> <command...>", file=sys.stderr)
        return 2

    timeout = int(sys.argv[1])
    log_path = sys.argv[2]
    command = sys.argv[3:]
    print(f"Watchdog {timeout}s: {' '.join(command)}", flush=True)

    log = open(log_path, "w")
    process = subprocess.Popen(
        command,
        stdout=subprocess.PIPE,
        stderr=subprocess.STDOUT,
        text=True,
        bufsize=1,
        start_new_session=True,
    )
    assert process.stdout is not None

    def pump() -> None:
        assert process.stdout is not None
        for line in process.stdout:
            log.write(line)
            log.flush()
            print(line, end="", flush=True)

    reader = threading.Thread(target=pump, daemon=True)
    reader.start()
    deadline = time.monotonic() + timeout
    timed_out = False
    while process.poll() is None:
        if time.monotonic() >= deadline:
            timed_out = True
            break
        time.sleep(0.2)

    if timed_out:
        print(f"WATCHDOG: command exceeded {timeout} seconds", flush=True)
        kill_group(process.pid, signal.SIGTERM)
        try:
            process.wait(timeout=20)
        except subprocess.TimeoutExpired:
            kill_group(process.pid, signal.SIGKILL)
            process.wait(timeout=10)
        reader.join(timeout=5)
        log.close()
        shutdown_simulators()
        tail(log_path)
        return 124

    reader.join(timeout=5)
    code = process.wait()
    log.close()
    if code != 0:
        shutdown_simulators()
        tail(log_path)
    return code


if __name__ == "__main__":
    sys.exit(main())
