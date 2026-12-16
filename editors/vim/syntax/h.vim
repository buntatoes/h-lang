" Vim syntax file
" Language: H (.hln)
" Maintainer: buntatoes

if exists("b:current_syntax")
  finish
endif

let s:cpo_save = &cpo
set cpo&vim

syn case match

" Comments
syn keyword hTodo contained TODO FIXME XXX NOTE HACK BUG
syn match hComment "#.*$" contains=hTodo,@Spell

" Attributes (@[nogc], @[repr(C)], @[cfg(...)], etc.)
syn region hAttribute start="@\[" end="\]" contains=hAttrString,hNumber
syn region hAttrString contained start=+"+ skip=+\\\\\|\\"+ end=+"+

" Strings with escapes and nested #{...} interpolation
syn match hEscape contained "\\\(x[0-9a-fA-F]\{2}\|u{[0-9a-fA-F]\+}\|.\)"
syn region hInterpolation contained matchgroup=hInterpDelim start="#{" end="}" contains=TOP
syn region hString start=+"+ skip=+\\\\\|\\"+ end=+"+ contains=hEscape,hInterpolation,@Spell

" Character literals
syn match hChar "'\\\?[^'\\]'"
syn match hChar "'\\\(x[0-9a-fA-F]\{2}\|u{[0-9a-fA-F]\+}\|[nrt0'\"\\]\)'"

" Numbers (hex, float with optional exponent, decimal with '_' separators)
syn match hNumber "\<0[xX][0-9a-fA-F][0-9a-fA-F_]*\>"
syn match hFloat "\<[0-9][0-9_]*\.[0-9][0-9_]*\([eE][+-]\?[0-9][0-9_]*\)\?\>"
syn match hFloat "\<[0-9][0-9_]*[eE][+-]\?[0-9][0-9_]*\>"
syn match hNumber "\<[0-9][0-9_]*\>"

" Keywords
syn keyword hConditional if elsif else unless match when
syn keyword hRepeat while for in break next
syn keyword hStatement return
syn keyword hStructure struct union class enum interface
syn keyword hKeyword mut end const extern do with_arena defer fn yield
syn keyword hKeyword def nextgroup=hFunctionDecl skipwhite
syn keyword hInclude import
syn keyword hOperatorWord and or not

" Contextual keywords: priv, top-level type alias, and import ... as alias
syn match hStorageClass "\%(^\|\s\)\zs\<priv\>\ze\s\+\%(def\|mut\|struct\|union\|class\|enum\|interface\|const\|extern\|type\|@\[\|[a-z_][A-Za-z0-9_]*\s*:\)"
syn match hStructure "^\s*\%(priv\s\+\)\?\zs\<type\>\ze\s\+[A-Z]"
syn match hInclude "^\s*import\s\+\%(\"[^\"]*\"\|[a-z_][A-Za-z0-9_/]*\)\s\+\zs\<as\>\ze\s\+[a-z_]"

" Language constants
syn keyword hBoolean true false
syn keyword hConstant nil self

" Compiler intrinsics / built-ins
syn keyword hBuiltin sizeof alignof offsetof static_assert bitcast field_parent_ptr utf16 asm asm_intel asm_pure global_asm

" Built-in and standard types
syn keyword hBuiltinType I8 I16 I32 I64 Isize U8 U16 U32 U64 Usize F32 F64 Bool Void String Array StaticArray Simd Ptr Slice Arena Fn Target Result Map Heap

" User types (all H types begin with an ASCII uppercase letter)
syn match hType "\<[A-Z][A-Za-z0-9_]*\>"

" Instance fields (@field)
syn match hIvar "@[a-z_][A-Za-z0-9_]*"

" Function and method declarations (def name)
syn match hFunctionDecl contained "\<[a-z_][A-Za-z0-9_]*\>"

" Operators and punctuation
syn match hOperator "\.\.\.\|\.\.=\|\.\.\|&\.\|\.\*\|??\|->\|<<=\|>>=\|<<\|>>\|==\|!=\|<=\|>=\|+=\|-=\|\*=\|/=\|%=\|&=\||=\|\^=\|&&\|||\|[=+\-*/%<>!&|^~?]"

" Highlight links
hi def link hTodo Todo
hi def link hComment Comment
hi def link hAttribute PreProc
hi def link hAttrString String
hi def link hEscape SpecialChar
hi def link hInterpDelim Delimiter
hi def link hString String
hi def link hChar Character
hi def link hNumber Number
hi def link hFloat Float
hi def link hConditional Conditional
hi def link hRepeat Repeat
hi def link hStatement Statement
hi def link hStructure Structure
hi def link hKeyword Keyword
hi def link hInclude Include
hi def link hOperatorWord Operator
hi def link hStorageClass StorageClass
hi def link hBoolean Boolean
hi def link hConstant Constant
hi def link hBuiltin Special
hi def link hBuiltinType Type
hi def link hType Type
hi def link hIvar Identifier
hi def link hFunctionDecl Function
hi def link hOperator Operator

let b:current_syntax = "h"

let &cpo = s:cpo_save
unlet s:cpo_save
