#!/usr/bin/env bash
# Writes the E2E run's SCOPE MANIFEST: one file name per line, without the
# `integration_test/` prefix.
#
# The manifest is what tells the test report which files the run was actually
# supposed to cover. Without it the report assumes the whole directory was in
# scope, so a subset run (the master-push release gate runs four files) renders
# every unselected file as INTERRUPTED — a false red — and, because `pending`
# results were counted by nothing, the report still exited 0 and the release
# published. A file that IS in scope and produced no result is an error.
#
# Usage:
#   tool/write_e2e_scope_manifest.sh <out-file> <file> [file...]
#
# The file list arrives as SEPARATE arguments, never as one space-joined
# string: `printf '%s\n' "$one_string"` applies the format ONCE and writes a
# single line, which produces a manifest that matches no suite at all — and
# that failure is silent, because every file then looks interrupted.
#
# `sort` keeps the manifest stable, so two runs of the same scope produce the
# same file and a diff between them is meaningful.
set -euo pipefail

if [ "$#" -lt 1 ]; then
  echo "usage: $0 <out-file> [file...]" >&2
  exit 2
fi

out="$1"
shift

mkdir -p "$(dirname "$out")"
: > "$out"
for f in "$@"; do
  # Strip the directory prefix so the manifest holds the same names the report
  # matches on (the file name, as it appears in integration_test/).
  printf '%s\n' "${f#integration_test/}" >> "$out"
done
sort -o "$out" "$out"
