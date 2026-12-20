# dotenv

My vim and tmux setup, managed with [chezmoi](https://www.chezmoi.io). Works on macOS (Homebrew) and Debian/Ubuntu (apt).

## Install

On a new machine:

```sh
sh -c "$(curl -fsLS get.chezmoi.io)" -- init --apply --branch vim-tmux-only HugoLafleur/dotenv
```

`--branch` is only needed until the branch is merged. Chezmoi installs the missing tools (vim, tmux, git, fzf, ag, tig), links the configs, and installs the vim and tmux plugins.

Options (environment variables):

- `DOTENV_SKIP_PACKAGES=1`: don't install packages.
- `DOTENV_SKIP_PLUGINS=1`: don't install vim or tmux plugins.

If a machine has no supported package manager, the install prints the missing tools and continues.

## Daily use

```sh
chezmoi edit ~/.vimrc     # edit the source, not the target
chezmoi diff              # preview what would change
chezmoi apply             # write the changes
chezmoi cd                # open a shell in the repo, for git
```

Chezmoi writes plain files into `$HOME`, not symlinks into this repo.

## Migrating from the old setup

The earlier `init.sh` symlinked `~/.vimrc`, `~/.tmux.conf` and `~/.vim` into a checkout. On the first apply, chezmoi removes those symlinks (recording their targets in `~/.dotenv-backup/<timestamp>/symlinks.txt`) and moves any other existing files there too. The old checkout is never modified.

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
  .chezmoiexternal.toml            vim-plug and TPM, fetched into place
  run_before_00-backup.sh          moves aside old files on first apply
  run_before_10-packages.sh        installs missing tools
  run_onchange_after_20-plugins.sh installs vim and tmux plugins when their lists change
tests/
  smoke.sh                         checks an applied home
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
| `C-\` | copy mode (vi keys; `v` selects, `y` copies) |

In vim, leader is `Space`. `C-n` toggles NERDTree, `C-p` and `C-o` open files with fzf, `C-q` and `C-e` move between tabs.

`git-open` must be on `PATH` inside tmux, so `~/.local/bin` has to be on the shell's `PATH` (usually set in `~/.profile` or `~/.zshenv`).

## Testing

- `tests/smoke.sh [--tools] [--plugins]` checks an applied home: the files, that vim and tmux load cleanly, that `git-open` parses remote URLs, and that no config reads credentials from files.
- `tests/fresh-linux.sh [ubuntu:24.04 debian:12]` needs Docker. It builds a bare image with only curl, then runs the real bootstrap. It also checks that a second apply changes nothing, and that the old symlink layout is backed up.
- CI (`.github/workflows/test.yml`) runs shellcheck, the Linux container tests, a macOS job, and gitleaks on each push and pull request.

CI is a soft gate: the checks report on pull requests but are not required by branch protection. To make one required, add it under Settings → Branches → required status checks.

## Not included

Work-specific tooling (ServiceNow, cloud CLIs, Kubernetes, 1Password scripts) has been removed from this repo. Scripts that read credentials from files will be rewritten to use the 1Password CLI in a separate change.
