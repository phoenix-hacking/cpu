#!/usr/bin/env python3
"""Retain the actual-core wave-three oracle and add observed trigger-state cases."""
import hashlib
from pathlib import Path

BASE = Path(__file__).resolve().parent
PREVIOUS = BASE.parent / 'wave3'

def edit(text, old, new):
    assert text.count(old) == 1, old
    return text.replace(old, new)

def sources():
    origin = (PREVIOUS / 'cpu15_runahead_integrated_tb.sv').read_text()
    assert hashlib.sha256(origin.encode()).hexdigest() == '3108da8358bc42683b28716b0574ea1ff48c83c2dddc1901cc7efa92e9479278'
    text = origin.replace('cpu15_runahead_integrated_tb', 'cpu15_trigger_completion_tb')
    text = text.replace('cpu15_wave3_cov_pkg', 'cpu15_trigger_cov_pkg').replace('cpu15_wave3_coverage', 'cpu15_trigger_coverage')
    text = text.replace('CPU15_W3_', 'CPU15_TRIGGER_')
    text = edit(text, '.release_trigger_now_i(case_id==7&&runahead_debug.state==4),',
        '.release_trigger_now_i((case_id==7&&runahead_debug.state==4)||matrix_release),')
    text = edit(text, '  bit epoch_live,checkpoint_seen,ack_seen,trigger_seen,restore_seen,source_updated;', '''  bit epoch_live,checkpoint_seen,ack_seen,trigger_seen,restore_seen,source_updated;
  logic matrix_release,matrix_offer;
  int matrix_state,matrix_mode;
  longint unsigned matrix_wait_start,matrix_physical_cycle,matrix_notification_cycle;
  logic[2:0] matrix_physical_state,matrix_notification_state;
  assign matrix_state=(case_id-8)%4+1;
  assign matrix_mode=(case_id-8)/4;
  // A real provider response can be presented on RESTORE itself. Its registered
  // notification must be suppressed after that completed controller epoch.
  assign matrix_release=case_id>=8&&matrix_wait_start!=0&&
    ((matrix_state==4&&runahead_debug.state==4)||
     matrix_offer);
''')
    text = edit(text, '      trigger_seen=1;\n', '''      trigger_seen=1;
      if(case_id>=8)begin
        check(matrix_state!=4&&matrix_physical_cycle!=0&&matrix_notification_cycle==0&&
          int'(runahead_debug.state)==matrix_state&&case_cycles==matrix_physical_cycle+1,
          "CPU15_TRIGGER_NOTIFICATION_STATE","trigger notification did not retain its declared state and physical-return ordering");
        matrix_notification_cycle=case_cycles;matrix_notification_state=runahead_debug.state;
        coverage.note_transport(13+matrix_state);
      end
''')
    text = edit(text, '      trigger_response_cycle=case_cycles;\n', '''      trigger_response_cycle=case_cycles;
      if(case_id>=8)begin
        check(matrix_physical_cycle==0&&int'(runahead_debug.state)==matrix_state&&
          response.rdata==7&&!response.error&&matrix_wait_start!=0,
          "CPU15_TRIGGER_PHYSICAL_STATE","genuine trigger return did not occur on the declared controller state");
        matrix_physical_cycle=case_cycles;matrix_physical_state=runahead_debug.state;
        coverage.note_transport(9+matrix_state);
      end
''')
    text = edit(text, '    hold_prefetch=runahead_enable&&!restore_seen&&(drain_cycle==0||case_cycles<drain_cycle+8||(case_id==6&&!peer_returned));', '''    hold_prefetch=runahead_enable&&!restore_seen&&(drain_cycle==0||case_cycles<drain_cycle+8||(case_id==6&&!peer_returned));
    if(case_id>=8)begin
      // Keep two genuine exploration responses live while targeting DRAIN.
      // Both finite delay profiles use the same program and architectural oracle.
      hold_prefetch=runahead_enable&&!restore_seen&&
        (drain_cycle==0||case_cycles<drain_cycle+64'(matrix_mode==1?24:12));
      if(matrix_wait_start==0&&trigger_buffered)begin
        if((matrix_state==1&&runahead_debug.state==1)||
           (matrix_state==2&&runahead_debug.state==2&&case_pseudos>=9&&prefetch_buffered)||
           (matrix_state==3&&runahead_debug.state==3&&prefetch_buffered)||
           (matrix_state==4&&runahead_debug.state==3))matrix_wait_start=case_cycles;
      end
      if(matrix_state!=4&&matrix_wait_start!=0&&int'(runahead_debug.state)==matrix_state&&
        case_cycles>=matrix_wait_start+64'(matrix_mode==1?8:0))matrix_offer=1;
      if(matrix_physical_cycle!=0)begin hold_trigger=0;matrix_offer=0;end
    end''')
    text = edit(text, '    case_cycles=0;case_records=0;', '''    matrix_offer=0;matrix_wait_start=0;matrix_physical_cycle=0;matrix_notification_cycle=0;
    matrix_physical_state=0;matrix_notification_state=0;
    case_cycles=0;case_records=0;''')
    start = text.index('      if(which==4)check(case_pseudos==0')
    end = text.index('    end else check(case_entries==0', start)
    old = text[start:end]
    text = text[:start] + '''      if(which>=8)begin
        check(matrix_physical_cycle!=0&&int'(matrix_physical_state)==matrix_state,
          "CPU15_TRIGGER_MATRIX_RETURN","declared physical-return state was not actually observed");
        if(matrix_state==4)begin
          check(matrix_notification_cycle==0&&!trigger_seen&&sameedge_trigger,
            "CPU15_TRIGGER_RESTORE_NOTIFICATION","RESTORE-edge response created a later controller notification");
          coverage.note_transport(17);
        end else check(matrix_notification_cycle==matrix_physical_cycle+1&&trigger_seen&&
          int'(matrix_notification_state)==matrix_state,
          "CPU15_TRIGGER_MATRIX_NOTIFICATION","declared controller completion state was not observed");
        if(matrix_state==1)check(case_pseudos==0&&case_prefetches==0,
          "CPU15_TRIGGER_ENTRY_RETURN","return during checkpoint initialization permitted exploration");
        else check(case_pseudos>=9&&case_prefetches==2,
          "CPU15_TRIGGER_POPULATION","targeted state omitted independent exploration and real queued requests");
        if(matrix_mode==1)check(matrix_physical_cycle>=matrix_wait_start+8,
          "CPU15_TRIGGER_DELAY","delayed profile did not retain the genuine buffered response");
        $display("CPU15_TRIGGER_MATRIX case=%0d mode=%0d target=%0d physical_state=%0d notification_state=%0d physical_cycle=%0d notification_cycle=%0d wait_start=%0d pseudo=%0d prefetches=%0d",
          which,matrix_mode,matrix_state,matrix_physical_state,matrix_notification_state,matrix_physical_cycle,
          matrix_notification_cycle,matrix_wait_start,case_pseudos,case_prefetches);
      end else begin
''' + old + '''      end
''' + text[end:]
    cov = (PREVIOUS/'cpu15_wave3_cov_pkg.sv').read_text()
    assert hashlib.sha256(cov.encode()).hexdigest() == 'c8532f101da2c112c32fd997bb393abb795bbcef01e61280bfafa816020105fb'
    cov=cov.replace('cpu15_wave3_cov_pkg','cpu15_trigger_cov_pkg').replace('cpu15_wave3_coverage','cpu15_trigger_coverage')
    cov=edit(cov,'CASES=8,MECHANISMS=24,TRANSPORTS=10,PREDICTIONS=4','CASES=16,MECHANISMS=24,TRANSPORTS=18,PREDICTIONS=4')
    cov=edit(cov,'bins trigger_on_restore={7};illegal_bins invalid=default;', '''bins trigger_on_restore={7};
        bins entry_short={8};bins explore_short={9};bins drain_short={10};bins restore_short={11};
        bins entry_delayed={12};bins explore_delayed={13};bins drain_delayed={14};bins restore_delayed={15};
        illegal_bins invalid=default;''')
    cov=edit(cov,'bins coherent_peer_write={8};bins trigger_restore_coincidence={9};', '''bins coherent_peer_write={8};bins trigger_restore_coincidence={9};
        bins physical_entry={10};bins physical_explore={11};bins physical_drain={12};bins physical_restore={13};
        bins notified_entry={14};bins notified_explore={15};bins notified_drain={16};bins restore_notification_suppressed={17};''')
    return {'cpu15_trigger_completion_tb.sv':text,'cpu15_trigger_cov_pkg.sv':cov}

def validate():
    for name, text in sources().items():
        assert (BASE/name).read_text()==text, 'Actual-core checker adapter changed: '+name

if __name__=='__main__':
    for name,text in sources().items():(BASE/name).write_text(text)
    validate()
    print('CPU15_TRIGGER_ADAPTER_PASS')
