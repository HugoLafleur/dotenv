# dotenv

My vim, tmux and zsh setup, managed with [chezmoi](https://www.chezmoi.io). Works on macOS (Homebrew) and Debian/Ubuntu (apt).

## Install

On a new machine:

```sh
sh -c "$(curl -fsLS get.chezmoi.io)" -- -b "$HOME/.local/bin" init --apply --branch vim-tmux-only HugoLafleur/dotenv
```

This installs chezmoi into `~/.local/bin` (without `-b`, it goes into `./bin` under the current directory). `--branch` is only needed until the branch is merged. Chezmoi installs the missing tools (vim, tmux, git, fzf, ag, tig, zsh), writes the configs, and installs prezto and the vim and tmux plugins.

It doesn't change your login shell, because that needs your password. If it isn't zsh, the install prints the command to run, e.g. `chsh -s /usr/bin/zsh`.

Options (environment variables):

- `DOTENV_SKIP_PACKAGES=1`: don't install packages.
- `DOTENV_SKIP_PLUGINS=1`: don't install prezto or the vim and tmux plugins.
- `DOTENV_NO_AUTO_TMUX=1` (at shell start, e.g. in your terminal profile): don't attach to tmux when zsh starts.

If a machine has no supported package manager, the install prints the missing tools and continues.

## zsh

- [Prezto](https://github.com/sorin-ionescu/prezto) is cloned into `~/.zprezto` with its submodules. `~/.zshenv`, `~/.zprofile`, `~/.zlogin` and `~/.zlogout` link to its runcoms; `~/.zshrc` and `~/.zpreztorc` come from this repo. Update prezto with `zprezto-update`.
- Modules: environment, terminal, editor (emacs keys), history, directory, spectrum, utility, completion, history-substring-search, prompt.
- The prompt is [Powerlevel10k](https://github.com/romkatv/powerlevel10k), configured by `~/.p10k.zsh`. Its icons need a [Nerd Font](https://www.nerdfonts.com) (v3) in the terminal, which you have to install and select yourself. To change the prompt, run `p10k configure`, then `chezmoi add ~/.p10k.zsh`.
- fzf key bindings: `C-r` history, `C-t` files, `M-c` cd. When the system fzf is too old for `fzf --zsh` (Ubuntu 24.04 ships 0.44), the shell uses the newer fzf binary that the vim plugin downloads.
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

The earlier `init.sh` symlinked `~/.vimrc`, `~/.tmux.conf`, `~/.vim`, `~/.zshrc` and the prezto runcoms into a checkout. On the first apply, chezmoi removes those symlinks (recording their targets in `~/.dotenv-backup/<timestamp>/symlinks.txt`) and moves any other existing files there too, including an existing `~/.zprezto` (a fresh one is cloned). The old checkout is never modified. Local edits to the old files, such as extra `PATH` lines in `~/.zprezto/runcoms/zprofile`, stay in the backup; copy back the ones you still need.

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
  dot_zshrc                        ~/.zshrc
  dot_zpreztorc                    ~/.zpreztorc (prezto modules and theme)
  dot_p10k.zsh                     ~/.p10k.zsh (Powerlevel10k prompt)
  symlink_dot_z*.tmpl              ~/.zshenv, ~/.zprofile, ~/.zlogin, ~/.zlogout -> prezto runcoms
  .chezmoiexternal.toml            vim-plug and TPM, fetched into place
  run_before_00-backup.sh          moves aside old files on first apply
  run_before_10-packages.sh        installs missing tools
  run_after_15-prezto.sh           clones prezto if ~/.zprezto is missing
  run_onchange_after_20-plugins.sh installs vim and tmux plugins when their lists change
tests/
  smoke.sh                         checks an applied home
  interactive.py                   drives tmux, vim and zsh in a terminal emulator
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

The vim-tmux-navigator plugin takes `C-h`, `C-j`, `C-k` and `C-l` in every pane, so in a shell they no longer delete a character, accept a line, kill to the end of the line or clear the screen. Use the arrow-key bindings instead, or remove the plugin from `~/.tmux.conf` to get them back.

The status bar is the themepack's `powerline/block/cyan`, with the session, user and window on the left and the time and date on the right. The separators are Nerd Font glyphs.

In vim, leader is `Space`. `C-n` toggles NERDTree, `C-p` and `C-o` open files with fzf, `C-q` and `C-e` move between tabs.

`~/.zshrc` puts `~/.local/bin` on `PATH`, so `tat` and `git-open` work inside tmux.

## Testing

- `tests/smoke.sh [--tools] [--plugins]` checks an applied home: the files, that vim and tmux load cleanly, that `git-open` parses remote URLs, and that no config reads credentials from files.
- `tests/interactive.py [--only SECTION,...]` checks what you see and press, against an applied home. It needs Python 3 and [pyte](https://github.com/selectel/pyte), a terminal emulator. It runs tmux in a private server, so it never touches a tmux you are using. Sections:
  - `tmux-bindings`: every binding in the table above is present, and the removed ones are absent.
  - `status-bar`: the custom status lines win over the theme's, and the rendered bar shows the session, user, window, time and date, with the round separators and the theme colour.
  - `tmux-keys`: presses the keys through a real terminal: splits, new window, zoom, resize, synchronize, copy to the clipboard, reload, `tat`, `git-open`, `tig`, and moving between vim and tmux panes.
  - `vim`: the mappings and options, then NERDTree, `C-n`, `C-p`/`C-o` with fzf, and the tab keys.
  - `zsh`: prezto and its modules are loaded, the prompt is Powerlevel10k with this repo's config (no setup wizard), fzf's `C-r` is bound, and the tmux auto-attach and its opt-out.
  It can't check that your terminal font has the Nerd Font glyphs.
- `tests/fresh-linux.sh [ubuntu:24.04 debian:12]` needs Docker. It builds a bare image with only curl, runs the real bootstrap, then `smoke.sh` and `interactive.py`. It also checks that a second apply changes nothing, and that the old symlink layout (including `~/.zshrc` and an old `~/.zprezto`) is backed up.
- CI (`.github/workflows/test.yml`) runs shellcheck, the Linux container tests, a macOS job (smoke and interactive), and gitleaks on each push and pull request.

CI is a soft gate: the checks report on pull requests but are not required by branch protection. To make one required, add it under Settings → Branches → required status checks.

## Not included

Work-specific tooling (ServiceNow, cloud CLIs, Kubernetes, 1Password scripts) has been removed from this repo. Scripts that read credentials from files will be rewritten to use the 1Password CLI in a separate change.
