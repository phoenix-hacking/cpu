/* SPDX-License-Identifier: BSD-2-Clause */
#include <sbi/sbi_platform.h>
#include <sbi/sbi_scratch.h>
#include <sbi_utils/fdt/fdt_fixup.h>
#include <sbi_utils/ipi/aclint_mswi.h>
#include <sbi_utils/irqchip/plic.h>
#include <sbi_utils/serial/uart8250.h>
#include <sbi_utils/timer/aclint_mtimer.h>

/* Fixed CPU15 educational board map, paired with cpu_boot-boot.dts. */
static struct plic_data cpu_boot_plic = {
	.addr = 0x0c000000,
	.size = 0x00400000,
	.num_src = 31,
	.context_map = { [0] = { 0, 1 }, [1] = { 2, 3 } },
};
static struct aclint_mswi_data cpu_boot_mswi = {
	.addr = 0x02000000,
	.size = ACLINT_MSWI_SIZE,
	.first_hartid = 0,
	.hart_count = 2,
};
static struct aclint_mtimer_data cpu_boot_mtimer = {
	.mtime_freq = 100000000,
	.mtime_addr = 0x0200bff8,
	.mtime_size = ACLINT_DEFAULT_MTIME_SIZE,
	.mtimecmp_addr = 0x02004000,
	.mtimecmp_size = ACLINT_DEFAULT_MTIMECMP_SIZE,
	.first_hartid = 0,
	.hart_count = 2,
	.has_64bit_mmio = true,
};
static int cpu_boot_early_init(bool cold_boot)
{
	return cold_boot ? uart8250_init(0x10000000, 1843200, 115200, 0, 1, 0) : 0;
}
static int cpu_boot_final_init(bool cold_boot)
{
	if (cold_boot) {
		void *fdt = (void *)sbi_scratch_thishart_ptr()->next_arg1;
		/* Hide machine PLIC contexts from the S-mode OS. The DTS already
		 * reserves the entire lower 2 MiB for the resident firmware. */
		fdt_plic_fixup(fdt);
	}
	return 0;
}
static int cpu_boot_irqchip_init(void) { return plic_cold_irqchip_init(&cpu_boot_plic); }
static int cpu_boot_ipi_init(void) { return aclint_mswi_cold_init(&cpu_boot_mswi); }
static int cpu_boot_timer_init(void) { return aclint_mtimer_cold_init(&cpu_boot_mtimer, NULL); }
const struct sbi_platform_operations cpu_boot_ops = {
	.early_init = cpu_boot_early_init,
	.final_init = cpu_boot_final_init,
	.irqchip_init = cpu_boot_irqchip_init,
	.ipi_init = cpu_boot_ipi_init,
	.timer_init = cpu_boot_timer_init,
};
const struct sbi_platform platform = {
	.opensbi_version = OPENSBI_VERSION,
	.platform_version = SBI_PLATFORM_VERSION(1, 0),
	.name = "CPU verification 2-hart boot",
	.features = SBI_PLATFORM_DEFAULT_FEATURES,
	.hart_count = 2,
	.hart_stack_size = SBI_PLATFORM_DEFAULT_HART_STACK_SIZE,
	.heap_size = SBI_PLATFORM_DEFAULT_HEAP_SIZE(2),
	.platform_ops_addr = (unsigned long)&cpu_boot_ops,
};
