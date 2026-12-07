call dein#add('hail2u/vim-css3-syntax', { 'rev': 'bea4ac6eafe1e864645639c68a4ae454f21e08f8', 'on_ft': ['css','scss','sass'] })

augroup filetype_css
  autocmd!
  autocmd FileType css,scss,sass setlocal shiftwidth=2
augroup END

