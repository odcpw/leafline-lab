#!/usr/bin/env bash
# The compiler, prover and Bazel are upstream tools. No prebuilt reader is used.
set -euo pipefail
upstream=$(realpath "${RATTLE_ROOT:?Set RATTLE_ROOT to the root of the anthropics/rattle checkout}")
cd -- "$(dirname -- "$0")"
root=$PWD
version=3237c1496bb7566637d2bacf51c67d8c984d4e56
[[ $(git -C "$upstream" rev-parse HEAD) == "$version" ]] || {
    echo "Expected Rattle checkout $version" >&2
    exit 1
}
[[ -x "$upstream/rattle/build/rattle" ]] || {
    echo "Bootstrap the pinned Rattle compiler first. See rebookreader/README.md" >&2
    exit 1
}
case ${1:-all} in
    all) arms=(original scalar suite) ;;
    original|scalar|suite) arms=("$1") ;;
    *) echo "Usage: build.sh [all|original|scalar|suite]" >&2; exit 2 ;;
esac
mkdir -p build
work=$(mktemp -d "$root/build/bazel.XXXXXXXX")
ln -s "$upstream" "$work/upstream"
python3 -IBS stage.py "$work/module"
cd "$work/module"
bazel=(bazel --batch --nosystem_rc --nohome_rc --output_base="$root/build/bazel-cache")
[[ $(bazel --version) == "bazel $(cat .bazelversion)" ]] || {
    echo "Expected Bazel $(cat .bazelversion)" >&2
    exit 1
}
for arm in "${arms[@]}"; do
    pkg="$arm/rebookreader"
    binary=rebookreader
    if [[ $arm == original ]]; then
        pkg=stdlib/reader
        binary=reabookreader
    fi
    flags=(--define=checked=off --incompatible_strict_action_env --jobs="${JOBS:-4}")
    target="//$pkg:$binary"
    if [[ ${OFFLINE:-0} != 1 ]]; then
        "${bazel[@]}" build "${flags[@]}" --nobuild "$target"
    fi
    "${bazel[@]}" build "${flags[@]}" --repository_disable_download --nofetch "$target"
    exe="bazel-bin/$pkg/$binary"
    cmp "$exe" "$exe.verdict"
    test ! -e "$exe.verdict.axioms"
    sha256sum "$exe.theorem" "$exe.verdict"
    dest="$root/build/bin/$arm"
    mkdir -p "$dest/assets"
    install -m755 "$exe" "$dest/rebookreader"
    install -m644 "$root/../../assets/the-wind-in-the-willows.epub" "$dest/assets/"
done
