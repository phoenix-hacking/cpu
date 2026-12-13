`timescale 1ns/1ps
module cpu23_aia_tb;
  bit clk,rst_n,aw,wr,claim,rebind,msi;
  bit [4:1] pins;
  bit [13:0] addr;
  bit [31:0] av,version,identity;
  logic [31:0] ar,topei,epoch;
  bit [3:0] file_id,dest;
  bit [7:0] sel;
  bit [63:0] value;
  logic [63:0] readback;
  bit [23:0] owner,did;
  logic rejected;
  logic [15:0] irq;
  int checks,coincidences,reassigned;
  cpu23_aia dut(.*);
  always #5 clk=!clk;
  task automatic tick();@(negedge clk);endtask
  task automatic set_reg(bit [7:0] a,bit [63:0] x);
    sel=a;value=x;wr=1;tick();wr=0;
    if(readback!=x) $fatal(1,"IMSIC CSR readback");
  endtask
  task automatic aplic(bit [13:0] a,bit [31:0] x);
    aw=1;addr=a;av=x;tick();aw=0;
  endtask
  task automatic verify(int id,bit deliver);
    #1;
    if(topei!=id*65537 || irq!=(deliver ? 16'd1<<file_id : 0))
      $fatal(1,"IRQ file=%d top=%h irq=%h expected=%d",file_id,topei,irq,id);
    checks++;
  endtask
  task automatic post(int id,bit bad);
    identity=id;msi=1;#1;if(rejected!=bad) $fatal(1,"MSI authorization");
    tick();msi=0;
  endtask
  task automatic pop();claim=1;tick();claim=0;endtask
  task automatic source_cross(int mode,bit low_priority,coincident);
    int id;
    id=low_priority ? 13 : 5;
    file_id=5;aplic(0,4);aplic(4,0);pins[1]=mode[0];
    aplic(4,32'(mode));aplic('h3004,'h41000|id);
    if(ar!=('h41000|id)) $fatal(1,"APLIC target");
    aplic('h1e00,2);if(ar!=2) $fatal(1,"APLIC enable");
    if(mode==1) aplic('h1cdc,1);
    else begin pins[1]=!mode[0];tick();end
    addr='h1c00;#1;if(ar!=2) $fatal(1,"source not latched");
    // Both priorities pending. Clear the old copy of this source at
    // exactly the forwarding edge or one cycle before it.
    set_reg('h80,64'd1<<id);verify(id,1);
    if(!coincident) pop();
    aplic(0,'h104);claim=coincident;tick();claim=0;
    addr='h1c00;#1;if(ar!=0) $fatal(1,"forward did not clear");
    verify(id,1);
    if(low_priority) begin
      set_reg('h80,'h2020);verify(5,1);pop();verify(13,1);
    end
    pop();verify(0,0);aplic('h1f00,2);if(ar!=0) $fatal(1,"APLIC mask");
    aplic(4,0);coincidences++;
  endtask
  initial begin
    repeat(3)tick();rst_n=1;
    for(int n=0;n<16;n++) begin
      file_id=4'(n);dest=file_id;owner=24'(500+n);
      rebind=1;tick();rebind=0;did=owner;version=epoch;
      verify(0,0);set_reg('hc0,'h2024);post(13,0);post(5,0);post(5,0);
      verify(5,0);set_reg('h70,1);verify(5,1);
      set_reg('h72,5);verify(0,0);post(2,0);verify(2,1);
      pop();verify(0,0);set_reg('h72,0);verify(5,1);
      claim=1;post(5,0);claim=0;verify(5,1);pop();verify(13,1);
      rebind=1;owner++;post(2,1);rebind=0;verify(0,0);
      post(2,1);version=epoch;post(2,1);did=owner;post(0,1);post(64,1);
      set_reg('hc0,'h2024);set_reg('h70,1);verify(0,0);
      // Masked pending state must also disappear across a binding change.
      set_reg('h70,0);post(5,0);verify(5,0);
      rebind=1;tick();rebind=0;post(5,1);
      version=epoch;set_reg('hc0,'h2024);set_reg('h70,1);verify(0,0);reassigned++;
    end
    for(int m=1;m<=7;m++) if(m==1 || m>=4)
      for(int k=0;k<4;k++) source_cross(m,k[1],k[0]);
    aplic(0,'h104);if(ar!='h80000104) $fatal(1,"APLIC domain");
    for(int m=4;m<=7;m++) begin
      pins[1]=m[0];aplic(4,32'(m));aplic('h3004,'h41005);
      pins[1]=!m[0];tick();tick();
      addr='h1c00;#1;if(!ar[1]) $fatal(1,"masked event lost");
      aplic('h3004,'h8300d);aplic('h1edc,1);tick();
      file_id=11;verify(13,1);pop();file_id=5;verify(0,0);
      aplic('h1fdc,1);aplic(4,0);
    end
    aplic(4,1);aplic('h3004,'h41005);aplic('h1cdc,1);aplic('h1edc,1);tick();
    verify(5,1);dest=file_id;did=505+1;version=epoch;identity=5;
    msi=1;rst_n=0;tick();rst_n=1;msi=0;verify(0,0);
    post(5,1);
    $display("AIA_PASS files=16 checks=%0d source_cross=%0d rebound=%0d source_modes=5 direct_cycles=1 wired_cycles=2",checks,coincidences,reassigned);
    $finish;
  end
endmodule
