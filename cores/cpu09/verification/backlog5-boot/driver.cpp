#include "Vbacklog5_boot_tb.h"
#include "verilated.h"
#include "verilated_save.h"
#include <memory>
#include <string>
#include <cstdio>
#include <cstdlib>
int main(int argc,char**argv){
 auto ctx=std::make_unique<VerilatedContext>();ctx->commandArgs(argc,argv);
 auto top=std::make_unique<Vbacklog5_boot_tb>(ctx.get());
 std::string checkpoint;uint64_t segment=0,elapsed=0;
 bool resume=false;
 for(int n=1;n<argc;n++){
  std::string s=argv[n];
  if(s.rfind("+CHECKPOINT=",0)==0)checkpoint=s.substr(12);
  if(s.rfind("+SEGMENT_CYCLES=",0)==0)segment=std::strtoull(s.c_str()+16,nullptr,10);
  if(s=="+RESUME")resume=true;
 }
 if(resume){VerilatedRestore f;f.open(checkpoint.c_str());f>>elapsed;f>>*top;f.close();}
 else {top->clk=0;top->rst_n=0;top->eval();for(int n=0;n<5;n++){top->clk=1;top->eval();top->clk=0;top->eval();}top->rst_n=1;}
 uint64_t start=elapsed;
 while(!ctx->gotFinish()){
  top->clk=1;top->eval();ctx->timeInc(5);top->clk=0;top->eval();ctx->timeInc(5);elapsed++;
  if(segment&&elapsed-start>=segment&&!ctx->gotFinish()){
    if(checkpoint.empty())return 2;
    VerilatedSave f;f.open(checkpoint.c_str());f<<elapsed;f<<*top;f.close();
    std::printf("BOOT_CHECKPOINT cycles=%llu\n",(unsigned long long)elapsed);return 75;
  }
 }
 top->final();return 0;
}
