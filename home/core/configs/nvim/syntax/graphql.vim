" Vim syntax file
" Language:    GraphQL
" Description: Basic GraphQL syntax for embedding in Hurl files

if exists("b:current_syntax")
  finish
endif

let s:cpo_save = &cpo
set cpo&vim

" Keywords
syn keyword graphqlKeyword query mutation subscription fragment on type enum input interface union scalar implements directive extend schema
syn keyword graphqlBoolean true false
syn keyword graphqlNull null

" Types (PascalCase)
syn match graphqlType "\<[A-Z][A-Za-z0-9_]*\>"

" Variables
syn match graphqlVariable "\$[A-Za-z_][A-Za-z0-9_]*"

" Directives
syn match graphqlDirective "@[A-Za-z_][A-Za-z0-9_]*"

" Strings
syn region graphqlString start=+"+ end=+"+ skip=+\\\\\|\\"+ contains=graphqlStringEscape
syn region graphqlBlockString start='"""' end='"""'
syn match graphqlStringEscape "\\[\"\\\/bfnrt]" contained
syn match graphqlStringEscape "\\u[0-9a-fA-F]\{4}" contained

" Numbers
syn match graphqlNumber "\<-\?\d\+\(\.\d\+\)\?\([eE][+-]\?\d\+\)\?\>"

" Comments
syn match graphqlComment "#.*$" contains=graphqlTodo
syn keyword graphqlTodo TODO FIXME NOTE XXX contained

" Punctuation
syn match graphqlOperator "[!&|=]"
syn match graphqlBrace "[{}()\[\]]"
syn match graphqlSpread "\.\.\."

" Highlighting
hi def link graphqlKeyword    Keyword
hi def link graphqlBoolean    Boolean
hi def link graphqlNull       Constant
hi def link graphqlType       Type
hi def link graphqlVariable   Identifier
hi def link graphqlDirective  PreProc
hi def link graphqlString     String
hi def link graphqlBlockString String
hi def link graphqlStringEscape SpecialChar
hi def link graphqlNumber     Number
hi def link graphqlComment    Comment
hi def link graphqlTodo       Todo
hi def link graphqlOperator   Operator
hi def link graphqlBrace      Delimiter
hi def link graphqlSpread     Operator

let b:current_syntax = "graphql"

let &cpo = s:cpo_save
unlet s:cpo_save
