#include "Vcpu15_boot_linux_smp_tb.h"
#include "Vcpu15_boot_linux_smp_tb___024root.h"
#include "verilated_save.h"
#include <memory>
#include <iostream>
int main(int argc, char** argv) {
  if (argc!=3) return 2;
  auto context=std::make_unique<VerilatedContext>();
  auto top=std::make_unique<Vcpu15_boot_linux_smp_tb>(context.get());
  VerilatedRestore stream;
  stream.open(argv[1]);
  if (!stream.isOpen()) return 3;
  std::string id;
  uint64_t cycle=0;
  stream >> id;
  if (id!=argv[2]) return 4;
  stream >> cycle >> context.get() >> *top;
  stream.close();
  if (top->clk!=0 || context->gotFinish()) return 5;
  const auto& r=*top->rootp;
#define FIELD(field) r.cpu15_boot_linux_smp_tb__DOT__##field
#define PAIR(field) FIELD(field##__BRA__0__KET__) << '/' << FIELD(field##__BRA__1__KET__)
#define HART_CSR(h) FIELD(dut__DOT__cores_i__DOT__harts__BRA__##h##__KET____DOT__cpu__DOT__impl__DOT__service__DOT__csr__DOT__architectural_csr__DOT__q)
  constexpr unsigned pmp_entries = 16;
  constexpr unsigned satp_mode_bit = 60 + 5*64 + 8 + pmp_entries*(8+54);
  constexpr unsigned privilege_bit = 2344;
  auto slice = [](const auto& state, unsigned bit, unsigned mask) {
    return (state[bit/32] >> (bit%32)) & mask;
  };
  std::cout << "priv=" << slice(HART_CSR(0),privilege_bit,3) << '/' << slice(HART_CSR(1),privilege_bit,3)
            << " satp_mode=" << slice(HART_CSR(0),satp_mode_bit,15) << '/' << slice(HART_CSR(1),satp_mode_bit,15) << ' ';
  if (FIELD(pcs__BRA__0__KET__) == 0x8000fbceULL) {
#define BACKEND0(name) FIELD(dut__DOT__cores_i__DOT__harts__BRA__0__KET____DOT__cpu__DOT__impl__DOT__backend__DOT__##name)
    const unsigned preg = BACKEND0(integer_commit_q__BRA__10__KET__);
    if (preg < 48) {
      const auto value = BACKEND0(integer_data_q)[preg];
      if (value <= 6) std::cout << "hsm0_last_wait_state=" << value << ' ';
      const unsigned state_preg = BACKEND0(integer_commit_q__BRA__9__KET__);
      // In the pinned firmware's wait loop s1 is &hdata->state. Only
      // inspect this bounded firmware-private low DRAM word, never a dump.
      if (state_preg < 48) {
        const uint64_t ptr = BACKEND0(integer_data_q)[state_preg];
        if ((ptr & 7) == 0 && ptr >= 0x80020000ULL && ptr < 0x80200000ULL) {
          uint64_t dram_state = 0;
          for (unsigned j=0;j<8;++j) dram_state |= uint64_t(FIELD(memory)[ptr-0x80000000ULL+j]) << (8*j);
          if (dram_state <= 6)
            std::cout << "hsm0_dram_state=" << dram_state << ' ';
        }
      }
    }
  }
  std::cout << "cycle=" << cycle << " architectural_cycles=" << FIELD(cycles)
            << " retired=" << PAIR(events) << " supervisor=" << PAIR(supervisor)
            << " traps=" << PAIR(traps) << " user=" << PAIR(user_events)
            << " linux_banner=" << int(FIELD(linux_seen)) << " linux_init=" << int(FIELD(init_seen))
            << " userspace_sv39=" << int(FIELD(user_sv39))
            << " msip=" << int(FIELD(dut__DOT__cores_i__DOT__fabric__DOT__msip_o))
            << " mtime=" << FIELD(dut__DOT__time_i__DOT__timer_device__DOT__time_o)
            << " last_pc=" << std::hex << PAIR(pcs) << '\n';
}
