" Vim syntax file
" Language:    Hurl (HTTP client)
" Maintainer:  Custom
" URL:         https://hurl.dev
" Description: Syntax highlighting for .hurl HTTP request files

if exists("b:current_syntax")
  finish
endif

let s:cpo_save = &cpo
set cpo&vim

" ─── Comments ────────────────────────────────────────────────────────────────
syn match hurlComment "#.*$" contains=hurlTodo
syn keyword hurlTodo TODO FIXME NOTE XXX HACK BUG WARN contained

" ─── HTTP Methods ────────────────────────────────────────────────────────────
syn match hurlMethod "^\s*\(GET\|POST\|PUT\|DELETE\|PATCH\|HEAD\|OPTIONS\|CONNECT\|TRACE\|LINK\|UNLINK\|PURGE\|LOCK\|UNLOCK\|PROPFIND\|PROPPATCH\)\ze\s" nextgroup=hurlUrl skipwhite

" ─── URLs ────────────────────────────────────────────────────────────────────
syn match hurlUrl "\S\+" contained contains=hurlTemplate

" ─── Response status line ────────────────────────────────────────────────────
syn match hurlResponseLine "^\s*HTTP\s\+[0-9*]\+" contains=hurlResponseVersion,hurlResponseStatus
syn match hurlResponseVersion "HTTP" contained
syn match hurlResponseStatus "[0-9*]\+" contained

" ─── Sections ────────────────────────────────────────────────────────────────
syn match hurlSection "^\s*\[QueryStringParams\]"
syn match hurlSection "^\s*\[FormParams\]"
syn match hurlSection "^\s*\[MultipartFormData\]"
syn match hurlSection "^\s*\[BasicAuth\]"
syn match hurlSection "^\s*\[Cookies\]"
syn match hurlSection "^\s*\[Captures\]"
syn match hurlSection "^\s*\[Asserts\]"
syn match hurlSection "^\s*\[Options\]"

" ─── Template variables {{var}} ──────────────────────────────────────────────
syn match hurlTemplate "{{[^}]*}}" contains=hurlTemplateDelim,hurlTemplateVar
syn match hurlTemplateDelim "{{\|}}" contained
syn match hurlTemplateVar "[^{}]\+" contained

" ─── Headers (key: value) ────────────────────────────────────────────────────
" Match header lines: word-chars (including -) followed by colon and value
" But NOT section headers like [Asserts] and NOT HTTP status
syn match hurlHeader "^\s*[A-Za-z][A-Za-z0-9_-]*\s*:" contains=hurlHeaderKey,hurlHeaderColon
syn match hurlHeaderKey "[A-Za-z][A-Za-z0-9_-]*" contained
syn match hurlHeaderColon ":" contained

" ─── Assert / Capture query types ────────────────────────────────────────────
syn keyword hurlQueryType status url header cookie body bytes jsonpath xpath regex sha256 md5 duration certificate variable
syn keyword hurlQueryType ip

" ─── Predicate types (assertions) ────────────────────────────────────────────
syn keyword hurlPredicateType equals notEquals greaterThan greaterThanOrEquals lessThan lessThanOrEquals
syn keyword hurlPredicateType startsWith endsWith matches exists isBoolean isCollection
syn keyword hurlPredicateType isDate isFloat isInteger isEmpty isNumber isString isIsoDate
syn match hurlPredicateType "\<contains\>"
syn match hurlPredicateType "\<includes\>"
syn match hurlPredicateType "\<not\s\+\(equals\|startsWith\|endsWith\|contains\|includes\|matches\|exists\|isEmpty\|isNumber\|isString\|isBoolean\|isFloat\|isInteger\|isCollection\|isDate\|isIsoDate\)\>"

" ─── Comparison operators ────────────────────────────────────────────────────
syn match hurlOperator "==\|!=\|>=\|<=\|>\|<"

" ─── Filter keywords ────────────────────────────────────────────────────────
syn keyword hurlFilter count htmlEscape htmlUnescape urlEncode urlDecode toInt toFloat daysAfterNow daysBeforeNow format nth replace split toDate

" ─── Option keywords ─────────────────────────────────────────────────────────
syn keyword hurlOption aws-sigv4 cacert cert compressed connect-timeout connect-to delay http1.0 http1.1 http2 http3 insecure ipv4 ipv6 key location location-trusted max-redirs netrc netrc-file netrc-optional output path-as-is proxy repeat resolve retry retry-interval skip ssl-no-revoke unix-socket user variable verbose very-verbose

" ─── Strings ─────────────────────────────────────────────────────────────────
" Double-quoted strings
syn region hurlString start=+"+ end=+"+ skip=+\\\\\|\\"+ contains=hurlStringEscape,hurlTemplate
syn match hurlStringEscape "\\[\"\\bfnrt]" contained
syn match hurlStringEscape "\\u{[0-9a-fA-F]\+}" contained

" Multi-line strings with ```...```
syn region hurlMultilineString start="^```$" end="^```$" contains=hurlTemplate

" Backtick strings
syn region hurlBacktickString start="`" end="`" skip="\\`" contains=hurlTemplate

" ─── Numbers ─────────────────────────────────────────────────────────────────
syn match hurlNumber "\<-\?\d\+\(\.\d\+\)\?\([eE][+-]\?\d\+\)\?\>"

" ─── Boolean & Null ──────────────────────────────────────────────────────────
syn keyword hurlBoolean true false
syn keyword hurlNull null

" ─── Special request body keywords ───────────────────────────────────────────
syn match hurlBodyType "^\s*\(file,\|base64,\|hex,\)"

" ─── Embedded JSON blocks ────────────────────────────────────────────────────
let s:has_json = 0
try
  unlet! b:current_syntax
  syn include @JSON syntax/json.vim
  let s:has_json = 1
catch
endtry

if s:has_json
  syn region hurlJSONBlock matchgroup=hurlCodeFence start="^```json\s*$" end="^```\s*$" contains=@JSON keepend
else
  syn region hurlJSONBlock matchgroup=hurlCodeFence start="^```json\s*$" end="^```\s*$" keepend contains=hurlString,hurlNumber,hurlBoolean,hurlNull
endif

" ─── Embedded GraphQL blocks ─────────────────────────────────────────────────
" Include GraphQL syntax inside ```graphql ... ``` fences
let s:has_graphql = 0
try
  unlet! b:current_syntax
  syn include @GraphQL syntax/graphql.vim
  let s:has_graphql = 1
catch
endtry

if s:has_graphql
  syn region hurlGraphQLBlock matchgroup=hurlCodeFence start="^```graphql\s*$" end="^```\s*$" contains=@GraphQL,hurlGqlVariablesBlock keepend
else
  " Fallback: basic GraphQL highlighting when syntax file not available
  syn region hurlGraphQLBlock matchgroup=hurlCodeFence start="^```graphql\s*$" end="^```\s*$" keepend contains=hurlGqlKeyword,hurlGqlType,hurlGqlVariable,hurlGqlDirective,hurlGqlString,hurlGqlNumber,hurlGqlComment,hurlTemplate,hurlGqlVariablesBlock
  syn keyword hurlGqlKeyword query mutation subscription fragment on type enum input interface union scalar contained containedin=hurlGraphQLBlock
  syn match hurlGqlType "\<[A-Z][A-Za-z0-9_]*\>" contained containedin=hurlGraphQLBlock
  syn match hurlGqlVariable "\$[A-Za-z_][A-Za-z0-9_]*" contained containedin=hurlGraphQLBlock
  syn match hurlGqlDirective "@[A-Za-z_][A-Za-z0-9_]*" contained containedin=hurlGraphQLBlock
  syn region hurlGqlString start=+"+ end=+"+ skip=+\\\\\|\\"+ contained containedin=hurlGraphQLBlock
  syn match hurlGqlNumber "\<-\?\d\+\(\.\d\+\)\?\>" contained containedin=hurlGraphQLBlock
  syn match hurlGqlComment "#.*$" contained containedin=hurlGraphQLBlock
endif

" Hurl-specific variables { ... } block inside GraphQL code fences (introduced in Hurl 2.0.0)
if s:has_json
  syn region hurlGqlVariablesBlock matchgroup=hurlGqlVariables start="^\s*variables\s*{" end="}" contained containedin=hurlGraphQLBlock contains=@JSON,hurlTemplate keepend
else
  syn region hurlGqlVariablesBlock matchgroup=hurlGqlVariables start="^\s*variables\s*{" end="}" contained containedin=hurlGraphQLBlock contains=hurlString,hurlNumber,hurlBoolean,hurlNull,hurlTemplate keepend
endif
syn match hurlGqlVariables "^\s*variables\ze\s*{" contained
hi def link hurlGqlVariables Keyword

" ─── Embedded XML blocks ─────────────────────────────────────────────────────
let s:has_xml = 0
try
  unlet! b:current_syntax
  syn include @XML syntax/xml.vim
  let s:has_xml = 1
catch
endtry

if s:has_xml
  syn region hurlXMLBlock matchgroup=hurlCodeFence start="^```xml\s*$" end="^```\s*$" contains=@XML keepend
else
  syn region hurlXMLBlock matchgroup=hurlCodeFence start="^```xml\s*$" end="^```\s*$" keepend contains=hurlString
endif

" ─── Highlighting links ─────────────────────────────────────────────────────
hi def link hurlComment          Comment
hi def link hurlTodo             Todo

hi def link hurlMethod           Keyword
hi def link hurlUrl              Underlined

hi def link hurlResponseVersion  Type
hi def link hurlResponseStatus   Number

hi def link hurlSection          Title

hi def link hurlTemplate         Special
hi def link hurlTemplateDelim    Delimiter
hi def link hurlTemplateVar      Identifier

hi def link hurlHeaderKey        Function
hi def link hurlHeaderColon      Delimiter

hi def link hurlQueryType        Type
hi def link hurlPredicateType    Conditional
hi def link hurlOperator         Operator
hi def link hurlFilter           Function
hi def link hurlOption           Keyword

hi def link hurlString           String
hi def link hurlStringEscape     SpecialChar
hi def link hurlMultilineString  String
hi def link hurlBacktickString   String
hi def link hurlNumber           Number
hi def link hurlBoolean          Boolean
hi def link hurlNull             Constant

hi def link hurlBodyType         PreProc
hi def link hurlCodeFence        Delimiter

hi def link hurlGqlKeyword       Keyword
hi def link hurlGqlType          Type
hi def link hurlGqlVariable      Identifier
hi def link hurlGqlDirective     PreProc

" ─── Synchronization ────────────────────────────────────────────────────────
syn sync match hurlSyncGraphQL grouphere hurlGraphQLBlock "^```graphql"
syn sync match hurlSyncGraphQL groupthere NONE "^```\s*$"
syn sync minlines=20 maxlines=300

let b:current_syntax = "hurl"

let &cpo = s:cpo_save
unlet s:cpo_save
