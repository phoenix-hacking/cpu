`timescale 1ns/1ps
module cpu14_qualification_backend_tb;
  int seed=1;
  cpu14_qualification_if controls();
  cpu14_qualification_backend_harness harness(controls);
  task automatic command(input int kind);
    wait(controls.command_ready);controls.command_kind=kind;controls.command_valid=1;
    wait(controls.command_done);controls.command_valid=0;wait(controls.command_ready);
  endtask
  initial begin
    void'($value$plusargs("SEED=%d",seed));
    controls.command_valid=0;
    command(0);
    for(int shortage=0;shortage<4;shortage++)for(int width_value=0;width_value<=6;width_value++)
      for(int alias_value=0;alias_value<(width_value<2?1:4);alias_value++)for(int fault_value=-1;fault_value<width_value;fault_value++)begin
        controls.accepted_width=width_value;controls.alias_kind=alias_value;controls.shortage_kind=shortage;controls.fault_lane=fault_value;
        command(1);
      end
    for(int set_value=0;set_value<5;set_value++)for(int capability=0;capability<6;capability++)
      for(int skew=0;skew<3;skew++)for(int chain=0;chain<2;chain++)begin
        controls.ready_set=set_value;controls.capability_case=capability;controls.skew=skew;controls.chain=chain;
        command(2);
      end
    if(controls.rename_cases!=412||controls.schedule_cases!=180)$fatal(1,"CPU14_W3_MATRIX_INVENTORY");
    $display("CPU14_W3_QUALIFICATION_PASS rename_cases=%0d schedule_cases=%0d samples=%0d mode=%0d steering=%0d seed=%0d",
      controls.rename_cases,controls.schedule_cases,controls.sample_id,controls.mode,controls.policy,seed);
    $finish;
  end
endmodule
