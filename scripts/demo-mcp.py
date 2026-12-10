#!/usr/bin/env python3
"""Calls the app's assistant tools on a test copy holding the made-up demo household, the way an AI app would.

Build the app first (scripts/build-app.sh), then:

  scripts/demo-mcp.py new [--today 2026-12-10]       writes a demo data file in a new temporary folder, with the
                                                     assistant's reading and changes allowed, and prints its path
  scripts/demo-mcp.py call <data-file> <tool> [json]  calls one tool through build/Financy.app's financy-mcp, which
                                                     opens a test copy of the app on that file if none is open
  scripts/demo-mcp.py tools <data-file>               lists the tools and what each one takes
  scripts/demo-mcp.py quit <data-file>                quits the test copy and removes the temporary folder

It only works on a data file in a temporary folder, so it can never reach a real profile.
"""
import json
import os
import shutil
import subprocess
import sys
import tempfile

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
APP = os.path.join(ROOT, "build", "Financy.app")
MCP = os.path.join(APP, "Contents", "MacOS", "financy-mcp")
TEMP = os.path.realpath(tempfile.gettempdir())
PREFIX = "financy-demo-"
# Written by `new` beside the data file, holding that file's path: only a folder with it is ever used or removed.
MARKER = ".made-by-demo-mcp"


def fail(message):
    sys.stderr.write("demo-mcp: " + message + "\n")
    sys.exit(1)


def checked(path):
    """The data file's real path, refused unless it's exactly a demo file `new` made: finances.json, alone in a
    financy-demo-* folder directly in the temporary folder, with the marker naming that same file."""
    real = os.path.realpath(path)
    folder = os.path.dirname(real)
    if os.path.basename(real) != "finances.json" or os.path.dirname(folder) != TEMP \
            or not os.path.basename(folder).startswith(PREFIX):
        fail("refusing %s: it isn't a demo file from `demo-mcp.py new` (%s/%s*/finances.json)" % (real, TEMP, PREFIX))
    try:
        with open(os.path.join(folder, MARKER)) as f:
            marked = f.read().strip()
    except OSError:
        marked = None
    if marked != real:
        fail("refusing %s: it wasn't made by `demo-mcp.py new`" % real)
    return real


def today_of(data):
    with open(os.path.join(os.path.dirname(data), "today.txt")) as f:
        return f.read().strip()


def new(args):
    today = None
    if args[:1] == ["--today"] and len(args) > 1:
        today = args[1]
    if today is None:
        today = subprocess.check_output(["date", "+%Y-%m-%d"], text=True).strip()
    folder = os.path.realpath(tempfile.mkdtemp(prefix=PREFIX, dir=TEMP))
    data = os.path.join(folder, "finances.json")
    env = dict(os.environ, FINANCES_WRITE_DEMO=data, FINANCES_TODAY=today)
    subprocess.run(["swift", "run", "-c", "release", "EngineChecks"], cwd=ROOT, env=env, check=True,
                   stdout=subprocess.DEVNULL)
    with open(data) as f:
        demo = json.load(f)
    demo["settings"]["claudeReads"] = True
    demo["settings"]["claudeActs"] = True
    with open(data, "w") as f:
        json.dump(demo, f, indent=1, sort_keys=True)
    with open(os.path.join(folder, "today.txt"), "w") as f:
        f.write(today + "\n")
    with open(os.path.join(folder, MARKER), "w") as f:
        f.write(data + "\n")
    print(data)


class Connection:
    """financy-mcp on stdio, initialised."""

    def __init__(self, data):
        if not os.access(MCP, os.X_OK):
            fail("no %s: build the app first with scripts/build-app.sh" % MCP)
        env = dict(os.environ, FINANCES_DATA=data, FINANCES_TODAY=today_of(data))
        self.p = subprocess.Popen([MCP], stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
                                  env=env, text=True)
        self.next_id = 0
        self.request("initialize", {"protocolVersion": "2025-06-18", "capabilities": {},
                                    "clientInfo": {"name": "demo-mcp", "version": "1"}})
        self.send({"jsonrpc": "2.0", "method": "notifications/initialized"})

    def send(self, message):
        self.p.stdin.write(json.dumps(message) + "\n")
        self.p.stdin.flush()

    def request(self, method, params):
        self.next_id += 1
        self.send({"jsonrpc": "2.0", "id": self.next_id, "method": method, "params": params})
        while True:
            line = self.p.stdout.readline()
            if not line:
                fail("financy-mcp stopped before answering %s" % method)
            message = json.loads(line)
            if message.get("id") == self.next_id:
                if "error" in message:
                    fail("%s: %s" % (method, message["error"].get("message")))
                return message["result"]

    def close(self):
        self.p.stdin.close()
        self.p.wait(timeout=10)


def call(args):
    if len(args) < 2:
        fail("usage: demo-mcp.py call <data-file> <tool> [json-arguments]")
    data = checked(args[0])
    arguments = json.loads(args[2]) if len(args) > 2 else {}
    c = Connection(data)
    result = c.request("tools/call", {"name": args[1], "arguments": arguments})
    c.close()
    print("\n".join(part.get("text", "") for part in result.get("content", [])))
    if result.get("isError"):
        sys.exit(2)


def tools(args):
    if not args:
        fail("usage: demo-mcp.py tools <data-file>")
    c = Connection(checked(args[0]))
    for tool in c.request("tools/list", {})["tools"]:
        print("%s: %s" % (tool["name"], json.dumps(tool.get("inputSchema", {}).get("properties", {}))))
    c.close()


def quit_copy(args):
    if not args:
        fail("usage: demo-mcp.py quit <data-file>")
    data = checked(args[0])
    for pid in test_copies(data):
        subprocess.run(["kill", pid])
    shutil.rmtree(os.path.dirname(data), ignore_errors=True)


def test_copies(data):
    """The process ids of this build's app running with FINANCES_DATA set to exactly this file."""
    app_exe = os.path.join(APP, "Contents", "MacOS", "Financy")
    # ps -E puts the environment after the arguments, each variable a word of its own; the app takes no arguments.
    # A demo file's path has no spaces (it's in the temporary folder), so a whole word is the whole value.
    listing = subprocess.run(["ps", "-xEww", "-o", "pid=,command="], capture_output=True, text=True).stdout
    found = []
    for line in listing.splitlines():
        pid, _, command = line.strip().partition(" ")
        if command != app_exe and not command.startswith(app_exe + " "):
            continue
        if "FINANCES_DATA=" + data not in command[len(app_exe):].split(" "):
            continue
        # The executable itself, not only what the command line says it is.
        exe = subprocess.run(["ps", "-o", "comm=", "-p", pid], capture_output=True, text=True).stdout.strip()
        if exe == app_exe:
            found.append(pid)
    return found


commands = {"new": new, "call": call, "tools": tools, "quit": quit_copy}
if len(sys.argv) < 2 or sys.argv[1] not in commands:
    sys.stderr.write(__doc__)
    sys.exit(1)
commands[sys.argv[1]](sys.argv[2:])
