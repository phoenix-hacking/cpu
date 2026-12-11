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
  std::cout << "cycle=" << cycle << " architectural_cycles=" << FIELD(cycles)
            << " retired=" << PAIR(events) << " supervisor=" << PAIR(supervisor)
            << " traps=" << PAIR(traps) << " user=" << PAIR(user_events)
            << " linux_banner=" << int(FIELD(linux_seen)) << " linux_init=" << int(FIELD(init_seen))
            << " userspace_sv39=" << int(FIELD(user_sv39))
            << " last_pc=" << std::hex << PAIR(pcs) << '\n';
}
