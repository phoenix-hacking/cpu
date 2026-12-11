.section .text
.global _start
.option norvc
_start:
    li s0, 0
    jal ra, pin_and_check
    li a0, 0x111               # CLONE_VM | SIGCHLD; child gets its own stack.
    lla a1, child_stack_top
    li a2,0
    li a3,0
    li a4,0
    li a7,220
    ecall
    bltz a0, fail
    beqz a0, child
    jal ra, contribute
    lla t0, done
1:  lw t1, 0(t0)
    beqz t1, 1b
    fence r, rw
    li t2, 1
    bne t1,t2,fail
    lla t0, total
    lw t1,0(t0)
    li t2,1024
    bne t1,t2,fail
    lla a1, ok
    lla a2, bad
    sub a2,a2,a1
    j report
child:
    li s0, 1
    jal ra, pin_and_check
    jal ra, contribute
    lla t0, done
    fence rw,w
    li t1, 1
    sw t1,0(t0)
    li a0,0
    li a7,93
    ecall
    j fail
pin_and_check:
    addi sp,sp,-32
    li t0,1
    sll t0,t0,s0
    sd t0,0(sp)
    li a0,0
    li a1,8
    mv a2,sp
    li a7,122                 # sched_setaffinity(0, 8, &mask).
    ecall
    bnez a0,fail
    addi a0,sp,8
    li a1,0
    li a2,0
    li a7,168                 # getcpu(&observed, NULL, NULL).
    ecall
    bnez a0,fail
    lwu t0,8(sp)
    bne t0,s0,fail
    addi sp,sp,32
    ret
contribute:
    lla t0,total
    li t1,512
    li t2,1
2:  amoadd.w.aqrl zero,t2,(t0)
    addi t1,t1,-1
    bnez t1,2b
    ret
fail:
    lla a1,bad
    lla a2,end
    sub a2,a2,a1
report:
    li a0,1
    li a7,64
    ecall
3:  j 3b
ok:  .ascii "CPU15_LINUX_SMP_SHARED_OK\n"
bad: .ascii "CPU15_LINUX_SMP_SHARED_FAIL\n"
end:
.section .bss
.align 4
total: .space 4
done: .space 4
.align 4
child_stack: .space 8192
child_stack_top:
