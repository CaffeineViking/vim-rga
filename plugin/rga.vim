" Description: View the AMD ISA of a shader with the Radeon GPU Analyzer.
" Maintainer: Erik S. V. Jansson <caffeineviking@gmail.com>

if exists('g:loaded_rga') || &compatible
    finish
endif
let g:loaded_rga = 1

command! -nargs=* -complete=customlist,rga#Complete Rga call rga#Compile(<f-args>)

nnoremap <silent> <Plug>(rga) :<C-U>Rga<CR>

augroup rga
    autocmd!
    autocmd BufWritePost * call rga#OnWrite()
augroup END
