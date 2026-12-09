`timescale 1ns/1ps
// Complete legal rename product and all execution-port masks with fair release.
module cpu14_closure_backend_tb #(parameter bit PREDICTIVE=0);
  int seed=1;
  cpu14_qualification_if controls();
  cpu14_closure_backend_harness #(.PREDICTIVE(PREDICTIVE)) harness(controls);
  initial begin
    void'($value$plusargs("SEED=%d",seed));
    controls.command_valid=0;controls.command_kind=0;controls.accepted_width=0;controls.alias_kind=0;
    controls.shortage_kind=0;controls.fault_lane=-1;controls.ready_set=0;controls.capability_case=0;controls.skew=0;controls.chain=0;
    wait(controls.command_ready);
    for(int shortage=0;shortage<4;shortage++)for(int width_value=0;width_value<=6;width_value++)
      for(int alias_value=0;alias_value<(width_value<2?1:4);alias_value++)for(int fault_value=-1;fault_value<width_value;fault_value++)begin
        harness.rename_case(width_value,alias_value,shortage,fault_value);
        $display("CPU14_CLOSURE_CELL kind=rename width=%0d alias=%0d shortage=%0d fault=%0d checks=%0d",width_value,alias_value,shortage,fault_value,harness.checks);
      end
    for(int set_value=0;set_value<5;set_value++)for(int mask=0;mask<32;mask++)
      for(int skew=0;skew<3;skew++)for(int chain=0;chain<2;chain++)for(int age=0;age<3;age++)
        harness.closure_schedule_case(set_value,mask,skew,chain,age);
    if(controls.rename_cases!=412||controls.schedule_cases!=2880)$fatal(1,"CPU14_CLOSURE_BACKEND_INVENTORY");
    if(PREDICTIVE&&(harness.prediction_reservations==0||harness.prediction_fulfilled==0))
      $fatal(1,"CPU14_CLOSURE_PREDICTION_EMPTY");
    $display("CPU14_CLOSURE_BACKEND_PASS rename_cases=%0d schedule_cases=%0d predictive=%0d predictions=%0d fulfilled=%0d cancelled=%0d samples=%0d mode=%0d steering=%0d seed=%0d",
      controls.rename_cases,controls.schedule_cases,int'(PREDICTIVE),harness.prediction_reservations,harness.prediction_fulfilled,harness.prediction_cancelled,controls.sample_id,harness.delivery_mode,harness.steering,seed);
    $finish;
  end
  initial begin #100000000;$fatal(1,"CPU14_CLOSURE_BACKEND_TIMEOUT");end
endmodule
