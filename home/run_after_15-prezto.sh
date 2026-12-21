#!/bin/sh
# Install prezto, with its submodules (they provide the powerlevel10k prompt),
# when ~/.zprezto is missing. Update it from zsh with: zprezto-update
#
# Not a chezmoi external: on an upgrade the backup script moves an old
# ~/.zprezto aside during the same apply, and chezmoi would then try to pull
# into the directory that was just moved.
# macOS only, like the rest of the zsh layer.
# Skip with DOTENV_SKIP_PLUGINS=1 (it needs the network).
set -eu

[ "$(uname -s)" = Darwin ] || exit 0

dir="$HOME/.zprezto"
[ -f "$dir/init.zsh" ] && exit 0
if [ "${DOTENV_SKIP_PLUGINS:-0}" = "1" ]; then
  echo "dotenv: DOTENV_SKIP_PLUGINS=1, not installing prezto"
  exit 0
fi
if [ -e "$dir" ]; then
  echo "dotenv: $dir exists but is not a prezto checkout; move it away and run: chezmoi apply" >&2
  exit 0
fi
echo "dotenv: installing prezto"
git clone --quiet --recursive https://github.com/sorin-ionescu/prezto.git "$dir"
