#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
usage() { echo "Usage: bash Tests/test.sh [--offline | --verify]" >&2; exit 2; }
[[ $# -le 1 ]] || usage
case "${1:-}" in
    ""|--offline) ;;
    --verify)
        python3 -B Tests/Stations.py
        bash Tests/test.sh --offline
        bash Tests/build.sh
        echo "Mac offline verification passed"
        exit 0
        ;;
    *) usage ;;
esac
dir=$(mktemp -d)
trap 'rm -rf -- "$dir"' EXIT
cp Stations.txt "$dir/"
swiftc -DRELAY_TESTS -module-cache-path "${TMPDIR:-/tmp}/RelayModules" -parse-as-library Radio.swift Recorder.swift Series.swift Catalogue.swift Tests/SeriesTests.swift -o "$dir/series"
"$dir/series"
if [[ "${1:-}" == --offline ]]; then
    swiftc -module-cache-path "${TMPDIR:-/tmp}/RelayModules" -parse-as-library Catalogue.swift Tests/Favourites.swift -o "$dir/favourites"
    "$dir/favourites"
    swiftc -DRELAY_TESTS -module-cache-path "${TMPDIR:-/tmp}/RelayModules" -parse-as-library *.swift Tests/MiniPlayer.swift -o "$dir/mini"
    "$dir/mini"
    exit 0
fi
swiftc -DRELAY_TESTS -module-cache-path "${TMPDIR:-/tmp}/RelayModules" -parse-as-library Radio.swift Recorder.swift Series.swift Catalogue.swift Tests/Smoke.swift -o "$dir/smoke"
"$dir/smoke"
