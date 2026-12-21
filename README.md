# dotenv

My vim and tmux setup, plus zsh on macOS, managed with [chezmoi](https://www.chezmoi.io). Works on macOS (Homebrew) and Debian/Ubuntu (apt).

## Install

On a new machine:

```sh
sh -c "$(curl -fsLS get.chezmoi.io)" -- -b "$HOME/.local/bin" init --apply HugoLafleur/dotenv
```

This installs chezmoi into `~/.local/bin` (without `-b`, it goes into `./bin` under the current directory). Chezmoi installs the missing tools (vim, tmux, git, fzf, ag, tig), writes the configs, and installs the vim and tmux plugins, Hack Nerd Font and [1Password](#1password). On macOS it also sets up zsh with prezto.

On Linux the shell stays bash: chezmoi doesn't touch `~/.bashrc` or any zsh file.

Options (environment variables):

- `DOTENV_SKIP_PACKAGES=1`: don't install packages.
- `DOTENV_SKIP_PLUGINS=1`: don't install prezto or the vim and tmux plugins.
- `DOTENV_SKIP_FONTS=1`: don't install Hack Nerd Font (e.g. on a server you only SSH into).
- `DOTENV_SKIP_1PASSWORD=1`: don't install 1Password.
- `DOTENV_NO_AUTO_TMUX=1` (macOS, at shell start, e.g. in your terminal profile): don't attach to tmux when zsh starts.

If a machine has no supported package manager, the install prints the missing tools and continues.

## Font

The tmux status bar and the Powerlevel10k prompt use [Nerd Font](https://www.nerdfonts.com) glyphs, so the install adds Hack Nerd Font:

- macOS: the Homebrew cask `font-hack-nerd-font`, unless a Hack Nerd Font is already in `~/Library/Fonts`.
- Linux: the latest release is downloaded into `~/.local/share/fonts/HackNerdFont` and registered with fontconfig. chezmoi refreshes it weekly.

Then select "Hack Nerd Font Mono" in your terminal's settings: the install can't do that part. The font is only needed on the machine whose terminal you look at, not on servers you SSH into.

## 1Password

The install adds the [1Password CLI](https://developer.1password.com/docs/cli/) (`op`) and the 1Password app, which lets the CLI unlock with Touch ID or your system password instead of your account password. Whatever is already installed is left alone, so on a machine that has both this step does nothing.

- macOS: the Homebrew casks `1password-cli` and `1password`. The app is skipped if `1Password.app` is already in `/Applications` or `~/Applications`.
- Linux (apt): 1Password's apt repository is added as [their docs](https://developer.1password.com/docs/cli/get-started/) describe, after checking that its signing key has the pinned fingerprint `3FEF 9748 469A DBE1 5DA7 CA80 AC2D 6274 2012 EA22`. If the fingerprint doesn't match, nothing is installed. Then it installs `1password-cli` (amd64 and arm64), and the `1password` app on amd64 when you run the install from a desktop session. Over SSH (no `DISPLAY` or `WAYLAND_DISPLAY`) and on arm64 you get only the CLI.
- Linux, where the app is installed: its package also ships its old launcher entry, `1password.desktop`, marked `Hidden=true`. Some launchers, including COSMIC's, ignore that and show 1Password twice. The install moves it aside with `dpkg-divert`, so 1Password updates don't bring it back. Nothing uses that entry; `onepassword://` links go to the real one, `com.onepassword.OnePassword.desktop`. To undo: `sudo dpkg-divert --local --rename --remove /usr/share/applications/1password.desktop`.

Then, once per machine:

1. Open the app and sign in to your account.
2. Settings → Developer → turn on "Integrate with 1Password CLI". On Linux, also turn on Settings → Security → "Unlock using system authentication".
3. Check with `op vault list`: the app asks you to approve, then the CLI lists your vaults.

Without the app (a server), add your account to the CLI with `op account add`.

A failed 1Password install prints a warning and doesn't fail the rest of the install.

## zsh (macOS)

The zsh layer is installed only on macOS. It doesn't change your login shell, because that needs your password: if it isn't zsh, the install prints `chsh -s /bin/zsh`.

- [Prezto](https://github.com/sorin-ionescu/prezto) is cloned into `~/.zprezto` with its submodules. `~/.zshenv`, `~/.zprofile`, `~/.zlogin` and `~/.zlogout` link to its runcoms; `~/.zshrc` and `~/.zpreztorc` come from this repo. Update prezto with `zprezto-update`.
- Modules: environment, terminal, editor (emacs keys), history, directory, spectrum, utility, completion, history-substring-search, prompt.
- The prompt is [Powerlevel10k](https://github.com/romkatv/powerlevel10k), configured by `~/.p10k.zsh`. Its icons need the Nerd Font (see [Font](#font)) selected in the terminal. To change the prompt, run `p10k configure`, then `chezmoi add ~/.p10k.zsh`.
- fzf key bindings: `C-r` history, `C-t` files, `M-c` cd.
- An interactive zsh outside tmux attaches to an existing tmux session, or creates one named after the directory (`tat`). Set `DOTENV_NO_AUTO_TMUX=1` to turn this off.

## Daily use

```sh
chezmoi edit ~/.vimrc     # edit the source, not the target
chezmoi diff              # preview what would change
chezmoi apply             # write the changes
chezmoi cd                # open a shell in the repo, for git
```

Chezmoi writes plain files into `$HOME`, not symlinks into this repo.

## Migrating from the old setup

The earlier `init.sh` symlinked `~/.vimrc`, `~/.tmux.conf`, `~/.vim` and the zsh files into a checkout. On the first apply, chezmoi removes those symlinks (recording their targets in `~/.dotenv-backup/<timestamp>/symlinks.txt`) and moves any other existing files there too. The old checkout is never modified.

On macOS this includes `~/.zshrc`, the prezto runcom links, `~/.p10k.zsh` and an existing `~/.zprezto` (a fresh one is cloned). Local edits to those, such as extra `PATH` lines in `~/.zprezto/runcoms/zprofile`, stay in the backup; copy back the ones you still need. On Linux the zsh files and `~/.zprezto` are left where they are.

## Layout

```
.chezmoiroot                       chezmoi source is home/
home/
  dot_vimrc                        ~/.vimrc
  dot_tmux.conf.tmpl               ~/.tmux.conf
  dot_vim/plugins.vim              ~/.vim/plugins.vim (vim-plug list)
  dot_vim/colors/                  ~/.vim/colors/
  dot_local/bin/executable_tat     ~/.local/bin/tat (attach/create a session named after the directory)
  dot_local/bin/executable_git-open  ~/.local/bin/git-open (open the repo's web page)
  dot_zshrc                        ~/.zshrc (macOS)
  dot_zpreztorc                    ~/.zpreztorc (macOS; prezto modules and theme)
  dot_p10k.zsh                     ~/.p10k.zsh (macOS; Powerlevel10k prompt)
  symlink_dot_z*.tmpl              ~/.zshenv, ~/.zprofile, ~/.zlogin, ~/.zlogout -> prezto runcoms (macOS)
  .chezmoiignore                   skips the zsh files on Linux, and the font on macOS or with DOTENV_SKIP_FONTS=1
  .chezmoiexternal.toml            vim-plug, TPM and (Linux) Hack Nerd Font, fetched into place
  run_before_00-backup.sh          moves aside old files on first apply
  run_before_10-packages.sh        installs missing tools
  run_after_15-prezto.sh           clones prezto if ~/.zprezto is missing (macOS)
  run_after_16-fonts.sh            installs the font cask (macOS) or registers the font (Linux)
  run_onchange_after_20-plugins.sh installs vim and tmux plugins when their lists change
  run_after_30-1password.sh        installs the 1Password CLI and app if missing
tests/
  smoke.sh                         checks an applied home
  interactive.py                   drives tmux, vim and zsh (macOS) in a terminal emulator
  fresh-linux.sh                   bootstraps a bare Ubuntu/Debian container
  Dockerfile
```

## Key bindings

Prefix is `C-s`.

| Key | Action |
| --- | --- |
| `prefix r` | reload `~/.tmux.conf` |
| `prefix C-b` | types `tat && exit` into the pane: attach to or create the session named after the directory |
| `prefix -` / `prefix =` | split below / to the right, in the current path |
| `prefix c` | new window in the current path |
| `C-f` | zoom pane |
| `prefix i` | toggle synchronize-panes |
| `prefix o` | open the repo's GitHub/GitLab page (`git-open`) |
| `C-t` | open `tig` in a split (if in a git repo) |
| `C-Left/Down/Up/Right` | move between panes, or between vim splits |
| `Shift+Left/Right/Up/Down` | resize pane |
| `C-\` | copy mode (vi keys; `v` selects, `y` copies to the system clipboard) |
| `C-h/j/k/l` | move between panes or vim splits (vim-tmux-navigator plugin) |
| `prefix C-r` | restore the last saved sessions (tmux-resurrect) |

The vim-tmux-navigator plugin takes `C-h`, `C-j`, `C-k` and `C-l` in every pane, so in a shell they no longer delete a character, accept a line, kill to the end of the line or clear the screen. Use the arrow-key bindings instead, or remove the plugin from `~/.tmux.conf` to get them back.

tmux-continuum saves your sessions every 15 minutes, through a call in the status bar. It stays off while a second tmux server is running, so saves from two servers don't overwrite each other. There's no manual save key: tmux-resurrect's `prefix C-s` is taken by send-prefix.

The status bar is the themepack's `powerline/block/cyan`, with the session, user and window on the left and the time and date on the right. The separators are Nerd Font glyphs (see [Font](#font)).

In vim, leader is `Space`. `C-n` toggles NERDTree, `C-p` and `C-o` open files with fzf, `C-q` and `C-e` move between tabs.

`tat` and `git-open` need `~/.local/bin` on `PATH`. On macOS `~/.zshrc` adds it; on Ubuntu and Debian the stock `~/.profile` adds it at login once the directory exists.

## Testing

- `tests/smoke.sh [--tools] [--plugins]` checks an applied home: the files, that vim and tmux load cleanly, that `git-open` parses remote URLs, and that no config reads credentials from files. `--tools` also checks the tools and 1Password: `op` runs, the app is installed (macOS), and there is at most one 1Password apt source, which apt reads without warnings, and one 1Password launcher entry (Linux). `--plugins` also checks the plugins and that Hack Nerd Font is installed and, on Linux, found by fontconfig.
- `tests/interactive.py [--only SECTION,...]` checks what you see and press, against an applied home. It needs Python 3 and [pyte](https://github.com/selectel/pyte), a terminal emulator. It runs tmux in a private server, so it never touches a tmux you are using. Sections:
  - `tmux-bindings`: every binding in the table above is present, and the removed ones are absent.
  - `status-bar`: the custom status lines win over the theme's, and the rendered bar shows the session, user, window, time and date, with the round separators and the theme colour. tmux-continuum's auto-save call survives the custom status line, and a due save writes a file (skipped while another tmux server runs).
  - `tmux-keys`: presses the keys through a real terminal: splits, new window, zoom, resize, synchronize, copy to the clipboard, reload, `tat`, `git-open`, `tig`, and moving between vim and tmux panes.
  - `vim`: the mappings and options, then NERDTree, `C-n`, `C-p`/`C-o` with fzf, and the tab keys.
  - `zsh` (macOS only): prezto and its modules are loaded, the prompt is Powerlevel10k with this repo's config (no setup wizard), fzf's `C-r` is bound, and the tmux auto-attach and its opt-out.
  It can't check which font your terminal uses.
- `tests/fresh-linux.sh [ubuntu:24.04 debian:12]` needs Docker. It builds a bare image with only curl, runs the real bootstrap, then `smoke.sh` and `interactive.py`. It also checks that a second apply changes nothing, that the old symlink layout is backed up, and that zsh files (an old `~/.zshrc` link and `~/.zprezto`) are left alone and zsh isn't installed. For 1Password it checks the repository's pinned key, that the app is installed only with a desktop session (`DISPLAY` set) and only on amd64, that its duplicate launcher entry is diverted and stays away when the package is reinstalled, and that a repository already set up the way the app leaves it (`1password.sources`) is reused rather than added a second time.
- CI (`.github/workflows/test.yml`) runs shellcheck, the Linux container tests (Ubuntu and Debian on amd64, Ubuntu on arm64), a macOS job (smoke and interactive, including zsh), and gitleaks on each push and pull request.

CI is a soft gate: the checks report on pull requests but are not required by branch protection. To make one required, add it under Settings → Branches → required status checks.

## Not included

Work-specific tooling (ServiceNow, cloud CLIs, Kubernetes, 1Password scripts) has been removed from this repo. This repo installs the 1Password CLI; the scripts that read credentials from files will be rewritten to use it in a separate repo.
