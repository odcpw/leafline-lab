"""Materialize three Bazel packages without modifying the shared source files."""
import argparse
from hashlib import sha256
from pathlib import Path
from shutil import copy2, copytree, ignore_patterns
import subprocess

APP = Path(__file__).resolve().parent
LIB = APP.parent / "rattlesuite"
# Digest of the complete unmodified original Bazel package, including proofs.
ORIGINAL = "5f4489d284fcced54ae91cde2d55546c2eef1309ea793f751d005191e4b86552"


def check_original(root):
    digest = sha256()
    for path in sorted(root.rglob("*")):
        if path.is_file():
            digest.update(path.relative_to(root).as_posix().encode() + b"\0")
            digest.update(sha256(path.read_bytes()).digest())
    if digest.hexdigest() != ORIGINAL:
        raise SystemExit("Historical sources changed. Update historical.patch to preserve the original.")



def apply_delta(root, patch):
    with (APP / patch).open("rb") as data:
        subprocess.run(
            ["patch", "--batch", "--quiet", "--forward", "--no-backup-if-mismatch", "--fuzz=0", "-p1"],
            cwd=root, stdin=data, check=True,
        )


def stage(module):
    module.mkdir(parents=True)
    for name in ("MODULE.bazel", "MODULE.bazel.lock", ".bazelversion"):
        copy2(APP / name, module)
    # Use identical application sources, flags and library boundaries.
    for arm in ("suite", "scalar"):
        for src in (APP, LIB):
            dest = module / arm / src.name
            for name in ("src", "proofs", "kernels"):
                if (src / name).is_dir():
                    copytree(src / name, dest / name)
            build = (src / "BUILD.bazel").read_text()
            (dest / "BUILD.bazel").write_text(
                build.replace("//rattlesuite", f"//{arm}/rattlesuite")
            )
    scalar = module / "scalar" / "rattlesuite"
    apply_delta(scalar, "original.patch")

    # Restore the historical single reader crate and its kernels dependency.
    # The model was split when the book engine moved to its own crate.
    original = module / "stdlib" / "reader"
    copytree(scalar / "kernels", module / "stdlib" / "kernels")
    copytree(scalar / "src", original / "src", ignore=ignore_patterns("lib.rt", "lettering.rs"))
    copy2(APP / "BUILD.bazel", original)
    for path in (APP / "src").iterdir():
        out = original / "src" / path.name
        if path.name == "model.rs":
            _, local = path.read_text().split("\n\n", 1)
            out.write_text(out.read_text() + local)
        elif path.name != "folders.rs":
            if path.is_dir():
                copytree(path, out)
            else:
                copy2(path, out)
    apply_delta(original, "historical.patch")
    check_original(module / "stdlib")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("module", type=Path, help="new output directory")
    stage(parser.parse_args().module.resolve())
