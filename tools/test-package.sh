#!/bin/sh
# Resolve the installed tarball from a clean consumer, outside the source tree.
set -eu
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
npm install --prefix "$tmp" --offline --no-audit --no-fund --ignore-scripts "$PWD/$1"
cp tools/consumer.mjs "$tmp/"
node "$tmp/consumer.mjs"
