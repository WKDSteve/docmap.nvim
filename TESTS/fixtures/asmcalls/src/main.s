; Call edges, one of each shape.
%include "macros.inc"

.globl _start

%macro twice 0
    call setup
%endmacro

_start:
    call setup
    call puts_line wrt ..plt
    call rax
    call [table]
    call .local
    jmp finish
.local:
    ret

setup:
    bl helper
    ret

finish:
    ret
