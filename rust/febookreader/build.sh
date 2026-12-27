#!/bin/sh
# A single locked dependency graph and release profile for all three builds.
set -eu
cd "$(dirname "$0")"
: "${CARGO_TARGET_DIR:=$PWD/target}" "${CARGO_BUILD_JOBS:=2}"
export CARGO_TARGET_DIR CARGO_BUILD_JOBS
build_reader() {
    case "$1" in
        original|rsuite|frankensuite) features=$1 ;;
        *) echo "Unknown reader $1" >&2; exit 2 ;;
    esac
    cargo -Zgit=shallow-deps build --release --locked --no-default-features --features "$features"
    mkdir -p target
    cp "$CARGO_TARGET_DIR/release/febookreader" "target/$1"
}
if [ "$#" = 0 ]; then
    set -- original rsuite frankensuite
fi
for name do build_reader "$name"; done
