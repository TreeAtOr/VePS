#!/bin/sh
# Collect notices from the same modules used by the build.
set -eu
printf 'Go and wasm_exec.js\n'
cat "$(go env GOROOT)/LICENSE"
printf '\nTinyGo 0.45.0\n'
cat tools/LICENSE.tinygo
printf '\nLLVM compiler-rt\n'
cat "$("${TINYGO:-tinygo}" env TINYGOROOT)/lib/compiler-rt-builtins/LICENSE.TXT"
printf '\nWASI libc (CloudABI)\n'
cat "$("${TINYGO:-tinygo}" env TINYGOROOT)/lib/wasi-libc/libc-bottom-half/cloudlibc/LICENSE"
modules=$(go list -deps -f '{{with .Module}}{{if not .Main}}{{.Path}}@{{.Version}} {{.Dir}}{{end}}{{end}}' ./cmd/...)
printf '%s\n' "$modules" | LC_ALL=C sort -u | while read -r name dir; do
  [ -n "$name" ] || continue
  printf '\n%s\n' "$name"
  if [ "$name" = 'github.com/consensys/gnark@v0.16.5' ]; then
    printf 'WASM build only: renamed the private BN254 coefficient serializer.\n'
  fi
  cat "$dir/LICENSE"
  if [ -f "$dir/NOTICE" ]; then cat "$dir/NOTICE"; fi
done
