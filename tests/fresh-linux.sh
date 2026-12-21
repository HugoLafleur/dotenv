#!/usr/bin/env bash
# Fresh-machine test on Linux. Builds a bare image and bootstraps the repo in it.
#
#   tests/fresh-linux.sh [BASE ...]    run on the host (needs Docker)
#                                       default bases: ubuntu:24.04 debian:12
#
# Inside the container (called by the host run, not by hand):
#   fresh-linux.sh --bootstrap   fresh install, smoke test, re-apply is a no-op
#   fresh-linux.sh --upgrade     old init.sh symlink layout gets backed up
set -euo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
SRC=/src   # the repo, mounted read-only inside the container

# ---------------------------------------------------------------- in container
bootstrap() {
  export PATH="$HOME/.local/bin:$PATH"

  echo "== precondition: no tools yet"
  for t in vim tmux git fzf ag tig zsh; do
    if command -v "$t" >/dev/null 2>&1; then echo "precondition failed: $t already installed"; exit 1; fi
  done

  echo "== install chezmoi"
  sh -c "$(curl -fsLS get.chezmoi.io)" -- -b "$HOME/.local/bin"

  echo "== first apply (packages, externals, plugins)"
  chezmoi init --source "$SRC" --no-tty
  chezmoi apply --source "$SRC" --no-tty

  echo "== smoke"
  "$SRC/tests/smoke.sh" --tools --plugins

  echo "== Linux keeps bash: no zsh layer"
  for f in .zshrc .zpreztorc .p10k.zsh .zshenv .zprofile .zlogin .zlogout .zprezto; do
    if [ -e "$HOME/$f" ] || [ -L "$HOME/$f" ]; then echo "$HOME/$f was created on Linux"; exit 1; fi
  done
  if command -v zsh >/dev/null 2>&1; then echo "zsh was installed on Linux"; exit 1; fi
  echo "no zsh layer OK"

  echo "== interactive: key bindings, keystrokes, status bar, vim"
  # Installed only now, so the "fresh machine" precondition above stays honest.
  sudo apt-get install -y -qq python3 python3-pyte >/dev/null
  python3 "$SRC/tests/interactive.py"

  echo "== re-apply must change nothing"
  out="$(chezmoi apply --source "$SRC" --no-tty 2>&1)"
  if grep -q 'dotenv: \(apt-get\|brew\|installing\)' <<<"$out"; then
    echo "re-apply reinstalled something:"; echo "$out"; exit 1
  fi
  if [ -d "$HOME/.dotenv-backup" ]; then echo "re-apply created a backup"; exit 1; fi
  diff_out="$(chezmoi diff --source "$SRC" --no-tty --exclude=scripts 2>&1)"
  if [ -n "$diff_out" ]; then echo "managed files differ after apply:"; echo "$diff_out"; exit 1; fi
  chezmoi verify --source "$SRC" --exclude=scripts
  echo "re-apply OK"

  echo "== fonts: registered once fontconfig is there (a desktop always has it)"
  sudo apt-get install -y -qq fontconfig >/dev/null
  chezmoi apply --source "$SRC" --no-tty
  # pipefail: a failing smoke check fails this step, not just the grep
  "$SRC/tests/smoke.sh" --plugins | grep -E '^(ok|FAIL|skip) .*(Font|font)'
  echo "fonts OK"
}

upgrade() {
  export PATH="$HOME/.local/bin:$PATH"

  echo "== lay out the old init.sh state: symlinks into a fake checkout"
  mkdir -p "$HOME/old/dotfiles/vim"
  echo "OLD VIMRC" > "$HOME/old/dotfiles/vimrc"
  echo "OLD TMUX" > "$HOME/old/dotfiles/tmux.conf"
  echo keep > "$HOME/old/dotfiles/vim/keep.txt"
  ln -s "$HOME/old/dotfiles/vimrc" "$HOME/.vimrc"
  ln -s "$HOME/old/dotfiles/tmux.conf" "$HOME/.tmux.conf"
  ln -s "$HOME/old/dotfiles/vim" "$HOME/.vim"
  # zsh files are not managed on Linux: they must be left exactly as they are
  echo "OLD ZSHRC" > "$HOME/old/dotfiles/zshrc"
  ln -s "$HOME/old/dotfiles/zshrc" "$HOME/.zshrc"
  mkdir -p "$HOME/.zprezto/runcoms"
  echo "local edit" > "$HOME/.zprezto/runcoms/zpreztorc"

  echo "== install chezmoi and apply"
  sh -c "$(curl -fsLS get.chezmoi.io)" -- -b "$HOME/.local/bin"
  chezmoi init --source "$SRC" --no-tty
  chezmoi apply --source "$SRC" --no-tty

  echo "== checks"
  fail=0
  check() { if eval "$2"; then echo "ok   $1"; else echo "FAIL $1"; fail=1; fi; }
  check "old checkout vimrc untouched" "grep -qx 'OLD VIMRC' '$HOME/old/dotfiles/vimrc'"
  check "old checkout tmux.conf untouched" "grep -qx 'OLD TMUX' '$HOME/old/dotfiles/tmux.conf'"
  check "old checkout vim dir untouched" "[ -f '$HOME/old/dotfiles/vim/keep.txt' ]"
  # shellcheck disable=SC2088  # "~/..." is a label
  check "~/.vimrc is now a regular file" "[ -f '$HOME/.vimrc' ] && [ ! -L '$HOME/.vimrc' ]"
  # shellcheck disable=SC2088  # "~/..." is a label
  check "~/.vim is now a regular directory" "[ -d '$HOME/.vim' ] && [ ! -L '$HOME/.vim' ]"
  check "symlinks recorded in backup" "grep -q '.vimrc -> ' $HOME/.dotenv-backup/*/symlinks.txt"
  # shellcheck disable=SC2088  # "~/..." is a label
  check "~/.zshrc still links to the old checkout" "[ \"\$(readlink '$HOME/.zshrc')\" = '$HOME/old/dotfiles/zshrc' ]"
  # shellcheck disable=SC2088  # "~/..." is a label
  check "~/.zprezto left in place with its local edit" "grep -qx 'local edit' '$HOME/.zprezto/runcoms/zpreztorc'"
  check "zsh files not in the backup" "! grep -q 'zsh' $HOME/.dotenv-backup/*/symlinks.txt && ! ls -d $HOME/.dotenv-backup/*/.zprezto >/dev/null 2>&1"
  check "smoke passes on upgraded home" "'$SRC/tests/smoke.sh' --tools --plugins >/dev/null"
  [ "$fail" -eq 0 ] || exit 1
  echo "upgrade OK"
}

if [ "${1:-}" = "--bootstrap" ]; then bootstrap; exit; fi
if [ "${1:-}" = "--upgrade" ]; then upgrade; exit; fi

# ------------------------------------------------------------------- on host
if [ "$#" -eq 0 ]; then set -- ubuntu:24.04 debian:12; fi
for base in "$@"; do
  tag="dotenv-fresh:$(echo "$base" | tr ':/' '--')"
  echo "######## $base"
  docker build -q --build-arg BASE="$base" -t "$tag" -f "$REPO/tests/Dockerfile" "$REPO/tests" >/dev/null
  docker run --rm -v "$REPO:$SRC:ro" "$tag" bash "$SRC/tests/fresh-linux.sh" --bootstrap
  docker run --rm -v "$REPO:$SRC:ro" "$tag" bash "$SRC/tests/fresh-linux.sh" --upgrade
done
echo "all fresh-linux checks passed: $*"
