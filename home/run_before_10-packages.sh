#!/bin/bash
# Install the missing tools: vim tmux git fzf ag tig.
# Supports Homebrew (macOS) and apt (Debian/Ubuntu). Installs only what is missing.
# Skip with DOTENV_SKIP_PACKAGES=1.
set -euo pipefail

if [ "${DOTENV_SKIP_PACKAGES:-0}" = "1" ]; then
  echo "dotenv: DOTENV_SKIP_PACKAGES=1, not installing packages"
  exit 0
fi

REQUIRED="vim tmux git fzf ag tig"

# Package name for a command, per package manager ($1 = manager, $2 = command).
pkg_name() {
  if [ "$2" = ag ]; then
    case "$1" in
      brew) echo the_silver_searcher ;;
      apt)  echo silversearcher-ag ;;
    esac
  else
    echo "$2"
  fi
}

if [ "$(uname -s)" = Darwin ]; then
  for b in /opt/homebrew/bin/brew /usr/local/bin/brew; do
    if [ -x "$b" ]; then eval "$("$b" shellenv)"; fi
  done
  if ! command -v brew >/dev/null 2>&1; then
    echo "dotenv: Homebrew not found. Install it from https://brew.sh, then run: chezmoi apply" >&2
    exit 1
  fi
  manager=brew
elif command -v apt-get >/dev/null 2>&1; then
  manager=apt
else
  manager=none
fi

missing=""
for c in $REQUIRED; do
  command -v "$c" >/dev/null 2>&1 || missing="$missing $c"
done
if [ -z "$missing" ]; then
  echo "dotenv: all required tools are installed"
  exit 0
fi

names=""
for c in $missing; do
  names="$names $(pkg_name "$manager" "$c")"
done

case "$manager" in
  brew)
    echo "dotenv: brew install$names"
    # $names is a list of package words; word-splitting is intended.
    # shellcheck disable=SC2086
    brew install $names
    ;;
  apt)
    SUDO=""
    [ "$(id -u)" -eq 0 ] || SUDO="sudo"
    export DEBIAN_FRONTEND=noninteractive
    echo "dotenv: apt-get install$names"
    $SUDO apt-get update
    # shellcheck disable=SC2086  # see above: package list, split on purpose
    $SUDO apt-get install -y $names
    ;;
  *)
    echo "dotenv: no supported package manager. Install these yourself:$names" >&2
    ;;
esac
