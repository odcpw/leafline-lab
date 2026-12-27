#!/bin/sh
# A single locked dependency graph and release profile for all five builds.
set -eu
cd "$(dirname "$0")"
: "${CARGO_TARGET_DIR:=$PWD/target}" "${CARGO_BUILD_JOBS:=2}"
export CARGO_TARGET_DIR CARGO_BUILD_JOBS
build_reader() {
    case "$1" in
        original) features=original ;;
        frankensearch) features=frankensuite ;;
        frankensuite) features=franken-codec ;;
        rsuite) features=rsuite,fsqlite ;;
        rsuite-shelf) features=rsuite,shelf ;;
        *) echo "Unknown reader $1" >&2; exit 2 ;;
    esac
    cargo -Zgit=shallow-deps build --release --locked --no-default-features --features "$features"
    mkdir -p target
    cp "$CARGO_TARGET_DIR/release/febookreader" "target/$1"
}
if [ "$#" = 0 ]; then
    set -- original frankensearch frankensuite rsuite rsuite-shelf
fi
for name do build_reader "$name"; done
