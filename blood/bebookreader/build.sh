#!/usr/bin/env bash
# Blood 0.0.20. Build both readers from the same checked-in package and lock.
set -euo pipefail
cd -- "$(dirname -- "$0")"
root=$PWD
sdk="$root/.tools/sdk"
blood="$sdk/blood"
stage=${1:-all}
variant=${2:-all}
case "$variant" in
    original|suite) arms=("$variant") ;;
    all) arms=(original suite) ;;
    *) echo 'Choose original, suite or all' >&2; exit 2 ;;
esac
case "$stage" in
    prepare|compile|test|all) ;;
    *) echo 'Usage: ./build.sh [prepare|compile|test|all] [original|suite|all]' >&2; exit 2 ;;
esac

bootstrap() {
    if [[ ! -d "$sdk" ]]; then
        [[ $(uname -sm) == "Linux x86_64" ]]
        mkdir -p .tools
        local scratch
        scratch=$(mktemp -d .tools/download.XXXXXXXX)
        curl -fLSs --retry 2 --proto '=https' --proto-redir '=https' \
            https://github.com/anomalyco/blood/releases/download/v0.0.20/blood-0.0.20-linux-x86_64.tar.gz \
            -o "$scratch/blood.tar.gz"
        (cd "$scratch" && printf '%s  blood.tar.gz\n' \
            84c56ebaf9043debfb346ecb1e1463bfe58f95ad533884f2b26b890d7d7d91c7 | sha256sum -c -)
        mkdir "$scratch/sdk"
        tar --no-same-owner -xzf "$scratch/blood.tar.gz" -C "$scratch/sdk"
        mv -T "$scratch/sdk" "$sdk"
    fi
    (cd "$sdk" && sha256sum --quiet -c - <<'SUMS'
f54cf4814a6193ece63b8525ee6fb782a3195273b76768053d1bf0027186eed7  blood
2dd1deac26d21871a24b5f96fe3b0b76642b01281f176056d4c798cd92174303  blood-dev
SUMS
    )
    [[ -d "$sdk/std-store" && $("$blood" --version) == "blood 0.0.20 "* ]]
}

prepare() {
    mkdir -p "$dir" assets
    cp ../../assets/the-wind-in-the-willows.epub assets/
    local tmp
    tmp=$(mktemp -d build/.source.XXXXXXXX)
    cp src/*.blood src/package.lock "$tmp/"
    if [[ "$arm" == suite ]]; then
        patch --directory="$tmp" --forward --fuzz=0 --batch --no-backup-if-mismatch -p1 < ../bsuite/reader.patch
        patch --directory="$tmp" --forward --fuzz=0 --batch --no-backup-if-mismatch -p1 < ../bsuite/epub.patch
        for file in ../bsuite/*.blood; do
            test ! -e "$tmp/${file##*/}"
            cp "$file" "$tmp/"
        done
    fi
    # Replace only generated sources. Preserve fetched packages and caches.
    find "$dir" -maxdepth 1 -type f -name '*.blood' -delete
    mv "$tmp"/*.blood "$tmp/package.lock" "$dir/"
    rmdir "$tmp"
    (
        export HOME="$root/.tools/registry"
        export XDG_CACHE_HOME="$HOME/.cache" XDG_STATE_HOME="$HOME/.local/state"
        export XDG_CONFIG_HOME="$HOME/.config" XDG_DATA_HOME="$HOME/.local/share"
        mkdir -p "$HOME"
        cd "$dir"
        if [[ -d "$XDG_CACHE_HOME/blood/pkgs/git" || ${OFFLINE:-0} == 1 ]]; then
            "$blood" pkg fetch --offline
        else
            "$blood" pkg fetch
        fi
    )
    cmp src/package.lock "$dir/package.lock"
}

compile() {
    mkdir -p bin
    local out
    out=$(mktemp -d "$root/build/.output.XXXXXXXX")
    (cd "$dir" && "$blood" --db "$HOME/store" check && "$blood" --db "$HOME/store" --frozen build --release -o "$out/bebookreader")
    mv -T "$out/bebookreader" "$root/bin/$arm"
    rmdir "$out"
}

if [[ "$stage" == all || "$stage" == prepare ]]; then
    bootstrap
fi
for arm in "${arms[@]}"; do
    dir="$root/build/$arm"
    if [[ "$stage" == all || "$stage" == prepare ]]; then
        prepare
    fi
    if [[ "$stage" == prepare ]]; then continue; fi
    cmp src/package.lock "$dir/package.lock"
    # A fresh BLOOD_BUILD_HOME gives an independent compiler object cache.
    (
        export HOME="${BLOOD_BUILD_HOME:-$root/build/cache/$arm}"
        mkdir -p "$HOME"
        export HOME=$(realpath "$HOME")
        export XDG_CACHE_HOME="$HOME/.cache" XDG_STATE_HOME="$HOME/.local/state"
        export XDG_CONFIG_HOME="$HOME/.config" XDG_DATA_HOME="$HOME/.local/share"
        mkdir -p "$XDG_CACHE_HOME/blood"
        if [[ -L "$XDG_CACHE_HOME/blood/pkgs" && ! -e "$XDG_CACHE_HOME/blood/pkgs" ]]; then
            # A moved checkout can leave a dangling compiler-cache link.
            ln -sfnT "$root/.tools/registry/.cache/blood/pkgs" "$XDG_CACHE_HOME/blood/pkgs"
        elif [[ ! -e "$XDG_CACHE_HOME/blood/pkgs" ]]; then
            ln -s "$root/.tools/registry/.cache/blood/pkgs" "$XDG_CACHE_HOME/blood/pkgs"
        fi
        unset BLOOD_DAEMON
        if [[ "$stage" == test ]]; then
            cd "$dir"
            "$blood" --db "$HOME/store" check
            "$blood" --db "$HOME/store" --frozen test --dev
        else
            compile
        fi
    )
done
