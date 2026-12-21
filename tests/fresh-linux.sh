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
  for t in vim tmux git fzf ag tig zsh op; do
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

  echo "== 1Password: CLI from 1Password's apt repo, key pinned, no app without a desktop"
  op --version
  grep -q "signed-by=$OP_KEYRING" /etc/apt/sources.list.d/1password.list ||
    { echo "1password.list has no signed-by"; exit 1; }
  fpr="$(key_fingerprint "$OP_KEYRING")"
  [ "$fpr" = "$OP_FINGERPRINT" ] || { echo "keyring fingerprint is '$fpr'"; exit 1; }
  if dpkg -s 1password >/dev/null 2>&1; then echo "the 1Password app was installed without a desktop session"; exit 1; fi
  echo "1Password CLI OK"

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

  echo "== desktop session: the 1Password app comes too (amd64 only)"
  DISPLAY=:0 chezmoi apply --source "$SRC" --no-tty
  if [ "$(dpkg --print-architecture)" = amd64 ]; then
    dpkg -s 1password >/dev/null 2>&1 || { echo "the 1Password app was not installed"; exit 1; }
    stub=/usr/share/applications/1password.desktop
    grep -q 'local diversion' <<<"$(dpkg-divert --list "$stub")" || { echo "$stub is not diverted"; exit 1; }
    [ -f "$stub.distrib" ] || { echo "$stub.distrib missing"; exit 1; }
    [ -f /usr/share/applications/com.onepassword.OnePassword.desktop ] || { echo "the real launcher entry is gone"; exit 1; }
    # like a 1Password update: the package's files are written again
    sudo apt-get install --reinstall -y -qq 1password >/dev/null 2>&1
    [ ! -e "$stub" ] || { echo "reinstalling 1password brought $stub back"; exit 1; }
  elif dpkg -s 1password >/dev/null 2>&1; then
    echo "the 1Password app was installed on $(dpkg --print-architecture)"; exit 1
  fi
  # pipefail: a failing smoke check fails this step, not just the grep
  "$SRC/tests/smoke.sh" --tools | grep -E '^(ok|FAIL|skip) .*1Password'
  out="$(DISPLAY=:0 chezmoi apply --source "$SRC" --no-tty 2>&1)"
  if grep -q 'dotenv: \(apt-get\|brew\|installing\|hiding\)' <<<"$out"; then
    echo "re-apply redid something:"; echo "$out"; exit 1
  fi
  echo "desktop OK"
}

OP_KEYRING=/usr/share/keyrings/1password-archive-keyring.gpg
OP_FINGERPRINT=3FEF9748469ADBE15DA7CA80AC2D62742012EA22
key_fingerprint() { # primary key fingerprint of a keyring file
  local g; g="$(mktemp -d)"
  GNUPGHOME="$g" gpg --batch --show-keys --with-colons "$1" 2>/dev/null |
    awk -F: '$1 == "fpr" { print $10; exit }'
  rm -rf "$g"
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
  # 1Password's repo as the 1Password app leaves it: a deb822 .sources file.
  # (An armored .asc key, so this needs no gpg.)
  curl -fsSL https://downloads.1password.com/linux/keys/1password.asc -o "$HOME/1password.asc"
  sudo install -m 644 "$HOME/1password.asc" /usr/share/keyrings/1password-archive-keyring.asc
  arch="$(dpkg --print-architecture)"
  printf '%s\n' "Types: deb" "URIs: https://downloads.1password.com/linux/debian/$arch" \
    "Suites: stable" "Components: main" "Architectures: $arch" \
    "Signed-By: /usr/share/keyrings/1password-archive-keyring.asc" |
    sudo tee /etc/apt/sources.list.d/1password.sources >/dev/null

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
  check "1Password CLI installed through the existing source" "op --version >/dev/null"
  check "no second 1Password source added" "[ ! -e /etc/apt/sources.list.d/1password.list ]"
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
