#!/usr/bin/env python3
"""Checks the scripts and settings without building the image. "./build.sh check" runs this in the
repository."""
import json
import re
import subprocess
import sys
import tempfile
import tomllib
from pathlib import Path

good = True


def report(what, problem):
    global good
    good = good and not problem
    print(f"{'FAILED' if problem else 'ok':7}{what}")
    if problem:
        print(problem)


def output_if_failed(command):
    result = subprocess.run(command, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
    return result.stdout.strip() or "failed" if result.returncode else ""


files = [f for f in Path().rglob("*") if f.is_file() and f.parts[0] not in (".git", "output")]
scripts = [f for f in files if re.match(rb"#!.*\b(ba)?sh\b", f.read_bytes()[:64])]
report(f"{len(scripts)} shell scripts", output_if_failed(["shellcheck", "--severity=warning", *scripts]))

release = re.search(r"^FROM \S+:(\d+) AS builder$", Path("Containerfile").read_text(), re.M)[1]
kickstart = tomllib.loads(Path("config.toml").read_text())["customizations"]["installer"]["kickstart"]["contents"]
with tempfile.NamedTemporaryFile("w", suffix=".ks") as f:
    f.write(kickstart)
    f.flush()
    report("the kickstart in config.toml", output_if_failed(["ksvalidator", "-v", f"F{release}", f.name]))

# Renovate says nothing when one of these stops matching; the updates just stop.
for manager in json.loads(Path(".github/renovate.json").read_text())["customManagers"]:
    patterns = [p.strip("/") for p in manager["managerFilePatterns"]]
    text = "".join(f.read_text() for f in files if any(re.search(p, str(f)) for p in patterns))
    found = [m for s in manager["matchStrings"] for m in re.finditer(s.replace("(?<", "(?P<"), text)]
    report(f"Renovate finds {manager['depNameTemplate']}",
           "" if len(found) == 1 else f"expected one match in {patterns}, found {len(found)}")

sys.exit(not good)
