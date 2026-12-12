#!/usr/bin/env bash
set -eu

# Each probe runs in its own process. Keep expected diagnostics out of the CI log.
probe() {
  local expected=$1 status=0
  shift
  bash .github/check.sh bash -c "$1" >/dev/null 2>&1 || status=$?
  if [[ $status != "$expected" ]]; then
    echo "Expected status $expected, got $status for $1" >&2
    exit 1
  fi
}

probe 1 'echo "SCRIPT ERROR: probe" >&2'
probe 1 'echo "ERROR: probe"'
probe 7 'exit 7'
probe 0 'echo "WARNING: probe"'
probe 1 'echo "Error detected while processing command line:" >&2'
probe 1 'echo "E5108: Error executing lua" >&2'
