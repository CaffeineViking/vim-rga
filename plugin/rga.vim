" Description: View the AMD ISA of a shader with the Radeon GPU Analyzer.
" Maintainer: Erik S. V. Jansson <caffeineviking@gmail.com>

if exists('g:loaded_rga') || &compatible
    finish
endif
let g:loaded_rga = 1

command! -nargs=* -complete=customlist,rga#Complete Rga call rga#Compile(<f-args>)
command! RgaReplay call rga#Replay()
command! RgaAuto call rga#ToggleAuto()
command! RgaLog call rga#ShowLog()

nnoremap <silent> <Plug>(rga) :<C-U>Rga<CR>
nnoremap <silent> <Plug>(rga-replay) :<C-U>RgaReplay<CR>

augroup rga
    autocmd!
    autocmd BufWritePost * call rga#OnWrite()
augroup END
