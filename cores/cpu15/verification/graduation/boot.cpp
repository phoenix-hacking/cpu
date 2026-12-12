#include "Vcpu15_kernel_tb.h"
#include "verilated.h"
#include <memory>

int main(int argc, char **argv) {
    auto ctx = std::make_unique<VerilatedContext>();
    ctx->commandArgs(argc, argv);
    auto tb = std::make_unique<Vcpu15_kernel_tb>(ctx.get());
    tb->rst_n = 0;
    tb->clk = 0;
    tb->eval();
    for (uint64_t i = 0; !ctx->gotFinish(); ++i) {
        tb->rst_n = i >= 5;
        for (int clk : {1, 0}) {
            tb->clk = clk;
            ctx->timeInc(5000);
            tb->eval();
            if (ctx->gotFinish()) break;
        }
    }
    tb->final();
    return ctx->gotError() ? 1 : 0;
}
