#!/bin/sh
# 1Password: the CLI (op), and the desktop app, which unlocks the CLI with
# Touch ID or the system password.
#   macOS: the Homebrew casks 1password-cli and 1password.
#   Linux: 1Password's apt repository, added the way their docs describe, after
#          checking its signing key against a pinned fingerprint. Installs
#          1password-cli (amd64, arm64), plus the 1password app on amd64 when a
#          graphical session is running (so not on a server you SSH into).
#          Where the app is installed, hides its duplicate launcher entry.
# Anything already installed is left alone. Signing in stays manual: see README.
# Skip with DOTENV_SKIP_1PASSWORD=1. A failure here only warns: the vim and
# tmux setup is already in place when this runs.
set -eu

if [ "${DOTENV_SKIP_1PASSWORD:-0}" = "1" ]; then
  echo "dotenv: DOTENV_SKIP_1PASSWORD=1, not installing 1Password"
  exit 0
fi

warn() { echo "dotenv: $*" >&2; }
next_steps() {
  echo "dotenv: 1Password installed. Open the app and sign in, then turn on"
  echo "dotenv:   Settings > Developer > Integrate with 1Password CLI"
}

if [ "$(uname -s)" = Darwin ]; then
  for b in /opt/homebrew/bin/brew /usr/local/bin/brew; do
    if [ -x "$b" ]; then eval "$("$b" shellenv)"; break; fi
  done
  command -v brew >/dev/null 2>&1 || exit 0
  installed=0
  if ! command -v op >/dev/null 2>&1 && ! brew list --cask 1password-cli >/dev/null 2>&1; then
    echo "dotenv: brew install --cask 1password-cli"
    if brew install --cask 1password-cli; then installed=1
    else warn "could not install the 1Password CLI; install it yourself"; fi
  fi
  # Also skip an app installed from 1password.com: the cask won't overwrite it.
  if [ ! -d /Applications/1Password.app ] && [ ! -d "$HOME/Applications/1Password.app" ] &&
     ! brew list --cask 1password >/dev/null 2>&1; then
    echo "dotenv: brew install --cask 1password"
    if brew install --cask 1password; then installed=1
    else warn "could not install the 1Password app; install it yourself"; fi
  fi
  [ "$installed" = 0 ] || next_steps
  exit 0
fi

# ---------------------------------------------------------------------- Linux
FINGERPRINT=3FEF9748469ADBE15DA7CA80AC2D62742012EA22   # "Code signing for 1Password"
KEY_URL=https://downloads.1password.com/linux/keys/1password.asc
POLICY_URL=https://downloads.1password.com/linux/debian/debsig/1password.pol
KEYRING=/usr/share/keyrings/1password-archive-keyring.gpg
DEBSIG_ID=AC2D62742012EA22
DOWNLOADS=https://1password.com/downloads/linux

if ! command -v apt-get >/dev/null 2>&1 || ! command -v dpkg >/dev/null 2>&1; then
  command -v op >/dev/null 2>&1 || echo "dotenv: no apt here; install 1Password yourself: $DOWNLOADS"
  exit 0
fi

arch="$(dpkg --print-architecture)"
case "$arch" in
  amd64|arm64) ;;
  *)
    command -v op >/dev/null 2>&1 || echo "dotenv: 1Password has no apt packages for $arch; see $DOWNLOADS"
    exit 0
    ;;
esac

want=""
command -v op >/dev/null 2>&1 || want=" 1password-cli"
# The app: amd64 only (1Password's apt repo has no arm64 app), and only with a
# graphical session, so a server you SSH into gets just the CLI.
if [ "$arch" = amd64 ] && [ -n "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ] &&
   ! command -v 1password >/dev/null 2>&1 && [ ! -x /opt/1Password/1password ]; then
  want="$want 1password"
fi

SUDO=""
[ "$(id -u)" -eq 0 ] || SUDO="sudo"
export DEBIAN_FRONTEND=noninteractive
fail() { warn "$*"; warn "install 1Password yourself: $DOWNLOADS"; exit 0; }

# The app's package also ships its old launcher entry, 1password.desktop, as a
# stub marked Hidden=true next to the real com.onepassword.OnePassword.desktop.
# Some launchers (COSMIC's, pop-launcher) ignore Hidden and list 1Password
# twice. Divert the stub away: dpkg then writes it to 1password.desktop.distrib
# on upgrades, which launchers don't read. Nothing refers to the stub; the
# onepassword:// links use the real entry. Undo with:
#   sudo dpkg-divert --local --rename --remove /usr/share/applications/1password.desktop
hide_launcher_stub() {
  stub=/usr/share/applications/1password.desktop
  if [ ! -f "$stub" ] || [ ! -f /usr/share/applications/com.onepassword.OnePassword.desktop ] ||
     ! grep -qx 'Hidden=true' "$stub"; then
    return 0
  fi
  echo "dotenv: hiding 1Password's duplicate launcher entry ($stub)"
  $SUDO dpkg-divert --local --rename --add "$stub" >/dev/null ||
    warn "could not divert $stub; 1Password may show twice in the launcher"
}

if [ -z "$want" ]; then
  hide_launcher_stub
  exit 0
fi

# The repository may already be set up, as a .list (1Password's docs) or as a
# deb822 .sources file (what the 1Password app's package switches it to).
# Adding a second one would make apt warn about duplicate sources.
has_source() {
  grep -qs '^[^#]*downloads\.1password\.com/linux/debian' \
    /etc/apt/sources.list /etc/apt/sources.list.d/*.list /etc/apt/sources.list.d/*.sources
}

if ! has_source; then
  echo "dotenv: installing 1Password's apt repository and signing key"
  need=""
  command -v gpg >/dev/null 2>&1 || need="$need gnupg"
  command -v curl >/dev/null 2>&1 || need="$need curl ca-certificates"
  if [ -n "$need" ]; then
    echo "dotenv: apt-get install$need (to fetch and check the key)"
    $SUDO apt-get update -qq || fail "apt-get update failed"
    # shellcheck disable=SC2086  # package list, split on purpose
    $SUDO apt-get install -y -qq $need >/dev/null || fail "could not install$need"
  fi

  tmp="$(mktemp -d)"
  trap 'rm -rf "$tmp"' EXIT
  mkdir -m 700 "$tmp/gnupg"   # a throwaway gpg home: leave ~/.gnupg alone
  curl -fsSL "$KEY_URL" -o "$tmp/1password.asc" || fail "could not download $KEY_URL"
  curl -fsSL "$POLICY_URL" -o "$tmp/1password.pol" || fail "could not download $POLICY_URL"

  # Exactly one primary key, and it must be the pinned one.
  got="$(GNUPGHOME="$tmp/gnupg" gpg --batch --show-keys --with-colons "$tmp/1password.asc" 2>/dev/null |
    awk -F: '$1 == "pub" { want = 1; next } want && $1 == "fpr" { print $10; want = 0 }')"
  if [ "$got" != "$FINGERPRINT" ]; then
    fail "1Password's signing key has fingerprint '$got', expected $FINGERPRINT; not adding the repository"
  fi
  GNUPGHOME="$tmp/gnupg" gpg --batch --dearmor --output "$tmp/1password.gpg" "$tmp/1password.asc" ||
    fail "could not convert 1Password's signing key"

  if ! { $SUDO install -D -m 644 "$tmp/1password.gpg" "$KEYRING" &&
         $SUDO install -D -m 644 "$tmp/1password.pol" "/etc/debsig/policies/$DEBSIG_ID/1password.pol" &&
         $SUDO install -D -m 644 "$tmp/1password.gpg" "/usr/share/debsig/keyrings/$DEBSIG_ID/debsig.gpg" &&
         echo "deb [arch=$arch signed-by=$KEYRING] https://downloads.1password.com/linux/debian/$arch stable main" |
           $SUDO tee /etc/apt/sources.list.d/1password.list >/dev/null; }; then
    fail "could not add 1Password's apt repository"
  fi
fi

echo "dotenv: apt-get install$want"
$SUDO apt-get update -qq || fail "apt-get update failed"
# shellcheck disable=SC2086  # package list, split on purpose
$SUDO apt-get install -y $want || fail "could not install$want"
if command -v 1password >/dev/null 2>&1 || [ -x /opt/1Password/1password ]; then
  next_steps
  echo "dotenv:   and Settings > Security > Unlock using system authentication"
else
  if [ "$arch" = amd64 ]; then why="no desktop session"; else why="1Password has no $arch app package"; fi
  echo "dotenv: 1Password CLI installed, without the app ($why)."
  echo "dotenv: Add your account to the CLI with: op account add"
fi
hide_launcher_stub
