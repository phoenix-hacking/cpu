from pathlib import Path
import hashlib,json,re,sys
candidate,old,board=map(Path,sys.argv[1:])
a=(old/'cpu15_policy_core.sv').read_text()
b=(candidate/'cpu15_policy_core.sv').read_text()
m=r'module cpu15_policy_core #\(.*?\n\);'
assert re.search(m,a,re.S)[0]==re.search(m,b,re.S)[0]
w=board.read_text()
for t in (".value_prediction_enable_i(1'b0)",".runahead_enable_i(1'b0)",".predictive_enable_i(1'b1)",".warm_reset_i(1'b0)"):
    assert w.count(t)==1,t
rtl=(candidate/'cpu15_policy_backend.sv').read_text()
gate=re.search(r'assign selective_eligible=([^;]+);',rtl,re.S)[1]
assert '!predictive_enable_i' in gate
assert 'assign selective_fire=selective_eligible&&repair_root_ready;' in rtl
assert 'assign selective_wait=selective_eligible&&!repair_root_ready&&repair_deferral_q<3\'d4;' in rtl
def digest(path):return hashlib.sha256(path.read_bytes()).hexdigest()
print(json.dumps({
    'candidate_board_top_interface_equal':True,
    'board_profile':{'value_prediction':0,'runahead':0,'ordinary_result_prediction':1,'warm_request':0},
    'selective_admission_for_board':False,
    'scope':'Static tied-input and public-interface check only. Not cycle equivalence, HSM, or Linux.',
    'old_core_sha256':digest(old/'cpu15_policy_core.sv'),
    'candidate_core_sha256':digest(candidate/'cpu15_policy_core.sv'),
    'candidate_backend_sha256':digest(candidate/'cpu15_policy_backend.sv'),
    'board_wrapper_sha256':digest(board)
},indent=2))
