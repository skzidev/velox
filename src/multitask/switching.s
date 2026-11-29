.section .text
.arm
.balign 4
.global _velox_task_switch
_velox_task_switch:
    mov r12, r0
    stmia r12!, {r0-r11, lr, d8-d15}
    str sp, [r12]

    mov r12, r1
    ldr sp, [r12, #52]
    ldmia r12!, {r0-r11, lr, d8-d15}
    bx lr

.global _velox_task_exit

.equ CTX_ROOT_CTX, 128
.equ CTX_STATE, 132
.equ FIBER_FINISHED, 2

_velox_task_exit:
    ldr r0, =velox_current_ctx
    ldr r0, [r0]
    ldr r1, [r0, #CTX_ROOT_CTX]
    mov r2, #FIBER_FINISHED
    str r2, [r0, #CTX_STATE]
    b _velox_task_switch

.global _velox_task_trampoline

_velox_task_trampoline:
    blx r0
    b _velox_task_exit
