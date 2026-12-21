#!/bin/bash
# Install the missing tools: vim tmux git fzf ag tig, and ps (the tmux
# vim-aware pane navigation needs it; minimal Debian images lack it).
# zsh comes with macOS, which is the only system the zsh layer is for.
# Supports Homebrew (macOS) and apt (Debian/Ubuntu). Installs only what is missing.
# Skip with DOTENV_SKIP_PACKAGES=1.
set -euo pipefail

if [ "${DOTENV_SKIP_PACKAGES:-0}" = "1" ]; then
  echo "dotenv: DOTENV_SKIP_PACKAGES=1, not installing packages"
  exit 0
fi

REQUIRED="vim tmux git fzf ag tig ps"

# Package name for a command, per package manager ($1 = manager, $2 = command).
pkg_name() {
  case "$1:$2" in
    brew:ag) echo the_silver_searcher ;;
    apt:ag)  echo silversearcher-ag ;;
    apt:ps)  echo procps ;;
    *)       echo "$2" ;;
  esac
}

if [ "$(uname -s)" = Darwin ]; then
  for b in /opt/homebrew/bin/brew /usr/local/bin/brew; do
    if [ -x "$b" ]; then eval "$("$b" shellenv)"; break; fi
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
else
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
fi

# On macOS, suggest zsh (the zsh layer's shell) if it is not the login shell.
# Changing it needs the user's password, so only suggest it.
login_shell="$(basename "${SHELL:-}")"
if [ "$manager" = brew ] && [ "$login_shell" != zsh ]; then
  echo "dotenv: your login shell is ${login_shell:-unknown}. To use zsh: chsh -s /bin/zsh"
fi
