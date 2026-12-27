"""Time fresh local packages and one source edit in a warmed, staged Bazel module."""
import hashlib
import json
import os
from pathlib import Path
import secrets
from shutil import copytree
import subprocess
import sys
import time


def measure(command, package, binary):
    start = time.perf_counter()
    subprocess.run([*command, f"//{package}/rebookreader:rebookreader"],
                   check=True, stdout=sys.stderr)
    seconds = time.perf_counter() - start
    data = binary.read_bytes()
    verdict = binary.with_suffix(".verdict")
    theorem = binary.with_suffix(".theorem")
    if (not data or verdict.read_bytes() != data or not theorem.is_file()
            or binary.with_suffix(".verdict.axioms").exists()):
        sys.exit("Missing proof artifacts or verdict mismatch")
    return dict(seconds=seconds, sha256=hashlib.sha256(data).hexdigest(), size=len(data))


def time_package(arm, bin_dir, command):
    # Upstream proofs remain cached. Give the local app, engine and kernels
    # fresh labels, so their first build cannot reuse an earlier result.
    package = f"time_{arm}_{secrets.token_hex(6)}"
    stage = Path(package)
    copytree(arm, stage)
    for name in ("rebookreader", "rattlesuite"):
        build = stage / name / "BUILD.bazel"
        build.write_text(build.read_text().replace(f"//{arm}/", f"//{package}/"))
    binary = bin_dir / package / "rebookreader" / "rebookreader"
    project = measure(command, package, binary)
    source = stage / "rebookreader" / "src" / "session.rs"
    text = source.read_text()
    before, after = "Choose a book to inspect", "Select a book to inspect"
    if text.count(before) != 1:
        sys.exit("Cannot locate the CLI diagnostic to edit")
    source.write_text(text.replace(before, after))
    edit = measure(command, package, binary)
    if project["sha256"] == edit["sha256"]:
        sys.exit("Source edit did not change the executable")
    return dict(project=project, edit=edit)


if __name__ == "__main__":
    if len(sys.argv) < 3:
        sys.exit("Use build.sh timing after priming the upstream dependencies")
    results = {}
    arms = [("original", "rattle"), ("suite", "rattlesuite")]
    if os.environ.get("REVERSE") == "1":
        arms.reverse()
    for arm, name in arms:
        results[name] = time_package(arm, Path(sys.argv[1]), sys.argv[2:])
        print(name, results[name], file=sys.stderr, flush=True)
    print(json.dumps(results, indent=2))
