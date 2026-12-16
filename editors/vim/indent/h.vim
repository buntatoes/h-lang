" Vim indent file
" Language: H (.hln)
" Maintainer: buntatoes

if exists("b:did_indent")
  finish
endif
let b:did_indent = 1

setlocal indentexpr=GetHIndent(v:lnum)
setlocal indentkeys=0{,0},0),0],!^F,o,O,e,=end,=elsif,=else,=when
setlocal nosmartindent

let b:undo_indent = "setlocal indentexpr< indentkeys< smartindent<"

if exists("*GetHIndent")
  finish
endif

function! s:StripCodeLine(line) abort
  " Replace string literals and char literals with spaces, then strip trailing # comment.
  let l:out = ''
  let l:i = 0
  let l:len = strlen(a:line)
  let l:in_dq = 0
  let l:in_sq = 0
  while l:i < l:len
    let l:ch = a:line[l:i]
    if l:in_dq
      if l:ch ==# '\' && l:i + 1 < l:len
        let l:i += 2
        continue
      elseif l:ch ==# '"'
        let l:in_dq = 0
      endif
      let l:out .= ' '
    elseif l:in_sq
      if l:ch ==# '\' && l:i + 1 < l:len
        let l:i += 2
        continue
      elseif l:ch ==# "'"
        let l:in_sq = 0
      endif
      let l:out .= ' '
    else
      if l:ch ==# '#'
        break
      elseif l:ch ==# '"'
        let l:in_dq = 1
        let l:out .= ' '
      elseif l:ch ==# "'"
        let l:in_sq = 1
        let l:out .= ' '
      else
        let l:out .= l:ch
      endif
    endif
    let l:i += 1
  endwhile
  return l:out
endfunction

function! s:BracketDelta(code) abort
  let l:opens = strlen(substitute(a:code, '[^(\[{]', '', 'g'))
  let l:closes = strlen(substitute(a:code, '[^)\]}]', '', 'g'))
  return l:opens - l:closes
endfunction

function! GetHIndent(lnum) abort
  if a:lnum <= 1
    return 0
  endif

  let l:prev_lnum = prevnonblank(a:lnum - 1)
  if l:prev_lnum == 0
    return 0
  endif

  " Skip pure comment lines when determining structural indent.
  while l:prev_lnum > 1 && getline(l:prev_lnum) =~# '^\s*#'
    let l:prev_lnum = prevnonblank(l:prev_lnum - 1)
  endwhile

  let l:sw = shiftwidth()
  let l:prev_raw = getline(l:prev_lnum)
  let l:prev = s:StripCodeLine(l:prev_raw)
  let l:cur = s:StripCodeLine(getline(a:lnum))
  let l:ind = indent(l:prev_lnum)

  " Previous line opened a block (and did not close it with 'end' on the same line).
  let l:prev_ends_with_end = (l:prev =~# '\<end\>\s*$')
  let l:prev_opens_block = 0

  if !l:prev_ends_with_end
    if l:prev =~# '^\s*\%(priv\s\+\)\?\%(mut\s\+\)\?\%(def\|struct\|union\|class\|enum\|interface\)\>'
      " Exclude extern declarations and single-line interface signatures if needed;
      " extern declarations never open a block.
      if l:prev !~# '^\s*\%(priv\s\+\)\?extern\>'
        let l:prev_opens_block = 1
      endif
    elseif l:prev =~# '^\s*\%(if\|elsif\|else\|unless\|while\|for\|when\|with_arena\)\>'
      let l:prev_opens_block = 1
    elseif l:prev =~# '\<do\>\s*\%(|[^|]*|\)\?\s*$'
      let l:prev_opens_block = 1
    endif
  endif

  " Handle multi-line brackets/parens on previous line.
  let l:bdelta = s:BracketDelta(l:prev)
  if l:bdelta > 0
    let l:ind += l:sw
  elseif l:prev_opens_block
    let l:ind += l:sw
  endif

  " Dedent when current line closes a block or starts a mid-block clause.
  if l:cur =~# '^\s*\%(end\|elsif\|else\)\>'
    let l:ind -= l:sw
  elseif l:cur =~# '^\s*when\>'
    " Align 'when' with 'match' or sibling 'when'; dedent if previous line was inside a 'when' body.
    if l:prev !~# '^\s*match\>' && l:prev !~# '^\s*when\>'
      let l:ind -= l:sw
    endif
  elseif l:cur =~# '^\s*[)\]}]'
    let l:ind -= l:sw
  endif

  " When exiting a 'match' block on 'end', match the 'match' keyword's indent if previous was inside 'when'.
  if l:cur =~# '^\s*end\>' && l:prev !~# '^\s*\%(match\|when\)\>'
    let l:scan = l:prev_lnum
    let l:depth = 0
    while l:scan >= 1
      let l:sc = s:StripCodeLine(getline(l:scan))
      if l:sc =~# '^\s*end\>'
        let l:depth += 1
      elseif l:sc =~# '^\s*match\>'
        if l:depth == 0
          return indent(l:scan)
        endif
        let l:depth -= 1
      elseif l:sc =~# '^\s*\%(priv\s\+\)\?\%(mut\s\+\)\?\%(def\|struct\|union\|class\|enum\|interface\|if\|unless\|while\|for\|with_arena\)\>' || l:sc =~# '\<do\>\s*\%(|[^|]*|\)\?\s*$'
        if l:sc !~# '\<end\>\s*$' && l:sc !~# '^\s*\%(priv\s\+\)\?extern\>'
          if l:depth == 0
            return indent(l:scan)
          endif
          let l:depth -= 1
        endif
      endif
      let l:scan -= 1
    endwhile
  endif

  return l:ind < 0 ? 0 : l:ind
endfunction
