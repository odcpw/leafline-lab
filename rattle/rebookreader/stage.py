"""Generate the two Bazel packages from one application and one reader engine."""
import argparse
from pathlib import Path
from shutil import copy2, copytree

APP = Path(__file__).resolve().parent
LIB = APP.parent / "rattlesuite"


def stage(module):
    module.mkdir(parents=True)
    for name in ("MODULE.bazel", "MODULE.bazel.lock", ".bazelversion"):
        copy2(APP / name, module)
    for arm in ("suite", "original"):
        for source in (APP, LIB):
            dest = module / arm / source.name
            for name in ("src", "proofs", "kernels"):
                if (source / name).is_dir():
                    copytree(source / name, dest / name)
            build = (source / "BUILD.bazel").read_text()
            if source == LIB and arm == "original":
                # Substitute the general implementations without changing
                # the application, the shared reader engine or compiler flags.
                copy2(APP / "general.rs", dest / "src" / "backend.rs")
                build = build.replace(
                    '        "@rattle//examples/zlib/inflate",',
                    '        "@rattle//examples/zlib/inflate",\n'
                    '        "@rattle//examples/zlib/zip",',
                )
            (dest / "BUILD.bazel").write_text(
                build.replace("//rattlesuite", f"//{arm}/rattlesuite")
            )


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("module", type=Path, help="new output directory")
    stage(parser.parse_args().module.resolve())
