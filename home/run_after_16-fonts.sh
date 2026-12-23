#!/bin/sh
# Hack Nerd Font, for the glyphs in the tmux status bar and the Powerlevel10k
# prompt. It is needed where the terminal runs, not on servers you SSH into.
#   macOS: installs the Homebrew cask font-hack-nerd-font.
#   Linux: chezmoi downloads the font into ~/.local/share/fonts/HackNerdFont
#          (.chezmoiexternal.toml); this registers it with fontconfig.
# Selecting the font in the terminal's settings stays manual.
# Skip with DOTENV_SKIP_FONTS=1. A failure here only warns: fonts are optional.
set -eu

if [ "${DOTENV_SKIP_FONTS:-0}" = "1" ]; then
  echo "dotenv: DOTENV_SKIP_FONTS=1, not installing fonts"
  exit 0
fi

if [ "$(uname -s)" = Darwin ]; then
  for b in /opt/homebrew/bin/brew /usr/local/bin/brew; do
    if [ -x "$b" ]; then eval "$("$b" shellenv)"; break; fi
  done
  command -v brew >/dev/null 2>&1 || exit 0
  # Installed by the cask, or by hand (the cask refuses to overwrite those).
  if brew list --cask font-hack-nerd-font >/dev/null 2>&1; then
    exit 0
  fi
  # One glob at a time: ls exits non-zero when any of its arguments is missing,
  # even if another one matched.
  for f in "$HOME/Library/Fonts"/HackNerdFont* /Library/Fonts/HackNerdFont*; do
    [ -e "$f" ] && exit 0
  done
  echo "dotenv: brew install --cask font-hack-nerd-font"
  brew install --cask font-hack-nerd-font ||
    echo "dotenv: could not install Hack Nerd Font; install it yourself" >&2
  exit 0
fi

dir="$HOME/.local/share/fonts/HackNerdFont"
[ -d "$dir" ] || exit 0
if ! command -v fc-cache >/dev/null 2>&1; then
  echo "dotenv: fontconfig is not installed, so Hack Nerd Font is not registered"
  exit 0
fi
if fc-list : family | grep -q 'Hack Nerd Font'; then
  exit 0
fi
echo "dotenv: registering Hack Nerd Font with fontconfig"
fc-cache -f "$dir" ||
  echo "dotenv: fc-cache failed; run: fc-cache -f $dir" >&2
