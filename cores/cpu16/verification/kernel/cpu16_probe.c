// SPDX-License-Identifier: GPL-2.0-only
// Built into a disposable Linux test kernel. No userspace, ELF loader,
// application code, scheduler boot or signal return is required.
#include <linux/init.h>
#include <linux/sched.h>
#include <linux/sched/task_stack.h>
#include <asm/vector.h>
#include <asm/csr.h>

void cpu16_probe(void);
extern void cpu16_exception(void);

static struct task_struct tasks[2];
static unsigned char stacks[2][THREAD_SIZE] __aligned(16);
unsigned long cpu16_images[2][128] __aligned(64);

// This vector is installed only for the self-test. Return the real saved
// status and cause to the event site in t2 and t1. The synchronous sites
// are all 32 bits long. WFI resumes at the already advanced PC.
asm(".pushsection .text\n"
    ".balign 4\n"
    ".global cpu16_exception\n"
    "cpu16_exception:\n"
    "csrr t2, sstatus\n"
    "csrr t1, scause\n"
    "bltz t1, 1f\n"
    "csrr t0, sepc\n"
    "addi t0, t0, 4\n"
    "csrw sepc, t0\n"
    "1: sret\n"
    ".popsection\n");

#define EVENT(instruction) asm volatile (".option push\n.option norvc\n" instruction \
    "\n.option pop" : "=r"(cause), "=r"(status) : : "t0", "memory")

static __always_inline void require_probe(bool ok, unsigned long error)
{
	if (!ok) {
		csr_write(CSR_SSCRATCH, error);
		for (;;)
			cpu_relax();
	}
}

static void __init init_owner(int id)
{
	struct task_struct *p = &tasks[id];
	struct __riscv_v_ext_state *s = &p->thread.vstate;
	unsigned long x = id ? 0xa8e17bf29132ad56UL : 0x1234231a1f539f75UL;
	int i;

	p->stack = stacks[id];
	s->datap = cpu16_images[id];
	for (i = 0; i < 128; i++)
		cpu16_images[id][i] = x ^ (0x0182404102030507UL * i);
	s->vlenb = 32;
	s->vl = id ? 13 : 6;
	s->vtype = id ? 8 : 16;
	s->vstart = id ? 5 : 3;
	s->vcsr = id ? 2 : 5;
	task_pt_regs(p)->status = SR_VS_CLEAN;
}

noinline void __init cpu16_probe(void)
{
	unsigned int i;

	csr_write(CSR_STVEC, (unsigned long)cpu16_exception);
	csr_write(CSR_SIE, 32);
	require_probe(!riscv_v_setup_vsize() && riscv_v_vsize == 1024, 0xe01);
	init_owner(0);
	init_owner(1);
	for (i = 0; i < 18; i++) {
		unsigned int id = i & 1;
		struct task_struct *p = &tasks[id], *next = &tasks[id ^ 1];
		struct pt_regs *regs = task_pt_regs(p);
		struct __riscv_v_ext_state *s = &p->thread.vstate;
		register unsigned long cause asm("t1");
		register unsigned long status asm("t2");
		unsigned long vs = i < 6 ? SR_VS_DIRTY : i < 12 ? SR_VS_CLEAN : SR_VS_OFF;
		unsigned int event = i % 3;

		csr_write(CSR_SSCRATCH, 0x100 + i);
		require_probe(!(csr_read(CSR_SSTATUS) & SR_VS), 0xe02);
		if (i)
			require_probe(!!test_tsk_thread_flag(p, TIF_RISCV_V_DEFER_RESTORE) ==
				      riscv_v_vstate_query(regs), 0xe03);
		clear_tsk_thread_flag(p, TIF_RISCV_V_DEFER_RESTORE);
		// Exercise Linux's VS-Off no-op before explicitly reactivating
		// the saved image for the next controlled supervisor visit.
		if (!riscv_v_vstate_query(regs)) {
			riscv_v_vstate_restore(s, regs);
			require_probe(!(csr_read(CSR_SSTATUS) & SR_VS), 0xe04);
			riscv_v_vstate_on(regs);
		}
		riscv_v_vstate_restore(s, regs);
		require_probe((regs->status & SR_VS) == SR_VS_CLEAN, 0xe05);
		riscv_v_enable();
		csr_write(CSR_SSCRATCH, 0x200 + i);
		require_probe(csr_read(CSR_VSTART) == (id ? 5 : 3), 0xe06);
		if (vs == SR_VS_DIRTY) {
			asm volatile (".option push\n.option arch, +v\nvadd.vi v8,v8,1\n.option pop" ::: "memory");
			require_probe(!csr_read(CSR_VSTART), 0xe07);
			csr_write(CSR_VSTART, id ? 5 : 3);
		}
		csr_clear(CSR_SSTATUS, SR_VS);
		csr_set(CSR_SSTATUS, vs);
		if (event == 0) {
			csr_set(CSR_SSTATUS, 2);
			EVENT("wfi");
			csr_clear(CSR_SSTATUS, 2);
		} else if (event == 2) {
			EVENT("ecall");
		} else if (vs == SR_VS_OFF) {
			EVENT("csrr t0, 0x008");
		} else {
			EVENT("ebreak");
		}
		regs->status = status;
		require_probe((status & SR_VS) == vs, 0xe08);
		require_probe(cause == (event == 0 ? (1UL << 63) + 5 :
					event == 2 ? 9 : vs ? 3 : 2), 0xe09);
		riscv_v_disable();
		__switch_to_vector(p, next);
		require_probe((regs->status & SR_VS) == (vs ? SR_VS_CLEAN : 0), 0xe0a);
		require_probe(!(csr_read(CSR_SSTATUS) & SR_VS), 0xe0b);
		csr_write(CSR_SSCRATCH, 0x300 + i);
	}
	csr_write(CSR_SSCRATCH, 0x900);
	for (;;)
		cpu_relax();
}
