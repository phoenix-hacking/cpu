#include "Vcpu15_boot_linux_smp_tb.h"
#include "verilated.h"
#include "verilated_save.h"
#include <cstdint>
#include <filesystem>
#include <iostream>
#include <memory>
#include <stdexcept>
#include <string>

int main(int argc, char** argv) try {
    auto context = std::make_unique<VerilatedContext>();
    context->commandArgs(argc, argv);
    std::string checkpoint, identity;
    uint64_t budget = 1000000, cycle = 0;
    bool resume = false;
    for (int i = 1; i < argc; ++i) {
        const std::string a{argv[i]};
        const auto mark = a.find('=');
        if (a.rfind("+CHECKPOINT=",0)==0) checkpoint=a.substr(mark+1);
        if (a.rfind("+INPUT_SHA256=",0)==0) identity=a.substr(mark+1);
        if (a.rfind("+SEGMENT_CYCLES=",0)==0) budget=std::stoull(a.substr(mark+1));
        if (a=="+RESUME") resume=true;
    }
    if (checkpoint.empty() || identity.size()!=64 || budget==0)
        throw std::runtime_error("checkpoint, exact input hash and positive segment budget required");
    if (!resume && std::filesystem::exists(checkpoint))
        throw std::runtime_error("checkpoint exists; choose another path or explicitly resume");
    auto top = std::make_unique<Vcpu15_boot_linux_smp_tb>(context.get());
    if (resume) {
        VerilatedRestore stream;
        stream.open(checkpoint);
        if (!stream.isOpen()) throw std::runtime_error("cannot read checkpoint");
        std::string stored_id;
        stream >> stored_id;
        if (stored_id != identity) throw std::runtime_error("checkpoint input identity differs");
        stream >> cycle >> context.get() >> *top;
        stream.close();
        if (top->clk!=0 || context->gotFinish())
            throw std::runtime_error("invalid resume boundary");
        std::cout << "CPU15_RESTORED cycles=" << cycle << std::endl;
    } else {
        top->clk=0;
        top->rst_n=0;
        top->eval();
    }
    for (uint64_t i=0; i<budget; ++i) {
        top->rst_n=cycle>=5;
        top->clk=1; context->timeInc(5000); top->eval();
        if (context->gotFinish()) {top->final(); return 0;}
        top->clk=0; context->timeInc(5000); top->eval();
        ++cycle;
        if (context->gotFinish()) {top->final(); return 0;}
    }
    const std::string pending=checkpoint+".pending";
    VerilatedSave stream;
    stream.open(pending);
    if (!stream.isOpen()) throw std::runtime_error("cannot write new checkpoint");
    stream << identity << cycle << context.get() << *top;
    stream.close();
    std::filesystem::rename(pending,checkpoint);
    std::cout << "CPU15_CHECKPOINT cycles=" << cycle << std::endl;
    return 75;
} catch (const std::exception& error) {
    std::cerr << error.what() << std::endl;
    return 1;
}
