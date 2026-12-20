" plugins (vim-plug). Install with :PlugInstall or let chezmoi run it.
if filereadable(expand('~/.vim/autoload/plug.vim'))
  call plug#begin('~/.vim/plugged')

  Plug 'christoomey/vim-tmux-navigator'
  Plug 'christoomey/vim-tmux-runner'
  Plug 'preservim/nerdtree'
  " The hook downloads the fzf binary this plugin expects: distro fzf is often
  " older than the plugin's minimum (Ubuntu 24.04: 0.44, Debian 12: 0.38).
  Plug 'junegunn/fzf', { 'do': { -> fzf#install() } }

  call plug#end()
endif
