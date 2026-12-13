// SPDX-License-Identifier: GPL-2.0-only
/* Controlled early SMP test. The two harts run on distinct kernel stacks.
 * No scheduling or transition to a user task is required. */
#include <linux/init.h>
#include <linux/sched.h>
#include <linux/mm.h>
void cpu17_primary(void);
void cpu17_secondary(void);
#include <asm/pgtable.h>
#include <asm/csr.h>

extern void *__cpu_spinwait_stack_pointer[], *__cpu_spinwait_task_pointer[];
extern unsigned long boot_cpu_hartid;

static struct task_struct secondary;
static unsigned char stack[THREAD_SIZE] __aligned(THREAD_SIZE);
static unsigned long mailbox __aligned(64);
static unsigned long reply __aligned(64);
static unsigned long probe_complete __aligned(64);
static unsigned int input[2][4] __aligned(64) = {{3,5,7,9}, {31,33,35,37}};
unsigned int cpu17_output[2][4] __aligned(64);

static __always_inline void vector_visit(unsigned long id)
{
	unsigned long n;

	csr_set(CSR_SSTATUS, SR_VS);
	asm volatile (".option push\n.option arch, +v\n"
		      "vsetivli %0,4,e32,m1,tu,mu\n"
		      "vle32.v v8,(%1)\n"
		      "vadd.vi v8,v8,1\n"
		      "vse32.v v8,(%2)\n.option pop"
		      : "=&r" (n) : "r"(input[id]), "r"(cpu17_output[id]) : "memory");
	csr_clear(CSR_SSTATUS, SR_VS);
	if (n != 4)
		csr_write(CSR_SSCRATCH, 0xe17);
}

static __always_inline __noreturn void stop_here(unsigned long which)
{
	csr_write(CSR_SSCRATCH, which);
	for (;;)
		asm volatile ("wfi" ::: "memory");
}

noinline __noreturn void cpu17_secondary(void)
{
	unsigned long hart = READ_ONCE(boot_cpu_hartid) ^ 1;

	csr_write(CSR_SSCRATCH, 0x172);
	while (smp_load_acquire(&mailbox) != 0x631)
		cpu_relax();
	vector_visit(hart);
	smp_store_release(&reply, 0x432UL);
	while (smp_load_acquire(&probe_complete) != 0x745)
		cpu_relax();
	stop_here(0x17b);
}

noinline __noreturn void __init cpu17_primary(void)
{
	unsigned long hart = READ_ONCE(boot_cpu_hartid);
	unsigned long other = hart ^ 1;

	csr_write(CSR_SSCRATCH, 0x171);
	/* Before paging_init, install Linux's early kernel mapping for the
	 * normal secondary relocation in head.S. Boot variables are physical
	 * until that code switches to its kernel virtual stack. */
	swapper_pg_dir[pgd_index((unsigned long)cpu17_primary)] =
		early_pg_dir[pgd_index((unsigned long)cpu17_primary)];
	secondary.stack = stack;
	smp_wmb();
	WRITE_ONCE(__cpu_spinwait_stack_pointer[other], stack + THREAD_SIZE);
	WRITE_ONCE(__cpu_spinwait_task_pointer[other], &secondary);
	smp_store_release(&mailbox, 0x631UL);
	while (smp_load_acquire(&reply) != 0x432)
		cpu_relax();
	vector_visit(hart);
	smp_store_release(&probe_complete, 0x745UL);
	stop_here(0x17a);
}
