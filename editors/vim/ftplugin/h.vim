" Vim filetype plugin
" Language: H (.hln)
" Maintainer: buntatoes

if exists("b:did_ftplugin")
  finish
endif
let b:did_ftplugin = 1

let s:cpo_save = &cpo
set cpo&vim

setlocal commentstring=#\ %s
setlocal comments=:#
setlocal shiftwidth=2
setlocal softtabstop=2
setlocal tabstop=2
setlocal expandtab
setlocal suffixesadd=.hln
setlocal formatoptions-=t formatoptions+=croql

if exists("loaded_matchit")
  let b:match_ignorecase = 0
  let b:match_words =
        \ '\<\%(def\|struct\|union\|class\|enum\|interface\|if\|unless\|while\|for\|match\|with_arena\|do\)\>:' .
        \ '\<\%(elsif\|else\|when\)\>:' .
        \ '\<end\>'
endif

command! -buffer HFormat call s:HFormatBuffer()

if !exists("*s:HFormatBuffer")
  function! s:HFormatBuffer() abort
    if !executable("hlfmt")
      echohl ErrorMsg
      echomsg "hlfmt not found in PATH"
      echohl None
      return
    endif
    let l:path = expand("%:p")
    if empty(l:path)
      echohl WarningMsg
      echomsg "Save buffer to a file before running :HFormat"
      echohl None
      return
    endif
    let l:view = winsaveview()
    silent write
    let l:out = system(["hlfmt", "--write", l:path])
    if v:shell_error != 0
      echohl ErrorMsg
      echomsg "hlfmt failed: " . trim(l:out)
      echohl None
      return
    endif
    silent edit!
    call winrestview(l:view)
  endfunction
endif

let b:undo_ftplugin =
      \ "setlocal commentstring< comments< shiftwidth< softtabstop< tabstop< expandtab< suffixesadd< formatoptions<" .
      \ " | unlet! b:match_ignorecase b:match_words" .
      \ " | silent! delcommand HFormat"

let &cpo = s:cpo_save
unlet s:cpo_save
