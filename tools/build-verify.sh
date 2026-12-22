#!/bin/sh
# TinyGo 0.45 coalesces two private toBytes methods with incompatible return
# types on embedded gnark structs. Rename only the coefficient serializer in
# a disposable module. Neither the global cache nor verification logic changes.
set -eu
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
src=$(go list -m -f '{{.Dir}}' github.com/consensys/gnark)
cp -R "$src" "$tmp/gnark"
chmod -R u+w "$tmp/gnark"
dir="$tmp/gnark/constraint/bn254"
for file in coeff.go marshal.go; do
  grep -q 'toBytes()' "$dir/$file"
  sed 's/toBytes()/coeffBytes()/g' "$dir/$file" > "$tmp/patched"
  mv "$tmp/patched" "$dir/$file"
done
cp go.mod go.sum "$tmp/"
go mod edit -modfile="$tmp/go.mod" -replace="github.com/consensys/gnark=$tmp/gnark"
GOFLAGS="-modfile=$tmp/go.mod" "$@"
