" plugins (vim-plug). Install with :PlugInstall or let chezmoi run it.
if filereadable(expand('~/.vim/autoload/plug.vim'))
  call plug#begin('~/.vim/plugged')

  Plug 'christoomey/vim-tmux-navigator'
  Plug 'christoomey/vim-tmux-runner'
  Plug 'preservim/nerdtree'
  Plug 'junegunn/fzf'

  call plug#end()
endif
