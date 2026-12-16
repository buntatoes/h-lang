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
if !exists("g:h_nvim_proj_loaded")
  command! -buffer -nargs=? -complete=customlist,s:HProjViewComplete HProjView call s:HProjView(<q-args>)
  command! -buffer HProjEdit call s:HProjEdit()
endif
command! -buffer -nargs=+ HProjApply call s:HProjApply(<f-args>)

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

if !exists("*s:HProjViewComplete")
  function! s:HProjViewComplete(ArgLead, CmdLine, CursorPos) abort
    let l:modes = ['outline', 'tree', 'table', 'source', 'json']
    return filter(l:modes, 'stridx(v:val, a:ArgLead) == 0')
  endfunction
endif

if !exists("*s:HProjView")
  function! s:HProjView(mode) abort
    if !executable("hlproj")
      echohl ErrorMsg
      echomsg "hlproj not found in PATH"
      echohl None
      return
    endif
    let l:path = expand("%:p")
    if empty(l:path)
      echohl WarningMsg
      echomsg "Save buffer to a file before running :HProjView"
      echohl None
      return
    endif
    if &modified
      silent write
    endif
    let l:mode = empty(a:mode) ? "outline" : a:mode
    let l:out = system(["hlproj", "view", "--mode", l:mode, "--ids", l:path])
    if v:shell_error != 0
      echohl ErrorMsg
      echomsg "hlproj view failed: " . trim(l:out)
      echohl None
      return
    endif
    let l:lines = split(l:out, '\r\?\n', 1)
    if len(l:lines) > 1 && empty(l:lines[-1])
      call remove(l:lines, -1)
    endif
    let l:title = "HProj://" . l:mode
    let l:winnr = bufwinnr(l:title)
    if l:winnr != -1
      execute l:winnr . "wincmd w"
    else
      botright vnew
      silent execute "file " . fnameescape(l:title)
      setlocal buftype=nofile bufhidden=wipe noswapfile
      nnoremap <buffer> <silent> q :close<CR>
    endif
    setlocal modifiable noreadonly
    silent %delete _
    call setline(1, l:lines)
    setlocal nomodifiable readonly
    if l:mode ==# "source"
      setlocal filetype=h
    elseif l:mode ==# "json"
      setlocal filetype=json
    else
      setlocal filetype=text
    endif
  endfunction
endif

if !exists("*s:HProjReloadAfterTerm")
  function! s:HProjReloadAfterTerm(bufnr, view, job, status) abort
    let l:winnr = bufwinnr(a:bufnr)
    if l:winnr != -1
      execute l:winnr . "wincmd w"
      silent edit!
      call winrestview(a:view)
    endif
  endfunction
endif

if !exists("*s:HProjEdit")
  function! s:HProjEdit() abort
    if !executable("hlproj")
      echohl ErrorMsg
      echomsg "hlproj not found in PATH"
      echohl None
      return
    endif
    let l:path = expand("%:p")
    if empty(l:path)
      echohl WarningMsg
      echomsg "Save buffer to a file before running :HProjEdit"
      echohl None
      return
    endif
    let l:bufnr = bufnr("%")
    let l:view = winsaveview()
    silent write
    if has("terminal") && exists("*term_start")
      botright call term_start(["hlproj", "edit", l:path], {
            \ 'term_finish': 'close',
            \ 'exit_cb': function('s:HProjReloadAfterTerm', [l:bufnr, l:view]),
            \ })
    else
      execute "!hlproj edit " . shellescape(l:path)
      silent edit!
      call winrestview(l:view)
    endif
  endfunction
endif

if !exists("*s:HProjApply")
  function! s:HProjApply(op, ...) abort
    if !executable("hlproj")
      echohl ErrorMsg
      echomsg "hlproj not found in PATH"
      echohl None
      return
    endif
    let l:path = expand("%:p")
    if empty(l:path)
      echohl WarningMsg
      echomsg "Save buffer to a file before running :HProjApply"
      echohl None
      return
    endif
    let l:view = winsaveview()
    silent write
    let l:cmd = ["hlproj", "apply", "--op", a:op, "--in-place"]
    if a:0 >= 1 && !empty(a:1)
      call add(l:cmd, "--node")
      call add(l:cmd, a:1)
    endif
    if a:0 >= 2 && !empty(a:2)
      call add(l:cmd, "--arg")
      call add(l:cmd, join(a:000[1:], " "))
    endif
    call add(l:cmd, l:path)
    let l:out = system(l:cmd)
    if v:shell_error != 0
      echohl ErrorMsg
      echomsg "hlproj apply failed: " . trim(l:out)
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
      \ " | silent! delcommand HFormat" .
      \ " | silent! delcommand HProjApply"
if !exists("g:h_nvim_proj_loaded")
  let b:undo_ftplugin .= " | silent! delcommand HProjView | silent! delcommand HProjEdit"
endif

let &cpo = s:cpo_save
unlet s:cpo_save
