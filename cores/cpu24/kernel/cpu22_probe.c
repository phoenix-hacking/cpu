// SPDX-License-Identifier: GPL-2.0-only
/* Early SMP qualification, before scheduling or user tasks. */
#include <linux/init.h>
#include <linux/sched.h>
#include <linux/mm.h>
#include <asm/pgtable.h>
#include <asm/csr.h>
#include <linux/libfdt.h>
#include <asm/tlbflush.h>
/* Dedicated scratch windows. Each maps the first 2 MiB of a physical node.
 * The probe reserves a disjoint 4 KiB slot per hart and policy. */
#define WINDOW 0xffffffd000000000UL
static pmd_t scratch_pmd[PTRS_PER_PMD] __aligned(PAGE_SIZE);
static unsigned int nodes[8];
static unsigned long bases[4];

static void __init discover(void)
{
	const void *dt = dtb_early_va;
	const fdt32_t *p, *end, *reg = NULL;
	const char *names;
	unsigned int size = 0, cpus = 0, memory = 0, distance = 0;
	unsigned long entry;

	if (fdt_check_header(dt))
		goto fail;
	p = dt + fdt_off_dt_struct(dt);
	end = p + fdt_size_dt_struct(dt) / 4;
	names = dt + fdt_off_dt_strings(dt);

	/* Walk the pinned, trusted boot tree once. In this firmware ABI
	 * a node's reg precedes its numa-node-id. */
	while (p < end) {
		unsigned int token = fdt32_to_cpu(*p++);
		const char *key;
		const fdt32_t *value;
		unsigned int len, offset, d;

		if (token == FDT_END)
			break;
		if (token == FDT_BEGIN_NODE) {
			reg = NULL;
			while (p < end && (fdt32_to_cpu(*p++) & 255))
				;
			continue;
		}
		if (token == FDT_END_NODE || token == FDT_NOP) {
			if (token == FDT_END_NODE)
				reg = NULL;
			continue;
		}
		if (token != FDT_PROP || end - p < 2)
			goto fail;
		len = fdt32_to_cpu(*p++);
		offset = fdt32_to_cpu(*p++);
		if (offset >= fdt_size_dt_strings(dt) || len > 4 * (end - p))
			goto fail;
		key = names + offset;
		value = p;
		p += (len + 3) / 4;
		if (key[0] == 'r' && !strcmp(key, "reg")) {
			reg = value;
			size = len;
			continue;
		}
		if (key[0] == 'd' && !strcmp(key, "distance-matrix")) {
			if (distance || len != 16 * 12)
				goto fail;
			for (int i = 0; i < 16; ++i) {
				if (fdt32_to_cpu(value[3*i]) != i/4 ||
				    fdt32_to_cpu(value[3*i+1]) != i%4 ||
				    fdt32_to_cpu(value[3*i+2]) != (i/4 == i%4 ? 10 : 20))
					goto fail;
			}
			distance = 1;
			continue;
		}
		if (key[0] != 'n' || strcmp(key, "numa-node-id"))
			continue;
		if (len != 4 || !reg)
			goto fail;
		d = fdt32_to_cpu(*value);
		if (d >= 4)
			goto fail;
		if (size == 4) {
			unsigned int h = fdt32_to_cpu(*reg);
			if (h >= 8 || d != h / 2 || (cpus & (1U << h)))
				goto fail;
			nodes[h] = d;
			cpus |= 1U << h;
		} else if (size == 16) {
			unsigned long base = fdt32_to_cpu(reg[1]);
			if (base != 0x80000000UL + d * 0x400000UL ||
			    fdt32_to_cpu(reg[3]) != 0x400000 || memory & (1U << d))
				goto fail;
			bases[d] = base;
			memory |= 1U << d;
		} else {
			goto fail;
		}
	}
	if (cpus != 255 || memory != 15 || !distance)
		goto fail;
	for (int i = 0; i < 4; ++i)
		scratch_pmd[i] = __pmd((bases[i] >> 2) | 0xc7);
	entry = (((unsigned long)scratch_pmd - 0xffffffff80000000UL + 0x80200000UL) >> 2) | 1;
	early_pg_dir[pgd_index(WINDOW)] = __pgd(entry);
	swapper_pg_dir[pgd_index(WINDOW)] = __pgd(entry);
	local_flush_tlb_all();
	return;
fail:
	csr_write(CSR_SSCRATCH, 0xe22);
	for (;;)
		asm volatile("wfi" ::: "memory");
}

static noinline void placement(unsigned long h)
{
	unsigned long *first = NULL;
	for (unsigned int policy = 0; policy < 3; ++policy) {
		unsigned int n = policy == 0 ? nodes[h] :
				 policy == 1 ? (nodes[h] + 1) % 4 : h % 4;
		unsigned long *p = (void *)(WINDOW + n * 0x200000UL +
					    0x100000UL + (8 * policy + h) * 4096);
		unsigned long val = 0x2200 + 8 * policy + h;
		if (!policy)
			first = p;
		WRITE_ONCE(*p, val);
		asm volatile("fence rw,rw" ::: "memory");
		if (READ_ONCE(*p) != val || READ_ONCE(*first) != 0x2200 + h)
			csr_write(CSR_SSCRATCH, 0xe23);
	}
}

void cpu22_primary(void);
void cpu22_secondary(void);
extern void *__cpu_spinwait_stack_pointer[], *__cpu_spinwait_task_pointer[];
extern unsigned long boot_cpu_hartid;
static struct task_struct workers[8];
static unsigned char stacks[8][THREAD_SIZE] __aligned(THREAD_SIZE);
static unsigned int seeds[4] __aligned(64) = {3, 5, 7, 9};
unsigned int cpu22_output[8][4] __aligned(64);
unsigned int cpu22_arrived __aligned(64);
static unsigned long release_group __aligned(64);

static __always_inline __noreturn void visit(unsigned long id, unsigned long leader)
{
	unsigned long n, one = 1;
	unsigned int old;

	placement(id);
	csr_set(CSR_SSTATUS, SR_VS);
	asm volatile (".option push\n.option arch, +v\n"
		      "vsetivli %0,4,e32,m1,tu,mu\n"
		      "vle32.v v8,(%1)\n"
		      "vadd.vx v8,v8,%3\n"
		      "vse32.v v8,(%2)\n.option pop"
		      : "=&r" (n) : "r"(seeds), "r"(cpu22_output[id]), "r"(id) : "memory");
	csr_clear(CSR_SSTATUS, SR_VS);
	if (n != 4 || id >= 8)
		csr_write(CSR_SSCRATCH, 0xe18);
	asm volatile ("amoadd.w.aqrl %0,%2,(%1)" : "=r"(old) : "r"(&cpu22_arrived), "r"(one) : "memory");
	if (old >= 8)
		csr_write(CSR_SSCRATCH, 0xe19);
	if (id == leader) {
		while (smp_load_acquire(&cpu22_arrived) != 8)
			cpu_relax();
		for (int i = 0; i < 8; ++i)
			for (int j = 0; j < 4; ++j)
				if (READ_ONCE(cpu22_output[i][j]) != 3 + 2*j + i)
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

noinline __noreturn void cpu22_secondary(void)
{
	visit(current->pid, READ_ONCE(boot_cpu_hartid));
}

noinline __noreturn void __init cpu22_primary(void)
{
	unsigned long hart = READ_ONCE(boot_cpu_hartid);

	discover();
	swapper_pg_dir[pgd_index((unsigned long)cpu22_primary)] =
		early_pg_dir[pgd_index((unsigned long)cpu22_primary)];
	for (int i = 0; i < 8; ++i) {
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
