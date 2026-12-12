#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
dir=$(mktemp -d)
swiftc -module-cache-path "${TMPDIR:-/tmp}/RelayModules" -parse-as-library Catalogue.swift Tests/Favourites.swift -o "$dir/favourites"
"$dir/favourites" --live
swiftc -module-cache-path "${TMPDIR:-/tmp}/RelayModules" -parse-as-library Catalogue.swift Tests/OnDemand.swift -o "$dir/demand"
"$dir/demand"
