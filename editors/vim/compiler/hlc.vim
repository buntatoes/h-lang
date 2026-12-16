" Vim compiler file
" Compiler: hlc (H compiler)
" Maintainer: buntatoes

if exists("current_compiler")
  finish
endif
let current_compiler = "hlc"

let s:cpo_save = &cpo
set cpo&vim

CompilerSet makeprg=hlc\ %:S
CompilerSet errorformat=%f:%l:%c:\ error:\ %m,%f:%l:%c:\ warning:\ %m,%f:%l:\ error:\ %m,%f:%l:\ warning:\ %m,%-G\ %.%#,%-G%.%#

let &cpo = s:cpo_save
unlet s:cpo_save
