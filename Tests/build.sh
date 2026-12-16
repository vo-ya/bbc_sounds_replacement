#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
dir=$(mktemp -d)
trap 'rm -rf -- "$dir"' EXIT
mkdir "$dir/Mac build"
cp -R Assets *.swift Stations.txt build.sh "$dir/Mac build/"
cd "$dir/Mac build"
bash build.sh
cp Stations.txt previous.txt
echo 'bbc_test 00000000 T FFFFFF Build Test' >> Stations.txt
echo 'deliberate compiler error' > Broken.swift
if bash build.sh > failure.log 2>&1; then exit 1; fi
grep 'Broken.swift:' failure.log >/dev/null
codesign --verify --strict Relay.app
cmp previous.txt Relay.app/Contents/Resources/Stations.txt
mv Broken.swift Broken.txt
bash build.sh
codesign --verify --strict Relay.app
cmp Stations.txt Relay.app/Contents/Resources/Stations.txt
for invalid in '' 'bad' 'bbc_one pool 1 FFFFFF One' 'bbc_one 123 1 ZZ9999 One' $'bbc_one 123 1 FFFFFF One\nbbc_one 456 2 111111 Two'; do
    printf '%s\n' "$invalid" > Stations.txt
    if bash build.sh > failure.log 2>&1; then echo "Invalid station list accepted"; exit 1; fi
    grep 'Stations.txt:' failure.log >/dev/null
    codesign --verify --strict Relay.app
done
echo "Build, failed rebuild, replacement and station validation passed"
