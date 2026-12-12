#!/usr/bin/env bash
set -eu

archive=nvim-linux-x86_64
case "$1" in
  v0.10.0)
    archive=nvim-linux64
    digest=be1f0988d0de71c375982b87b86cd28d2bab35ece8285abe3b0aac57604dfc5a ;;
  v0.11.5) digest=b2f91117be5b5ea39edd7297156dc2a4a8df4add6c95a90809a8df19e7ab6f52 ;;
  v0.12.0) digest=160b69125defb16e60b283b69be112fd4850d67ac8f9a752328c20ad43ec34af ;;
  *) echo "Unsupported Neovim version $1" >&2; exit 1 ;;
esac

cd "$RUNNER_TEMP"
curl -fsSLo nvim.tar.gz "https://github.com/neovim/neovim/releases/download/$1/$archive.tar.gz"
echo "$digest  nvim.tar.gz" | sha256sum -c -
tar -xzf nvim.tar.gz
echo "OPENUI_NVIM=$RUNNER_TEMP/$archive/bin/nvim" >> "$GITHUB_ENV"
