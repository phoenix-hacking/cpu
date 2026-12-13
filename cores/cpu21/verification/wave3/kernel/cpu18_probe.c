// SPDX-License-Identifier: GPL-2.0-only
/* Early SMP qualification, before scheduling or user tasks. */
#include <linux/init.h>
#include <linux/sched.h>
#include <linux/mm.h>
#include <asm/pgtable.h>
#include <asm/csr.h>
void cpu18_primary(void);
void cpu18_secondary(void);
extern void *__cpu_spinwait_stack_pointer[], *__cpu_spinwait_task_pointer[];
extern unsigned long boot_cpu_hartid;
static struct task_struct workers[16];
static unsigned char stacks[16][THREAD_SIZE] __aligned(THREAD_SIZE);
static unsigned int seeds[4] __aligned(64) = {3, 5, 7, 9};
unsigned int cpu18_output[16][4] __aligned(64);
unsigned int cpu18_arrived __aligned(64);
static unsigned long release_group __aligned(64);

static __always_inline __noreturn void visit(unsigned long id, unsigned long leader)
{
	unsigned long n, one = 1;
	unsigned int old;

	csr_set(CSR_SSTATUS, SR_VS);
	asm volatile (".option push\n.option arch, +v\n"
		      "vsetivli %0,4,e32,m1,tu,mu\n"
		      "vle32.v v8,(%1)\n"
		      "vadd.vx v8,v8,%3\n"
		      "vse32.v v8,(%2)\n.option pop"
		      : "=&r" (n) : "r"(seeds), "r"(cpu18_output[id]), "r"(id) : "memory");
	csr_clear(CSR_SSTATUS, SR_VS);
	if (n != 4 || id >= 16)
		csr_write(CSR_SSCRATCH, 0xe18);
	asm volatile ("amoadd.w.aqrl %0,%2,(%1)" : "=r"(old) : "r"(&cpu18_arrived), "r"(one) : "memory");
	if (old >= 16)
		csr_write(CSR_SSCRATCH, 0xe19);
	if (id == leader) {
		while (smp_load_acquire(&cpu18_arrived) != 16)
			cpu_relax();
		for (int i = 0; i < 16; ++i)
			for (int j = 0; j < 4; ++j)
				if (READ_ONCE(cpu18_output[i][j]) != 3 + 2*j + i)
					csr_write(CSR_SSCRATCH, 0xe1a);
		smp_store_release(&release_group, 0x761UL);
	} else {
		while (smp_load_acquire(&release_group) != 0x761UL)
			cpu_relax();
	}
	csr_write(CSR_SSCRATCH, 0x180 + id);
	for (;;)
		asm volatile ("wfi" ::: "memory");
}

noinline __noreturn void cpu18_secondary(void)
{
	visit(current->pid, READ_ONCE(boot_cpu_hartid));
}

noinline __noreturn void __init cpu18_primary(void)
{
	unsigned long hart = READ_ONCE(boot_cpu_hartid);

	swapper_pg_dir[pgd_index((unsigned long)cpu18_primary)] =
		early_pg_dir[pgd_index((unsigned long)cpu18_primary)];
	for (int i = 0; i < 16; ++i) {
		if (i == hart)
			continue;
		workers[i].stack = stacks[i];
		workers[i].pid = i;
		smp_wmb();
		WRITE_ONCE(__cpu_spinwait_stack_pointer[i], stacks[i] + THREAD_SIZE);
		WRITE_ONCE(__cpu_spinwait_task_pointer[i], &workers[i]);
	}
	visit(hart, hart);
}
