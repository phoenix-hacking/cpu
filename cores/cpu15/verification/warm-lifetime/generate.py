from pathlib import Path
import sys
original=Path(sys.argv[1])
out=Path(sys.argv[2])
def one(s,a,b):
    assert s.count(a)==1,a
    return s.replace(a,b,1)
s=original.read_text()
s=one(s,'module cpu15_runahead_guard #(', 'module cpu15_lifetime_guard #(')
s=one(s,'parameter int OCCUPIED=8,IDLE_CYCLES=2,RESET_CYCLES=2,MAX_TAGS=65536,SLOTS=4',
 '''parameter int OCCUPIED=8,IDLE_CYCLES=2,RESET_CYCLES=2,MAX_TAGS=65536,SLOTS=4,
  EPOCH_BITS=64,parameter bit UNSAFE_WRAP=0''')
s=one(s,'typedef enum logic[1:0] {RUN,DRAIN,QUIET,RESET_LOCAL} state_t;',
 '''typedef enum logic[2:0] {RUN,DRAIN,QUIET,RESET_LOCAL,EPOCH_LOCKED} state_t;
  localparam logic[63:0] LAST_EPOCH = 64'hffffffffffffffff >> (64-EPOCH_BITS);''')
s=one(s,'assign local_rst_no=cold_rst_ni&&state_q!=RESET_LOCAL;',
 'assign local_rst_no=cold_rst_ni&&state_q!=RESET_LOCAL&&state_q!=EPOCH_LOCKED;')
s=one(s,'external_coherent_idle_i&&!recycle_hold_q&&state_q!=RESET_LOCAL;',
 'external_coherent_idle_i&&!recycle_hold_q&&state_q!=RESET_LOCAL&&state_q!=EPOCH_LOCKED;')
s=one(s,'''            reset_pending_q<=0;reset_done_o<=1;warm_resets_o<=warm_resets_o+1;
            state_q<=QUIET;reset_count_q<=0;''','''            reset_pending_q<=0;reset_count_q<=0;
            if(warm_resets_o==LAST_EPOCH&&!UNSAFE_WRAP)begin
              state_q<=EPOCH_LOCKED;
            end else begin
              reset_done_o<=1;
              warm_resets_o<=warm_resets_o==LAST_EPOCH?64'd0:warm_resets_o+1;
              state_q<=QUIET;
            end''')
s=one(s,'        default:state_q<=RUN;',
 '''        EPOCH_LOCKED:begin
          // Only the cold domain reset can establish a new epoch namespace.
          reset_pending_q<=0;
        end
        default:state_q<=RUN;''')
s=one(s,'assert(SLOTS>=2&&SLOTS<=16&&OCCUPIED>0&&IDLE_CYCLES>=2&&RESET_CYCLES>=1&&MAX_TAGS>=1&&MAX_TAGS<=65536)',
 'assert(SLOTS>=2&&SLOTS<=16&&OCCUPIED>0&&IDLE_CYCLES>=2&&RESET_CYCLES>=1&&MAX_TAGS>=1&&MAX_TAGS<=65536&&EPOCH_BITS>=1&&EPOCH_BITS<=64)')
out.write_text(s)
