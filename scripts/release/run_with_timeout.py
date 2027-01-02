#!/usr/bin/env python3
"""Run one foreground build or test, retaining its exit code and owned process group."""

import os
import signal
import subprocess
import sys
import time


def stop_group(child):
    # Do not reap the leader before signalling the group, to avoid PID reuse.
    try:
        os.killpg(child.pid, signal.SIGTERM)
        time.sleep(2)
        try:
            os.killpg(child.pid, signal.SIGKILL)
        except PermissionError:
            # Darwin can return EPERM when only the unreaped leader remains.
            # Confirm the group disappeared after reaping it. A live group
            # that cannot be signalled must still fail the operation.
            if child.poll() is None:
                raise
            os.killpg(child.pid, 0)
            raise
    except ProcessLookupError:
        pass
    child.wait()


def run(seconds, label, args):
    if seconds <= 0 or not args:
        raise ValueError("expected a positive timeout and command")
    interrupted = None

    def mark_interrupted(signum, _frame):
        nonlocal interrupted
        interrupted = signum

    for sig in (signal.SIGHUP, signal.SIGINT, signal.SIGTERM):
        signal.signal(sig, mark_interrupted)
    started = time.monotonic()
    # The shared simulator session descriptor must be inherited by the command.
    child = subprocess.Popen(args, start_new_session=True, close_fds=False)
    try:
        while interrupted is None:
            remaining = started + seconds - time.monotonic()
            if remaining <= 0:
                print(f"ERROR: {label} timed out after {seconds}s.", file=sys.stderr)
                return 124
            try:
                status = child.wait(timeout=min(remaining, 0.25))
                return status if status >= 0 else 128 - status
            except subprocess.TimeoutExpired:
                pass
        return 128 + interrupted
    finally:
        if child.returncode is None:
            stop_group(child)
        print(f"{label} elapsed: {time.monotonic() - started:.2f}s.", file=sys.stderr)


if __name__ == "__main__":
    sys.exit(run(int(sys.argv[1]), sys.argv[2], sys.argv[3:]))
