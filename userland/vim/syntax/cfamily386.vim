" The console syntax covers C and C++ without loading a global filetype table.
if exists('b:current_syntax')
  finish
endif

syntax case match
syntax match   c386Function  /\<\h\w*\ze\s*(/
syntax keyword c386Type      void char short int long float double signed unsigned
syntax keyword c386Type      struct enum union typedef const volatile static extern
syntax keyword c386Type      inline restrict _Bool _Complex _Atomic size_t ptrdiff_t
syntax keyword c386Type      bool thread_local constexpr typeof typeof_unqual
syntax match   c386Type      /\<u\=int\%(8\|16\|32\|64\|ptr\)_t\>/
syntax keyword c386Statement if else switch case default for while do break continue
syntax keyword c386Statement return goto sizeof alignof alignas static_assert
syntax keyword c386Constant  NULL true false nullptr
syntax match   c386Number    /\<\d[[:alnum:]_.']*/
syntax match   c386Directive /^\s*\zs#\s*\h\w*/
syntax match   c386Escape    /\\./ contained
syntax region  c386String    start=/"/ skip=/\\./ end=/"/ contains=c386Escape
syntax region  c386Character start=/'/ skip=/\\./ end=/'/ contains=c386Escape
syntax keyword c386Todo      TODO FIXME XXX contained
syntax region  c386Comment   start=+/\*+ end=+\*/+ contains=c386Todo
syntax match   c386Comment   +//.*+ contains=c386Todo

if &l:filetype ==# 'cpp'
  syntax keyword c386Type      class namespace template typename auto decltype using
  syntax keyword c386Type      consteval constinit wchar_t char8_t char16_t char32_t
  syntax keyword c386Statement new delete this throw try catch public protected private
  syntax keyword c386Statement operator override final virtual friend explicit noexcept
  syntax keyword c386Statement dynamic_cast static_cast const_cast reinterpret_cast
  syntax keyword c386Statement concept requires co_await co_return co_yield
  syntax region c386String start=+\<R"\z([[:alnum:]_]*\)(+ end=+)\z1"+
endif

syntax sync ccomment c386Comment minlines=20
highlight default link c386Type      Type
highlight default link c386Statement Statement
highlight default link c386Function  Function
highlight default link c386Directive PreProc
highlight default link c386Comment   Comment
highlight default link c386String    String
highlight default link c386Character String
highlight default link c386Number    Constant
highlight default link c386Constant  Constant
highlight default link c386Escape    Special
highlight default link c386Todo      Todo
let b:current_syntax = &l:filetype
