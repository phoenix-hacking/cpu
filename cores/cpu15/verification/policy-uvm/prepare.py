#!/usr/bin/env python3
"""Generate command/observation adapters without weakening inherited checkers."""
import argparse
import hashlib
import json
from pathlib import Path

BASE=Path(__file__).resolve().parent
ROOT=BASE.parents[3]

def replace(text,old,new):
    if text.count(old)!=1:raise ValueError('Adapter anchor is not unique: '+old[:100])
    return text.replace(old,new)

def expected():
    origins=json.loads((BASE/'origins.json').read_text())
    for path,digest in origins.items():
        if hashlib.sha256((ROOT/path).read_bytes()).hexdigest()!=digest:
            raise ValueError('Inherited source changed: '+path)
    origin=ROOT/'cores/cpu15/verification/policy-completion/cpu15_policy_control_tb.sv'
    text=origin.read_text()
    text=replace(text,'module cpu15_policy_control_tb #(parameter int WIDTH=6,ENTRIES=16);',
      'module cpu15_policy_uvm_fixture #(parameter int WIDTH=6,ENTRIES=16)(cpu15_policy_uvm_if controls);')
    text=replace(text,'    observed_debug=prediction_debug;observed_policy=policy_debug;',
      '    observed_debug=prediction_debug;observed_policy=policy_debug;\n'
      '    controls.policy_before=policy_debug;controls.store_accepted=req_valid&&req_ready&&request.kind==MEM_WRITE;\n'
      '    controls.store_request=request;controls.prediction_admitted=int\'(prediction_debug.admitted);\n'
      '    controls.prediction_uses=0;\n'
      '    for(int e=0;e<ENTRIES;e++)for(int source=0;source<3;source++)\n'
      '      if(prediction_use[e][source].valid)controls.prediction_uses++;')
    text=replace(text,'    policy_state_check("CPU15_POLICY_STATE_AFTER_RETIREMENT");',
      '    policy_state_check("CPU15_POLICY_STATE_AFTER_RETIREMENT");\n'
      '    controls.sample_kind=1;controls.profile=profile;controls.sample_time=time_value;\n'
      '    controls.policy_after=policy_debug;\n'
      '    for(int lane=0;lane<6;lane++)controls.retire_record[lane]=lane<WIDTH?retired[lane]:\'0;\n'
      '    ->controls.sample;')
    text=replace(text,'    model=new(reference_image,null);model.reset(BASE,0);fabric.seed=32\'(seed);fabric.max_delay=1+32\'(seed%3);',
      '    model=new(reference_image,null);model.reset(BASE,0);fabric.seed=32\'(seed);fabric.max_delay=1+32\'(seed%3);\n'
      '    controls.initial_image=new();foreach(image.bytes[a])controls.initial_image.bytes[a]=image.bytes[a];\n'
      '    controls.sample_kind=0;controls.profile=profile;controls.sample_time=0;->controls.sample;#1;')
    text=replace(text,'    active=0;\n  endtask',
      '    active=0;controls.sample_kind=2;controls.profile=profile;->controls.sample;#1;\n  endtask')
    start=text.index('  initial begin\n    coverage=new();')
    text=text[:start]+'''  initial begin
    coverage=new();trace_enabled=$test$plusargs("TRACE");
    if(!$value$plusargs("SEED=%d",seed))seed=1;
    forever begin
      wait(controls.request);controls.done=0;
      run_case(controls.command);
      controls.done=1;wait(!controls.request);controls.done=0;
    end
  end
endmodule
'''
    inherited=(ROOT/'cores/cpu15/verification/wave3/cpu15_runahead_disabled_inherited_tb.sv').read_text()
    inherited=replace(inherited,'module cpu15_runahead_disabled_inherited_tb #(',
      'module cpu15_policy_inherited_tb #(')
    inherited=replace(inherited,'  cpu15_runahead_core #(', '  cpu15_policy_core #(')
    inherited=replace(inherited,'    .clk_i(clk),.rst_ni(rst_n),.predictive_enable_i(1\'b1),',
      '    .policy_debug_o(),.clk_i(clk),.rst_ni(rst_n),.predictive_enable_i(1\'b1),')
    inherited=replace(inherited,'CPU15_W3_INHERITED_BEGIN','CPU15_POLICY_INHERITED_BEGIN')
    inherited=replace(inherited,'CPU15_W3_INHERITED_PASS','CPU15_POLICY_INHERITED_PASS')
    # The original reset summary hardcodes a width label despite a parameterized
    # fixture. Correct only that diagnostic; every acceptance condition is kept.
    inherited=replace(inherited,'CPU14_W3_RESET_CORE_PASS width=6 seed=%0d',
      'CPU15_POLICY_RESET_INHERITED_PASS width=%0d seed=%0d')
    inherited=replace(inherited,'",seed,reset_cases,warm_cases,pause_cases,reset_edges,stale_checks,int\'(observed_occupied),total_events,store_checks,fabric_checks,irq_blocked_checks);',
      '",WIDTH,seed,reset_cases,warm_cases,pause_cases,reset_edges,stale_checks,int\'(observed_occupied),total_events,store_checks,fabric_checks,irq_blocked_checks);')
    inherited=replace(inherited,'  inherited_cg inherited_coverage=new();',
      '  inherited_cg inherited_coverage=new();\n'
      '  covergroup policy_reset_cg with function sample(int index);\n'
      '    completed:coverpoint index {bins cells[38]={[0:37]};illegal_bins invalid=default;}\n'
      '  endgroup\n  policy_reset_cg policy_reset_coverage=new();')
    inherited=replace(inherited,"        for(int kind=0;kind<2;kind++)reset_case(m,target,1'(kind));",
      "        for(int kind=0;kind<2;kind++)begin\n"
      "          reset_case(m,target,1'(kind));\n"
      "          policy_reset_coverage.sample(2*(m<2?m*6+target-(target>1?1:0):12+target)+kind);\n"
      '          $display("CPU15_POLICY_RESET_CASE width=%0d seed=%0d mode=%0d target=%0d warm=%0d count=%0d stale=%0d reset_edges=%0d",\n'
      '            WIDTH,seed,m,target,kind,reset_cases,stale_checks,reset_edges);\n        end')
    consumers=(ROOT/'cores/cpu15/verification/prediction-completion/cpu15_prediction_completion_tb.sv').read_text()
    consumers=replace(consumers,'module cpu15_prediction_completion_tb #(', 'module cpu15_policy_consumers_tb #(')
    consumers=replace(consumers,'  cpu15_runahead_core #(', '  cpu15_policy_core #(')
    consumers=replace(consumers,'.clk_i(clk),.rst_ni(rst_n),', '.policy_debug_o(),.clk_i(clk),.rst_ni(rst_n),')
    consumers=replace(consumers,'dbg.owner.domain==0&&','dbg.owner.domain==16\'h3000&&')
    consumers=replace(consumers,'CPU15_PC_BEGIN','CPU15_POLICY_CONSUMERS_BEGIN')
    consumers=replace(consumers,'CPU15_PC_PASS','CPU15_POLICY_CONSUMERS_PASS')
    probes=(ROOT/'cores/cpu15/verification/wave3/cpu15_runahead_inherited_prediction_tb.sv').read_text()
    probes=replace(probes,'module cpu15_runahead_inherited_prediction_tb #(', 'module cpu15_policy_probes_tb #(')
    probes=replace(probes,'  cpu15_runahead_core #(', '  cpu15_policy_core #(')
    probes=replace(probes,'.clk_i(clk),.rst_ni(rst_n),', '.policy_debug_o(),.clk_i(clk),.rst_ni(rst_n),')
    probes=replace(probes,'debug_sample.owner.domain==0&&','debug_sample.owner.domain==16\'h3000&&')
    probes=replace(probes,'CPU15_W3_PREDICTION_INHERITED_BEGIN','CPU15_POLICY_PROBES_BEGIN')
    probes=replace(probes,'CPU15_W3_PREDICTION_INHERITED_PASS','CPU15_POLICY_PROBES_PASS')
    return {'cpu15_policy_uvm_fixture.sv':text,'cpu15_policy_inherited_tb.sv':inherited,
      'cpu15_policy_consumers_tb.sv':consumers,'cpu15_policy_probes_tb.sv':probes}

def manifest():
    control=json.loads((BASE.parent/'policy-completion/control-config.json').read_text())
    old=json.loads((BASE.parent/'wave3/sources.json').read_text())['builds']['inherited-disabled']
    prefix=BASE.relative_to(ROOT).as_posix()+'/'
    policy=[s for s in control['sources'] if '/rtl/policy_integrated/' in s]
    uvm_sources=control['sources'][:-1]+[prefix+p for p in (
      'cpu15_policy_uvm_if.sv','cpu15_policy_uvm_pkg.sv','cpu15_policy_uvm_fixture.sv','cpu15_policy_uvm_top.sv')]
    inherited_sources=old['sources'][:-1]+policy+[prefix+'cpu15_policy_inherited_tb.sv']
    builds={}
    for width in (4,6):
        builds['uvm-'+str(width)]={'top':'cpu15_policy_uvm_top','width':width,'uvm':True,'sources':uvm_sources,
          'coverage_sources':[prefix+'cpu15_policy_uvm_pkg.sv'],'coverage':{'ordinary':24,'illegal':4},
          'fixture_cases':control['case_contract']}
        builds['inherited-'+str(width)]={'top':'cpu15_policy_inherited_tb','width':width,'uvm':False,'sources':inherited_sources,
          'coverage_sources':[prefix+'cpu15_policy_inherited_tb.sv'],'coverage':{'ordinary':84,'illegal':5},
          'metrics':old['metrics'],'exact':{**old['exact'],'width':width},'minimum':old['minimum']}
    builds['policy-fault']={'top':control['top'],'width':6,'uvm':False,'sources':control['sources'],
      'checker_source':control['checker_sources'][0],
      'coverage_sources':control['coverage_sources'],'coverage':control['coverage'],'mutation':{
      'source':'cores/cpu15/rtl/policy_integrated/cpu15_policy_csr.sv',
      'old':'else if(policy_debug_o.write_commit)begin',
      'new':'else if(custom_csr&&write_i&&!illegal_o)begin',
      'fatal_id':'CPU15_POLICY_STATE_AFTER_RETIREMENT'}}
    consumers=json.loads((BASE.parent/'prediction-completion/sources.json').read_text())
    probes=json.loads((BASE.parent/'wave3/sources.json').read_text())['builds']['inherited-prediction-6']
    builds['consumers-6']={'top':'cpu15_policy_consumers_tb','width':6,'uvm':False,
      'sources':consumers['sources'][:-1]+policy+[prefix+'cpu15_policy_consumers_tb.sv'],
      'coverage_sources':[prefix+'cpu15_policy_consumers_tb.sv'],'coverage':{'ordinary':16,'illegal':1}}
    builds['probes-6']={'top':'cpu15_policy_probes_tb','width':6,'uvm':False,
      'sources':probes['sources'][:-1]+policy+[prefix+'cpu15_policy_probes_tb.sv'],
      'coverage_sources':probes['coverage_sources'],'coverage':probes['coverage'],
      'exact':probes['exact'],'minimum':probes['minimum'],'metrics':probes['metrics']}
    runs=[]
    for width in (4,6):
        for seed in (1,42):
            for group in ('uvm','inherited','reset'):
                runs.append({'name':f'{group}-{width}-seed-{seed}','build':('inherited' if group=='reset' else group)+'-'+str(width),
                  'group':group,'seed':seed,'arguments':['+RESET_CAMPAIGN'] if group=='reset' else []})
    runs += [{'name':'uvm-scoreboard-negative','build':'uvm-6','group':'uvm','seed':1,
      'arguments':['+MUTATE_UVM_RETIRE'],'fatal_id':'CPU15_UVM_ARCH_MISMATCH','fault_kind':'copied_retirement_observation'},
      {'name':'policy-retirement-negative','build':'policy-fault','group':'policy-fault','seed':1,
      'arguments':[],'fatal_id':'CPU15_POLICY_STATE_AFTER_RETIREMENT','fault_kind':'compiled_production_RTL'}]
    for group in ('consumers','probes'):
        for seed in (1,42):runs.append({'name':f'{group}-6-seed-{seed}','build':group+'-6',
          'group':group,'seed':seed,'arguments':[]})
    return {'schema_version':1,'cpu':15,'scope':'policy_core_architectural_uvm_and_finite_inherited_programs',
      'stage_graduation':'open','builds':builds,'runs':runs}

def main():
    p=argparse.ArgumentParser(description=__doc__);p.add_argument('--check',action='store_true');args=p.parse_args()
    for name,text in expected().items():
        path=BASE/name
        if args.check:
            if path.read_text()!=text:raise ValueError('Generated adapter changed: '+name)
        else:path.write_text(text)
    path=BASE/'sources.json';data=manifest()
    if args.check:
        if json.loads(path.read_text())!=data:raise ValueError('Generated campaign contract changed')
    else:path.write_text(json.dumps(data,indent=2)+'\n')
    print('CPU15_POLICY_UVM_ADAPTERS_PASS')

if __name__=='__main__':main()
