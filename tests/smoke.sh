#!/usr/bin/env bash
# Smoke test for an applied home. Run after `chezmoi apply`, against $HOME.
#   tests/smoke.sh               config files, git-open, configs load
#   tests/smoke.sh --tools       also require vim tmux git fzf ag tig on PATH,
#                                and 1Password (unless DOTENV_SKIP_1PASSWORD=1)
#   tests/smoke.sh --plugins     also require vim-plug and TPM plugins installed
set -uo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
want_tools=0
want_plugins=0
for arg in "$@"; do
  case "$arg" in
    --tools) want_tools=1 ;;
    --plugins) want_plugins=1 ;;
    *) echo "usage: $0 [--tools] [--plugins]" >&2; exit 2 ;;
  esac
done

failures=0
pass() { echo "ok    $*"; }
fail() { echo "FAIL  $*"; failures=$((failures + 1)); }
check() { # check "description" command...
  local desc=$1; shift
  if "$@" >/dev/null 2>&1; then pass "$desc"; else fail "$desc"; fi
}
# shellcheck disable=SC2329  # passed to check() by name
is_file() { [ -f "$1" ] && [ ! -L "$1" ]; }

echo "== files"
# shellcheck disable=SC2088  # "~/..." here is a label or literal text
check "~/.vimrc is a regular file (not a symlink into the repo)" is_file "$HOME/.vimrc"
# shellcheck disable=SC2088  # "~/..." here is a label or literal text
check "~/.tmux.conf is a regular file" is_file "$HOME/.tmux.conf"
# shellcheck disable=SC2088  # "~/..." here is a label or literal text
check "~/.vim/plugins.vim is a regular file" is_file "$HOME/.vim/plugins.vim"
# shellcheck disable=SC2088  # "~/..." here is a label or literal text
check "~/.local/bin/git-open is executable" test -x "$HOME/.local/bin/git-open"
# shellcheck disable=SC2088  # "~/..." here is a label or literal text
check "~/.local/bin/tat is executable" test -x "$HOME/.local/bin/tat"
check "managed marker written" test -f "$HOME/.config/dotenv/managed"
if [ "$(uname -s)" = Darwin ]; then
  for f in .zshrc .zpreztorc .p10k.zsh; do
    check "$f is a regular file" is_file "$HOME/$f"
  done
fi

echo "== no credentials read from files"
# shellcheck disable=SC2088  # "~/..." here is a label or literal text
hits="$(grep -rnE '~/\.(aws|github|onepassword|azure|acs)|op (item|read|signin)|--reveal' "$REPO/home" || true)"
if [ -z "$hits" ]; then pass "no file-based credential reads in home/"; else fail "credential reads found:"; echo "$hits"; fi

echo "== tools"
if [ "$want_tools" = 1 ]; then
  for t in vim tmux git fzf ag tig ps; do check "$t on PATH" command -v "$t"; done
else
  echo "skip  (pass --tools to check)"
fi

echo "== 1password"
if [ "$want_tools" != 1 ]; then
  echo "skip  (pass --tools to check)"
elif [ "${DOTENV_SKIP_1PASSWORD:-0}" = 1 ]; then
  echo "skip  (DOTENV_SKIP_1PASSWORD=1)"
else
  check "1Password CLI (op) on PATH" command -v op
  check "1Password CLI runs (op --version)" op --version
  if [ "$(uname -s)" = Darwin ]; then
    # shellcheck disable=SC2016  # the inner sh expands $HOME
    check "1Password app installed" sh -c \
      '[ -d /Applications/1Password.app ] || [ -d "$HOME/Applications/1Password.app" ]'
  elif command -v apt-cache >/dev/null 2>&1; then
    # The app's package rewrites the source added by the install: the result
    # must still be one source, which apt reads without warnings.
    n="$(cat /etc/apt/sources.list /etc/apt/sources.list.d/*.list /etc/apt/sources.list.d/*.sources 2>/dev/null |
      grep -c '^[^#]*downloads\.1password\.com/linux/debian')"
    if [ "$n" -le 1 ]; then pass "1Password: at most one active apt source ($n)"; else fail "1Password: $n active apt sources"; fi
    apt_warn="$(apt-cache policy 2>&1 >/dev/null | grep -i 1password)"
    if [ -z "$apt_warn" ]; then pass "1Password: apt reads its source without warnings"; else fail "1Password: apt warns:"; echo "$apt_warn"; fi
    if [ -f /usr/share/applications/com.onepassword.OnePassword.desktop ]; then
      check "1Password: one launcher entry (the old 1password.desktop stub is diverted)" \
        test ! -e /usr/share/applications/1password.desktop
    fi
  fi
fi

echo "== vim loads"
if command -v vim >/dev/null 2>&1; then
  vim_out="$(vim -es -u "$HOME/.vimrc" -i NONE -c 'qa' 2>&1 </dev/null)"
  if [ -z "$vim_out" ]; then pass "vim starts with ~/.vimrc, no output"; else fail "vim printed:"; echo "$vim_out"; fi
else
  echo "skip  (vim not installed)"
fi

echo "== zsh config parses"
if [ "$(uname -s)" = Darwin ]; then
  check "zsh -n ~/.zshrc" zsh -n "$HOME/.zshrc"
else
  echo "skip  (the zsh layer is macOS-only)"
fi

echo "== tmux loads"
if command -v tmux >/dev/null 2>&1; then
  sock="$(mktemp -d)"
  tm() { env -u TMUX -u TMUX_PLUGIN_MANAGER_PATH TMUX_TMPDIR="$sock" tmux "$@"; }
  if tm -f "$HOME/.tmux.conf" new-session -d -s smoke 2>"$sock/err"; then
    prefix="$(tm show -gv prefix)"
    copy="$(tm show -sv copy-command)"
    if [ "$prefix" = "C-s" ]; then pass "tmux prefix is C-s"; else fail "tmux prefix is '$prefix'"; fi
    case "$copy" in *pbcopy*wl-copy*xclip*) pass "clipboard fallback chain set" ;; *) fail "copy-command not set" ;; esac
    if [ -s "$sock/err" ]; then fail "tmux config printed errors:"; cat "$sock/err"; fi
  else
    fail "tmux could not start with ~/.tmux.conf"; cat "$sock/err"
  fi
  tm kill-server 2>/dev/null || true
  rm -rf "$sock"
else
  echo "skip  (tmux not installed)"
fi

echo "== git-open URL parsing"
repo="$(mktemp -d)"
git -C "$repo" init -q
open_url() { git -C "$repo" remote remove origin 2>/dev/null; git -C "$repo" remote add origin "$1"; (cd "$repo" && "$HOME/.local/bin/git-open" --print); }
expect_url() { # expect_url <remote> <expected>
  local got; got="$(open_url "$1")"
  if [ "$got" = "$2" ]; then pass "$1 -> $2"; else fail "$1 -> '$got' (want $2)"; fi
}
expect_url "git@github.com:HugoLafleur/dotenv.git" "https://github.com/HugoLafleur/dotenv"
expect_url "ssh://git@git.example.com:2222/team/repo.git" "https://git.example.com/team/repo"
expect_url "https://user@github.com/HugoLafleur/dotenv.git" "https://github.com/HugoLafleur/dotenv"
expect_url "https://github.com/HugoLafleur/dotenv" "https://github.com/HugoLafleur/dotenv"
rm -rf "$repo"

if [ "$want_plugins" = 1 ]; then
  echo "== plugins"
  check "vim-plug installed" is_file "$HOME/.vim/autoload/plug.vim"
  for p in vim-tmux-navigator vim-tmux-runner nerdtree fzf; do
    check "vim plugin $p" test -d "$HOME/.vim/plugged/$p"
  done
  check "TPM installed" test -d "$HOME/.tmux/plugins/tpm"
  for p in tmux-resurrect tmux-continuum tmux-themepack; do
    check "tmux plugin $p" test -d "$HOME/.tmux/plugins/$p"
  done

  echo "== fonts"
  if [ "${DOTENV_SKIP_FONTS:-0}" = 1 ]; then
    echo "skip  (DOTENV_SKIP_FONTS=1)"
  elif [ "$(uname -s)" = Darwin ]; then
    # shellcheck disable=SC2016  # the inner sh expands $HOME
    check "Hack Nerd Font installed" sh -c \
      'brew list --cask font-hack-nerd-font >/dev/null 2>&1 || ls "$HOME"/Library/Fonts/HackNerdFont* >/dev/null 2>&1'
  else
    check "Hack Nerd Font downloaded to ~/.local/share/fonts" \
      test -f "$HOME/.local/share/fonts/HackNerdFont/HackNerdFontMono-Regular.ttf"
    if command -v fc-list >/dev/null 2>&1; then
      check "fontconfig finds Hack Nerd Font" sh -c "fc-list : family | grep -q 'Hack Nerd Font'"
    else
      echo "skip  fontconfig check (fontconfig not installed)"
    fi
  fi
fi

echo
if [ "$failures" -eq 0 ]; then echo "smoke: all checks passed"; else echo "smoke: $failures check(s) failed"; fi
exit "$failures"
