.section .text
.arm
.balign 4

.global _velox_task_switch

_velox_task_switch:
    @ r0 = outgoing CPU context
    @ r1 = incoming CPU context
    mov r12, r0
    stmia r12!, {r0-r11, lr}
    str sp, [r12], #4
    vmrs r3, fpscr
    str r3, [r12], #4
    add r12, r12, #4
    vstm r12!, {d8-d15}

    mov r12, r1
    ldr r0, [r12, #56]
    vmsr fpscr, r0
    ldmia r12!, {r0-r11, lr}
    ldr sp, [r12], #4
    add r12, r12, #8
    vldm r12!, {d8-d15}
    bx lr

.global _velox_task_exit

.equ CTX_ROOT_CTX, 128
.equ CTX_STATE, 132
.equ FIBER_FINISHED, 3

_velox_task_exit:
    ldr r0, =velox_current_ctx
    ldr r0, [r0]
    ldr r1, [r0, #CTX_ROOT_CTX]
    mov r2, #FIBER_FINISHED
    str r2, [r0, #CTX_STATE]
    b _velox_task_switch

.global _velox_task_trampoline

_velox_task_trampoline:
    @ r0 = TaskStart ptr
    ldr r12, [r0]
    blx r12
    b _velox_task_exit
