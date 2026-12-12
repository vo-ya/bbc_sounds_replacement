#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
dir=$(mktemp -d)
cp Stations.txt "$dir/"
swiftc -module-cache-path "${TMPDIR:-/tmp}/RelayModules" -parse-as-library Radio.swift Recorder.swift Series.swift Catalogue.swift Tests/SeriesTests.swift -o "$dir/series"
"$dir/series"
swiftc -module-cache-path "${TMPDIR:-/tmp}/RelayModules" -parse-as-library Radio.swift Recorder.swift Series.swift Catalogue.swift Tests/Smoke.swift -o "$dir/smoke"
"$dir/smoke"
