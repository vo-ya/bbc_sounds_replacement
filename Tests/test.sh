#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
case "${1:-}" in
    ""|--offline) ;;
    *) echo "Usage: bash Tests/test.sh [--offline]" >&2; exit 2 ;;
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
