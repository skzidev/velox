.section .text
.arm
.balign 4
.global _velox_task_switch

_velox_task_switch:
    mov r12, r0
    stmia r12!, {r0-r3, r4-r11, lr}
    str sp, [r12]

    mov r12, r1
    ldr sp, [r12, #52]
    ldmia r12!, {r0-r3, r4-r11, lr}
    bx lr

.global _velox_task_trampoline

_velox_task_trampoline:
    blx r0
    @ TODO add task exit handler instead of spinwaiting
    b .
