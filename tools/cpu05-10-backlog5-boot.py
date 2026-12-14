#!/usr/bin/env python3
"""Build and run the original CPU5-10 RTL on external OpenSBI/Linux workloads.

This runner cannot turn an early handoff or watchdog into OS qualification.
The guest workload and independent per-hart retirement observations must agree.
"""
from __future__ import annotations
import argparse, hashlib, json, os, re, shutil, subprocess, sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
COMMON = ROOT / 'verification/backlog5/boot'

def sha(path):
    return hashlib.sha256(Path(path).read_bytes()).hexdigest()

def board(cpu):
    header = '''`timescale 1ns/1ps
module backlog5_boot_board(
 input logic clk_i,rst_ni,
 output logic tx_valid_o,output logic[7:0] tx_data_o,
 output logic mem_req_valid_o,input logic mem_req_ready_i,output cpu05_pkg::mem_req_t mem_req_o,
 input logic mem_rsp_valid_i,output logic mem_rsp_ready_o,input cpu05_pkg::mem_rsp_t mem_rsp_i,
 output cpu05_pkg::retire_t retired[2][2],output cpu05_pkg::csr_state_t csr[2]
);
'''
    if cpu == 5:
        return header + '''
 cpu05_soc #(.RESET_PC(64'h1000),.L2_LINES(256)) core(
 .clk_i,.rst_ni,.external_irq_i(1'b0),.rx_valid_i(1'b0),.rx_data_i(8'b0),
 .tx_valid_o,.tx_data_o,.tx_ready_i(1'b1),
 .mem_req_valid_o,.mem_req_ready_i,.mem_req_o,.mem_rsp_valid_i,.mem_rsp_ready_o,.mem_rsp_i,
 .flush_i(1'b0),.retire_o(retired[0][0]),.csr_state_o(csr[0]));
 assign retired[0][1]='0;assign retired[1][0]='0;assign retired[1][1]='0;assign csr[1]='0;
endmodule
'''
    module = f'cpu{cpu:02}_' + ('core' if cpu == 6 else 'soc' if cpu == 7 else 'smp')
    params = ".RESET_PC0(64'h1000),.RESET_PC1(64'h1000)" if cpu == 7 else ".RESET_PC(64'h1000)"
    params += ',.L1_LINES(16),.L2_LINES(256)'
    ports = ".dual_issue_enable_i(2'b11),.prediction_enable_i(2'b11),.gshare_i(2'b11)," if cpu == 7 else ".hart_reset_i(2'b00),"
    if cpu >= 8: ports += ".prediction_enable_i(2'b11),.gshare_i(2'b11),.commit_ready_i(2'b11),"
    ports += '.retire_o(r0),' if cpu == 6 else '.retire0_o(r0),.retire1_o(r1),'
    body = '''
 import cpu05_pkg::*;
 logic[1:0][11:0] irq;
 logic[1:0] mtip,meip,seip;
 logic[63:0] ticks;
 retire_t r0[2],r1[2];
 logic cv,cr,sv,sr,iv,ir,jv,jr;
 mem_req_t cq,iq;mem_rsp_t cs,is_;
 always_comb begin
   irq='0;for(int h=0;h<2;h++)begin
     irq[h][7]=mtip[h];irq[h][9]=seip[h];irq[h][11]=meip[h];
     retired[h][0]=r0[h];retired[h][1]=r1[h];
   end
 end
'''
    if cpu == 6: body += " assign r1[0]='0;assign r1[1]='0;\n"
    body += f''' {module} #({params}) cores(
 .clk_i,.rst_ni,.irq_i(irq),.time_i(ticks),{ports}
 .quiesce_i(2'b00),.dma_req_valid_i(1'b0),.dma_req_i('0),.dma_rsp_ready_i(1'b1),
 .mem_req_valid_o(cv),.mem_req_ready_i(cr),.mem_req_o(cq),
 .mem_rsp_valid_i(sv),.mem_rsp_ready_o(sr),.mem_rsp_i(cs),.csr_state_o(csr));
'''
    body += ''' backlog5_boot_timer_route timer_route(
 .clk_i,.rst_ni,.req_valid_i(cv),.req_ready_o(cr),.req_i(cq),
 .rsp_valid_o(sv),.rsp_ready_i(sr),.rsp_o(cs),.other_req_valid_o(iv),.other_req_ready_i(ir),.other_req_o(iq),
 .other_rsp_valid_i(jv),.other_rsp_ready_o(jr),.other_rsp_i(is_),.mtip_o(mtip),.time_o(ticks));
 backlog5_boot_console_irq io_route(
 .clk_i,.rst_ni,.req_valid_i(iv),.req_ready_o(ir),.req_i(iq),.rsp_valid_o(jv),.rsp_ready_i(jr),.rsp_o(is_),
 .other_req_valid_o(mem_req_valid_o),.other_req_ready_i(mem_req_ready_i),.other_req_o(mem_req_o),
 .other_rsp_valid_i(mem_rsp_valid_i),.other_rsp_ready_o(mem_rsp_ready_o),.other_rsp_i(mem_rsp_i),
 .rx_valid_i(1'b0),.rx_data_i(8'b0),.tx_valid_o,.tx_ready_i(1'b1),.tx_data_o,
 .external_irq_i(1'b0),.meip_o(meip),.seip_o(seip));
endmodule
'''
    return header + body

def testbench(cpu):
    harts=1 if cpu==5 else 2
    return r'''`timescale 1ns/1ps
module backlog5_boot_tb(input bit clk,rst_n);
 import cpu05_pkg::*;
 localparam int CPU=@CPU@, HARTS=@HARTS@,BYTES=128*1024*1024;
 localparam logic[63:0] BASE=64'h80000000;
 logic rv,rr,sv,sr,txv;logic[7:0] tx;
 mem_req_t req;mem_rsp_t rsp;retire_t retired[2][2];csr_state_t csr[2];
 logic[63:0] memory[BYTES/8];byte unsigned rom[128];
 longint unsigned cycles,max_cycles,events[2],supervisor[2],user_events[2],traps[2],last_pc[2];
 logic[1:0] user_sv39,kernel_sv39;
 string image,dtb,tail;int image_bytes;
 logic linux_seen,init_seen,negative_marker;
 backlog5_boot_board dut(.clk_i(clk),.rst_ni(rst_n),.tx_valid_o(txv),.tx_data_o(tx),
  .mem_req_valid_o(rv),.mem_req_ready_i(rr),.mem_req_o(req),
  .mem_rsp_valid_i(sv),.mem_rsp_ready_o(sr),.mem_rsp_i(rsp),.retired,.csr);
 assign rr=!sv;
 function automatic bit ends(input string s,t);
   return s.len()>=t.len()&&s.substr(s.len()-t.len(),s.len()-1)==t;
 endfunction
 task automatic word(input int off,input logic[31:0] x);
   for(int n=0;n<4;n++)rom[off+n]=x[n*8+:8];
 endtask
 /* verilator lint_off BLKSEQ */
 always @(posedge clk)begin
  if(!rst_n)begin cycles<=0;sv<=0;rsp<='0;end
  else begin
   cycles<=cycles+1;
   if(sv&&sr)sv<=0;
   if(rv&&rr)begin
    logic[63:0] a;a=req.addr&~64'd7;sv<=1;rsp<='0;rsp.id<=req.id;
    assert(req.kind inside {MEM_READ,MEM_WRITE})else $fatal(1,"BOOT_ATOMIC_ESCAPED_CACHE");
    if(a>=BASE&&a<BASE+64'(BYTES))begin
     for(int n=0;n<8;n++)begin
      if(req.kind==MEM_WRITE&&req.wstrb[n])memory[int'((a-BASE)>>3)][n*8+:8]=req.wdata[n*8+:8];
      rsp.rdata[n*8+:8]<=memory[int'((a-BASE)>>3)][n*8+:8];
     end
    end else if(req.kind==MEM_READ&&a>=64'h1000&&a<64'h1080)
     for(int n=0;n<8;n++)rsp.rdata[n*8+:8]<=rom[int'(a-64'h1000)+n];
    else begin rsp.error<=1;$display("BOOT_UNMAPPED cpu=%0d address=%h",CPU,req.addr);end
   end
   if(txv)begin
    $write("%c",tx);tail={tail,string'(tx)};
    if(tail.len()>256)tail=tail.substr(tail.len()-256,tail.len()-1);
    if(ends(tail,"Linux version "))linux_seen=1;
    if(ends(tail,"Run /init as init process"))init_seen=1;
    if(ends(tail,"CPU_BOOT_LINUX_USER_FAIL")||ends(tail,"CPU_BOOT_SMP_SHARED_FAIL"))
      $fatal(1,"BOOT_GUEST_RESULT_MISMATCH");
    if(ends(tail,HARTS==1?"CPU_BOOT_LINUX_USER_OK":"CPU_BOOT_SMP_SHARED_OK"))begin
      assert(linux_seen&&init_seen)else $fatal(1,"BOOT_MISSING_KERNEL_INIT");
      for(int h=0;h<HARTS;h++)begin
        assert(user_events[h]>1000&&supervisor[h]>1000&&kernel_sv39[h]&&user_sv39[h])
          else $fatal(1,"BOOT_MISSING_HART_EXECUTION hart=%0d",h);
      end
      assert(!negative_marker)else $fatal(1,"BOOT_NEGATIVE_COMPLETION_OBSERVER");
      $display("\nCHECKED BACKLOG5_LINUX cpu=%0d harts=%0d cycles=%0d events=%0d/%0d user=%0d/%0d supervisor=%0d/%0d traps=%0d/%0d",
       CPU,HARTS,cycles,events[0],events[1],user_events[0],user_events[1],supervisor[0],supervisor[1],traps[0],traps[1]);
      $finish;
    end
    if(tx==10)$fflush();
   end
   if(cycles>=max_cycles)$fatal(1,"BOOT_WATCHDOG cpu=%0d cycles=%0d pc=%h/%h events=%0d/%0d user=%0d/%0d",
    CPU,cycles,last_pc[0],last_pc[1],events[0],events[1],user_events[0],user_events[1]);
  end
 end
 always @(negedge clk)if(rst_n)begin
  for(int h=0;h<HARTS;h++)for(int l=0;l<2;l++)if(retired[h][l].valid)begin
   assert(retired[h][l].order==events[h])else $fatal(1,"BOOT_RETIRE_ORDER");
   events[h]++;last_pc[h]=retired[h][l].pc;
   if(retired[h][l].trap)begin
     traps[h]++;
     assert(!retired[h][l].rd_write&&!retired[h][l].fp_write&&!retired[h][l].mem_write)
       else $fatal(1,"BOOT_TRAP_SIDE_EFFECT");
     if(traps[h]<=12)$display("BOOT_TRAP cpu=%0d hart=%0d pc=%h cause=%h tval=%h",CPU,h,retired[h][l].pc,retired[h][l].cause,retired[h][l].tval);
   end
   if(retired[h][l].privilege==PRIV_S)begin supervisor[h]++;if(csr[h].satp[63:60]==8)kernel_sv39[h]=1;end
   if(retired[h][l].privilege==PRIV_U)begin user_events[h]++;if(csr[h].satp[63:60]==8)user_sv39[h]=1;end
   if(events[h]%1000000==0)begin
     $display("BOOT_PROGRESS cpu=%0d hart=%0d cycles=%0d events=%0d pc=%h user=%0d",CPU,h,cycles,events[h],last_pc[h],user_events[h]);$fflush();
   end
  end
 end
 /* verilator lint_on BLKSEQ */
 initial begin
   int f,n,value;
   events='{default:0};supervisor='{default:0};user_events='{default:0};traps='{default:0};last_pc='{default:0};
   user_sv39=0;kernel_sv39=0;linux_seen=0;init_seen=0;tail="";
   negative_marker=$test$plusargs("NEGATIVE_COMPLETION");max_cycles=800000000;
   if($value$plusargs("MAX_CYCLES=%d",max_cycles))begin end
   if(!$value$plusargs("IMAGE=%s",image)||!$value$plusargs("DTB=%s",dtb)||
      !$value$plusargs("IMAGE_BYTES=%d",image_bytes)||image_bytes<=0||image_bytes>=32'h07f00000)
      $fatal(1,"BOOT_BAD_INPUTS");
   foreach(memory[i])memory[i]=0;foreach(rom[i])rom[i]=0;
   f=$fopen(image,"rb");if(f==0)$fatal(1,"BOOT_MISSING_IMAGE");
   for(n=0;n<image_bytes;n++)begin
     value=$fgetc(f);if(value<0)$fatal(1,"BOOT_IMAGE_SIZE");memory[n>>3][(n&7)*8+:8]=8'(value);
   end
   if($fgetc(f)!=-1)$fatal(1,"BOOT_IMAGE_SIZE");$fclose(f);
   f=$fopen(dtb,"rb");if(f==0)$fatal(1,"BOOT_MISSING_DTB");n=0;
   value=$fgetc(f);
   while(value>=0&&n<65536)begin
     memory[(32'h07f00000+n)>>3][(n&7)*8+:8]=8'(value);n++;value=$fgetc(f);
   end
   if(n<40||value>=0)$fatal(1,"BOOT_DTB_SIZE");$fclose(f);
   assert(memory[32'h00fe0000][31:0]==32'hedfe0dd0)else $fatal(1,"BOOT_DTB_MAGIC");
   word(0,32'hf1402573);word(4,32'h87f005b7);word(8,32'h02059593);word(12,32'h0205d593);
   word(16,32'h800002b7);word(20,32'h02029293);word(24,32'h0202d293);word(28,32'h00028067);
   $display("BOOT_INPUTS cpu=%0d harts=%0d image_bytes=%0d dtb_bytes=%0d",CPU,HARTS,image_bytes,n);
 end
endmodule
'''.replace('@CPU@',str(cpu)).replace('@HARTS@',str(harts))

DRIVER=r'''#include "Vbacklog5_boot_tb.h"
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
'''

def prepare(cpu):
    dest=ROOT/f'cores/cpu{cpu:02}/verification/backlog5-boot'
    dest.mkdir(parents=True,exist_ok=True)
    (dest/'board.sv').write_text(board(cpu))
    (dest/'tb.sv').write_text(testbench(cpu))
    (dest/'driver.cpp').write_text(DRIVER)
    peripherals=[]
    if cpu!=5:
        for name in ('timer','timer_route','uart','plic','console_irq'):
            target=dest/f'backlog5_boot_{name}.sv';target.write_bytes((COMMON/target.name).read_bytes());peripherals.append(target)
    rtl=[ROOT/f'cores/cpu{cpu:02}'/s for s in (ROOT/f'cores/cpu{cpu:02}/rtl.f').read_text().splitlines() if s.strip()]
    return dest,rtl+peripherals+[dest/'board.sv',dest/'tb.sv']

def main():
    p=argparse.ArgumentParser();p.add_argument('action',choices=['prepare','build','run']);p.add_argument('--cpu',type=int,choices=range(5,11),required=True)
    p.add_argument('--output',type=Path);p.add_argument('--guest',type=Path);p.add_argument('--jobs',type=int,default=2)
    p.add_argument('--verilator',default=os.environ.get('VERILATOR','verilator'));p.add_argument('--cycles',type=int,default=800000000)
    a=p.parse_args();dest,sources=prepare(a.cpu)
    if a.action=='prepare':return
    if not a.output:p.error('--output required')
    out=a.output.resolve();out.mkdir(parents=True,exist_ok=True);exe=out/'sim/boot'
    if a.action=='build':
        cmd=[a.verilator,'--cc','--exe','--build','--savable','--assert','-Wall','-Wno-fatal','-Wno-PINMISSING','-Wno-UNUSEDSIGNAL','-Wno-UNUSEDPARAM',
             '--output-split','20000','--output-split-cfuncs','500','--output-groups','16','-j',str(a.jobs),'--top-module','backlog5_boot_tb','--Mdir',str(out/'sim'),'-o','boot',
             *map(str,sources),str(dest/'driver.cpp')]
        with (out/'build.log').open('w') as f:r=subprocess.run(cmd,cwd=ROOT,stdout=f,stderr=subprocess.STDOUT)
        if r.returncode:raise SystemExit('Boot build failed: '+str(out/'build.log'))
        record={'cpu':a.cpu,'command':cmd,'binary_sha256':sha(exe),'source_hashes':{str(s.relative_to(ROOT)):sha(s) for s in [*sources,dest/'driver.cpp',Path(__file__)]}}
        (out/'build.json').write_text(json.dumps(record,sort_keys=True,indent=2)+'\n');print(f'BUILT CPU{a.cpu} {exe}');return
    if not a.guest:p.error('--guest required')
    h=1 if a.cpu==5 else 2;guest=a.guest.resolve();firmware=guest/f'opensbi/platform/cpu_backlog5_{h}/firmware/fw_payload.bin'
    build=json.loads((out/'build.json').read_text())
    if build['binary_sha256']!=sha(exe) or any(sha(ROOT/s)!=v for s,v in build['source_hashes'].items()):raise ValueError('Stale boot build')
    cmd=[str(exe),f'+IMAGE={firmware}',f'+IMAGE_BYTES={firmware.stat().st_size}',f'+DTB={guest/"board.dtb"}',f'+MAX_CYCLES={a.cycles}']
    with (out/'run.log').open('w') as f:r=subprocess.run(cmd,cwd=ROOT,stdout=f,stderr=subprocess.STDOUT)
    text=(out/'run.log').read_text();passed=r.returncode==0 and re.search(rf'^CHECKED BACKLOG5_LINUX cpu={a.cpu} harts={h} ',text,re.M) is not None
    record={'status':'pass' if passed else 'incomplete','cpu':a.cpu,'returncode':r.returncode,'command':cmd,'build':build,'log_sha256':sha(out/'run.log'),
            'firmware_sha256':sha(firmware),'dtb_sha256':sha(guest/'board.dtb'),'kernel_sha256':sha(guest/'kernel/arch/riscv/boot/Image')}
    (out/'run.json').write_text(json.dumps(record,sort_keys=True,indent=2)+'\n')
    if not passed:raise SystemExit('External OS qualification incomplete: '+str(out/'run.log'))
    print(f'PASS CPU{a.cpu} external Linux on {h} hart(s)')

if __name__=='__main__':main()
