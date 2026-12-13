include sync/handoff.mk
.PHONY: profiles
VM := $(filter %_vm_pkg.sv %_l2_tlb.sv %_ptw_cluster.sv,$(RTL))
obj_dir/sync_vm/sim: $(VM) tb/cpu21_smp_vm_tb.sv
	mkdir -p $(@D)
	$(VERILATOR) --binary --timing --assert --unroll-count 4 -j $(JOBS) $^ --top-module cpu21_smp_vm_tb --Mdir $(@D) -o sim
profiles: obj_dir/profile_pair/sim obj_dir/sync_vm/sim
	@set -e; for s in 1 42; do obj_dir/profile_pair/sim +SEED=$$s; done
	@set -e; for s in 22 71 2026; do obj_dir/sync_vm/sim +SEED=$$s; done
obj_dir/profile_pair/sim: obj_dir/sync/sim sync/tb/profile_pair.sv sync/profiles.mk
	mkdir -p $(@D)
	# Blocks were built by the prerequisite. Supply the empty rules include expected by Verilator.
	: > $(@D)/Vprofile_pair_hier.mk
	$(VERILATOR) --binary --timing --assert -Wno-PINMISSING --unroll-count 4 --replication-limit 16384 \
	  --hierarchical-block cpu21_smp_processor,cpu21_smp_processor_e \
	  --hierarchical-block "cpu21_smp_processor,cpu21_smp_processor_2,COMPACT,1'h1" \
	  -j $(JOBS) -MAKEFLAGS 'OPT_FAST=-O0 OPT_SLOW=-O0' $(WRAPS) $(RTL) \
	  sync/tb/profile_pair.sv $(LIBS) --top-module profile_pair --Mdir $(@D) -o sim
