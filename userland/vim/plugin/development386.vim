" Native console development commands. Loaded for all file types.
if exists('g:loaded_development386')
  finish
endif
let g:loaded_development386 = 1

function! s:root() abort
  let directory = expand('%:p:h')
  if empty(directory)
    let directory = getcwd()
  endif
  while 1
    for marker in ['.git', 'CMakeLists.txt', 'meson.build', 'Makefile', 'build.ninja']
      if getftype(directory . '/' . marker) !=# ''
        return directory
      endif
    endfor
    let parent = fnamemodify(directory, ':h')
    if parent ==# directory
      return getcwd()
    endif
    let directory = parent
  endwhile
endfunction

function! s:run(command) abort
  if &modified
    update
  endif
  let saved = &l:makeprg
  try
    " Resolve relative diagnostic filenames from the project's directory.
    execute 'lcd' fnameescape(s:root())
    let &l:makeprg = a:command
    silent make!
    cwindow
  finally
    let &l:makeprg = saved
  endtry
endfunction

function! s:build(test) abort
  let root = s:root()
  " A real 386/486 has one CPU and little RAM. Host image builds use all cores.
  if filereadable(root . '/build/CMakeCache.txt') || filereadable(root . '/CMakeLists.txt')
    let setup = filereadable(root . '/build/CMakeCache.txt') ? '' :
          \ 'cmake -S . -B build -G Ninja -DCMAKE_BUILD_TYPE=MinSizeRel -DCMAKE_EXPORT_COMPILE_COMMANDS=ON && '
    let test = a:test ? ' && ctest --test-dir build --output-on-failure --parallel 1' : ''
    call s:run(setup . 'cmake --build build --parallel 1' . test)
  elseif filereadable(root . '/meson.build')
    let setup = filereadable(root . '/build/meson-private/coredata.dat') ? '' :
          \ 'meson setup build --buildtype=minsize --wrap-mode=nofallback && '
    call s:run(setup . (a:test ? 'meson test -C build --print-errorlogs -j1' : 'ninja -C build -j1'))
  elseif filereadable(root . '/build/build.ninja')
    call s:run(a:test ? 'ninja -C build -j1 test' : 'ninja -C build -j1')
  elseif filereadable(root . '/build.ninja')
    call s:run(a:test ? 'ninja -j1 test' : 'ninja -j1')
  else
    call s:run(a:test ? 'make -j1 test' : 'make -j1')
  endif
endfunction

function! s:tags() abort
  let output = system('cd ' . shellescape(s:root()) .
        \ ' && ctags -R --languages=C,C++ --exclude=build --exclude=.git .')
  if v:shell_error
    echoerr output
  else
    echom 'Project tags updated'
  endif
endfunction

function! s:format() abort
  if index(['c', 'cpp'], &l:filetype) < 0
    echoerr 'CFormat requires a C or C++ buffer.'
    return
  endif
  let config = s:root() . '/uncrustify.cfg'
  if !filereadable(config)
    let config = '/etc/uncrustify.cfg'
  endif
  let text = system('uncrustify -q -c ' . shellescape(config) . ' -l ' .
        \ (&l:filetype ==# 'cpp' ? 'CPP' : 'C'), join(getline(1, '$'), "\n") . "\n")
  if v:shell_error
    echoerr text
    return
  endif
  let lines = split(text, "\n", 1)
  if !empty(lines) && lines[-1] ==# ''
    call remove(lines, -1)
  endif
  if empty(lines)
    let lines = ['']
  endif
  call setline(1, lines)
  if line('$') > len(lines)
    silent! undojoin
    execute (len(lines) + 1) . ',$delete _'
  endif
endfunction

function! s:debug(arguments) abort
  if !has('terminal') || !has('job') || !has('channel')
    echoerr 'This Vim needs +terminal, +job and +channel for GDB.'
    return
  endif
  packadd termdebug
  execute 'Termdebug ' . a:arguments
endfunction

function! s:git(line1, count, range, bang, mods, args) abort
  packadd fugitive
  call FugitiveDetect(expand('%:p'))
  execute fugitive#Command(a:line1, a:count, a:range, a:bang, a:mods, a:args)
endfunction

function! s:git_complete(arg, line, pos) abort
  packadd fugitive
  call FugitiveDetect(expand('%:p'))
  return fugitive#Complete(a:arg, a:line, a:pos)
endfunction

if !exists('g:loaded_ale')
  command! -bar ALELint packadd ale | call ale#Queue(0, 'lint_file')
endif
if !exists('g:loaded_tagbar')
  command! -nargs=? TagbarToggle packadd tagbar | call tagbar#ToggleWindow(<f-args>)
endif
if !exists('g:loaded_fugitive')
  command! -bang -nargs=? -range=-1 -complete=customlist,<SID>git_complete Git
        \ call <SID>git(<line1>, <count>, <range>, <bang>0, <q-mods>, <q-args>)
  if exists(':G') != 2
    command! -bang -nargs=? -range=-1 -complete=customlist,<SID>git_complete G
          \ call <SID>git(<line1>, <count>, <range>, <bang>0, <q-mods>, <q-args>)
  endif
endif

command! CBuild call <SID>build(0)
command! CTest call <SID>build(1)
command! CTags call <SID>tags()
command! CCheck ALELint
command! CFormat call <SID>format()
command! -nargs=* -complete=file CDebug call <SID>debug(<q-args>)
command! COutline TagbarToggle
command! Files execute 'Lexplore' fnameescape(<SID>root())
command! -nargs=* -complete=shellcmd CTerminal execute 'terminal ' . <q-args>
nnoremap <silent> <F4> :Files<CR>
nnoremap <silent> <F5> :CBuild<CR>
nnoremap <silent> <F6> :CCheck<CR>
nnoremap <silent> <F8> :COutline<CR>
nnoremap <silent> ]q :cnext<CR>
nnoremap <silent> [q :cprevious<CR>
