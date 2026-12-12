#!/usr/bin/env bash
# Neovim can report uncaught errors while returning success.
set -eo pipefail
log=$(mktemp)
trap 'rm -f "$log"' EXIT
"$@" 2>&1 | tee "$log"

if grep -Eiq '(^|[[:space:]])(ERROR:|E[0-9]+:|Error detected while processing|Error executing lua)' "$log"; then
  exit 1
else
  # Only grep's "no matches" status is a clean run.
  [[ $? == 1 ]]
fi
