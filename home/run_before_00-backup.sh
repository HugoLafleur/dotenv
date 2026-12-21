#!/bin/sh
# Before the first apply on a machine, move aside files the old init.sh put
# in $HOME. Old symlinks point into the previous checkout, so chezmoi would
# write through them: remove the link and record its target instead.
# Once the marker exists (written by run_onchange_after_20-plugins), do nothing.
set -eu

marker="$HOME/.config/dotenv/managed"
[ -e "$marker" ] && exit 0

ts=$(date +%Y%m%d-%H%M%S)
dest="$HOME/.dotenv-backup/$ts"

names=".vimrc .tmux.conf .vim"
# The zsh layer is macOS-only: on Linux, zsh files are not managed, so keep them.
if [ "$(uname -s)" = Darwin ]; then
  names="$names .zshrc .zpreztorc .zshenv .zprofile .zlogin .zlogout .p10k.zsh .zprezto"
fi

for name in $names; do
  p="$HOME/$name"
  if [ -L "$p" ]; then
    mkdir -p "$dest"
    printf '%s -> %s\n' "$p" "$(readlink "$p")" >> "$dest/symlinks.txt"
    rm "$p"
    echo "dotenv: removed old symlink $p (recorded in $dest/symlinks.txt)"
  elif [ -e "$p" ]; then
    mkdir -p "$dest"
    mv "$p" "$dest/"
    echo "dotenv: moved existing $p to $dest/"
  fi
done
