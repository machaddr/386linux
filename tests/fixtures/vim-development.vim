" Exercise the installed editor under its system vimrc in the booted guest.
let s:directory = $VIM_PROBE_DIR
execute 'cd' fnameescape(s:directory)
" The normal commands exist before their optional packages load.
call assert_equal('', &filetype)
for command in ['ALELint', 'TagbarToggle', 'Git', 'Commentary', 'CBuild', 'CDebug', 'Explore', 'Files']
  call assert_equal(2, exists(':' . command), command . ' is available in an empty session')
endfor
let scripts = execute('scriptnames')
for extension in ['ale', 'tagbar', 'fugitive']
  call assert_notmatch('/' . extension . '/plugin/', scripts, extension . ' loads on demand')
endfor
for extension in ['mucomplete', 'commentary', 'surround', 'netrw']
  call assert_match('/' . extension . '/plugin/', scripts, extension . ' is ready for editing')
endfor
call assert_true(has('terminal') && has('job') && has('channel'))
let terminal = term_start(['/bin/sh', '-c', 'printf terminal-386'],
      \ {'hidden': 1, 'term_rows': 4, 'term_cols': 80})
let attempts = 0
while term_getstatus(terminal) =~# 'running' && attempts < 100
  call term_wait(terminal, 100)
  let attempts += 1
endwhile
call term_wait(terminal, 200)
call assert_equal(0, get(job_info(term_getjob(terminal)), 'exitval', -1))
call assert_match('terminal-386', term_getline(terminal, 1))
execute 'bwipeout!' terminal
call writefile(['plain text'], 'notes.txt')
edit notes.txt
call assert_equal(2, exists(':ALELint'))
call assert_equal(2, exists(':Git'))
call writefile(['#define LIMIT 386', 'int main(void) {', '  // device', '  puts("green");', '}'], 'sample.c')
edit sample.c

function! s:group(row, col) abort
  return synIDattr(synIDtrans(synID(a:row, a:col, 1)), 'name')
endfunction

call assert_equal('phosphor386', g:colors_name)
call assert_equal('c', &filetype)
call assert_equal('PreProc', s:group(1, 2))
call assert_equal('Type', s:group(2, 1))
call assert_equal('Function', s:group(2, 5))
call assert_equal('Comment', s:group(3, 3))
call assert_equal('String', s:group(4, 9))
call assert_true(&cindent && &expandtab && &shiftwidth == 4)
call assert_equal('(:),{:},[:]', &matchpairs)

call append(1, 'static int count;')
write
call assert_equal('static int count;', readfile('sample.c')[1])
call writefile(['main' . "\t" . 'sample.c' . "\t" . '3'], 'tags')
enew
tag main
call assert_equal(3, line('.'))

call writefile(['class Board {};', 'auto boot() -> int { return 0; }'], 'sample.cpp')
edit sample.cpp
call assert_equal('cpp', &filetype)
call assert_equal('Type', s:group(1, 1))
call assert_equal('Function', s:group(2, 6))
call assert_equal('Statement', s:group(2, 22))

" Use a tiny make recipe with GCC diagnostics so even a 16 MiB machine can
" exercise Vim, GNU make and quickfix together without launching a compiler.
call writefile(['all:', "\t@echo 'sample.c:2:4: warning: first'", "\t@echo 'sample.cpp:1:7: warning: next'"], 'Makefile')
silent make!
silent cfirst
call assert_equal(['sample.c', 2, 4], [expand('%:t'), line('.'), col('.')])
silent cnext
call assert_equal(['sample.cpp', 1, 7], [expand('%:t'), line('.'), col('.')])
silent CBuild
call assert_equal(2, len(filter(getqflist(), 'v:val.valid')))
call writefile(['int main(){return 0;}'], 'format.cpp')
edit format.cpp
CFormat
call assert_match('return 0', join(getline(1, '$'), ' '))
call assert_equal(0, v:shell_error)
Files
call assert_equal('netrw', &filetype, 'file explorer opens its sidebar')
call assert_match('sample.cpp', join(getline(1, '$'), "\n"))
Files
if !empty(v:errors)
  call writefile(v:errors, 'errors')
  cquit
endif
qa!
