#!/usr/bin/env python3
"""Record the exact additive CPU15 source delta supporting archived evidence reuse.

This is a reviewed textual transformation and owner-encoding argument. It is
not synthesis equivalence, a whole-core formal proof, or new simulation credit.
"""
from __future__ import annotations

import argparse
import hashlib
import json
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
OUTPUT = ROOT / "cores/cpu15/verification/closure/source-correspondence.json"
OLD = "cores/cpu15/rtl/"
NEW = "cores/cpu15/rtl/closure/"


def sha(data):
    return hashlib.sha256(data).hexdigest()


def rule(label, before, after):
    return {"label": label, "before": before, "after": after}


SERVICE = [
    rule("add_policy_ports",
         "module cpu11_service #(parameter int WIDTH=2,parameter logic[63:0] HART_ID=0)(\n"
         "  input logic clk_i,rst_ni,input logic[11:0] irq_i,input logic[63:0] time_i,",
         "module cpu15_closure_service #(parameter int WIDTH=2,parameter logic[63:0] HART_ID=0)(\n"
         "  input logic clk_i,rst_ni,\n"
         "  output logic[15:0] policy_domain_o,\n"
         "  output logic[1:0] policy_control_o,\n"
         "  output logic policy_change_o,\n"
         "  input logic[63:0] policy_counters_i[12],\n"
         "  input logic[11:0] irq_i,input logic[63:0] time_i,"),
    rule("delegate_csr_through_policy_wrapper", "  cpu11_csr #(.HART_ID(HART_ID)) csr(",
         "  cpu15_policy_csr #(.HART_ID(HART_ID)) csr("),
    rule("connect_new_policy_observations", "    .interrupt_pending_o(irq_pending_o),.wake_o,",
         "    .policy_domain_o,.policy_control_o,.policy_change_o,.policy_counters_i,\n"
         "    .interrupt_pending_o(irq_pending_o),.wake_o,"),
]

BACKEND = [
    rule("rename_module", "module cpu15_runahead_backend #(", "module cpu15_closure_backend #("),
    rule("retain_default_predictor_parameters", "  parameter logic[63:0] HART_ID=0\n",
         "  parameter logic[63:0] HART_ID=0,\n  parameter int VP_ENTRIES=16,VP_THRESHOLD=2\n"),
    rule("add_domain_input", "  input logic[63:0] value_epoch_i,\n",
         "  input logic[63:0] value_epoch_i,\n  input logic[15:0] value_domain_i,\n"),
    rule("tag_prediction_with_policy_domain", "prediction_head.owner.domain=0;",
         "prediction_head.owner.domain=value_domain_i;"),
    rule("select_parameterized_control", "  cpu15_prediction_control #(.WIDTH(WIDTH)) value_prediction(",
         "  cpu15_closure_prediction_control #(.WIDTH(WIDTH),.VP_ENTRIES(VP_ENTRIES),.VP_THRESHOLD(VP_THRESHOLD)) value_prediction("),
    rule("connect_control_domain", "    .head_i(prediction_head),.memory_candidate_i(value_prediction_candidate_i),",
         "    .domain_i(value_domain_i),.head_i(prediction_head),.memory_candidate_i(value_prediction_candidate_i),"),
]

CONTROL = [
    rule("parameterize_module", "module cpu15_prediction_control #(parameter int WIDTH=6)(",
         "module cpu15_closure_prediction_control #(parameter int WIDTH=6,VP_ENTRIES=16,VP_THRESHOLD=2)("),
    rule("add_domain_input", "  input logic clk_i,rst_ni,enable_i,table_flush_i,\n",
         "  input logic clk_i,rst_ni,enable_i,table_flush_i,\n  input logic[15:0] domain_i,\n"),
    rule("retain_default_predictor_geometry", ".ENTRIES(16),.CONF_BITS(2),.THRESHOLD(2)",
         ".ENTRIES(VP_ENTRIES),.CONF_BITS(2),.THRESHOLD(VP_THRESHOLD)"),
    rule("tag_committed_training", ".train_pc_i(training_i.pc),.train_domain_i(16'b0)",
         ".train_pc_i(training_i.pc),.train_domain_i(domain_i)"),
    rule("assert_current_domain", "head_i.owner.hart==0&&head_i.owner.domain==0",
         "head_i.owner.hart==0&&head_i.owner.domain==domain_i"),
]

CORE = [
    rule("name_and_document_policy", "// Existing runtime configurations remain stable per run.\nmodule cpu15_runahead_core #(",
         "// Custom machine CSRs commit prediction policy and trust-domain changes at\n"
         "// the serialized architectural boundary. See policy-contract.md.\nmodule cpu15_closure_core #("),
    rule("retain_predictor_defaults", "  parameter bit PREFETCH_ENABLE=1\n",
         "  parameter int VP_ENTRIES=16,VP_THRESHOLD=2,\n  parameter bit PREFETCH_ENABLE=1\n"),
    rule("export_policy", "  input logic value_prediction_enable_i,runahead_enable_i,\n",
         "  input logic value_prediction_enable_i,runahead_enable_i,\n"
         "  output logic[15:0] policy_domain_o,\n  output logic[1:0] policy_control_o,\n"
         "  output logic policy_change_o,\n"),
    rule("expose_existing_counters",
         "  logic ra_barrier,ra_enter,ra_restore,ra_active,ra_redirect;\n",
         "  logic ra_barrier,ra_enter,ra_restore,ra_active,ra_redirect;\n"
         "  logic[63:0] policy_counters[12];\n  always_comb begin\n"
         "    policy_counters[0]=value_prediction_debug_o.predictions;\n"
         "    policy_counters[1]=value_prediction_debug_o.validations;\n"
         "    policy_counters[2]=value_prediction_debug_o.mismatches;\n"
         "    policy_counters[3]=value_prediction_debug_o.replays;\n"
         "    policy_counters[4]=value_prediction_debug_o.uses;\n"
         "    policy_counters[5]=ra_entries_q;\n    policy_counters[6]=ra_restores_q;\n"
         "    policy_counters[7]=ra_pseudos_q;\n    policy_counters[8]=ra_fills_q;\n"
         "    policy_counters[9]=ra_drops_q;\n"
         "    policy_counters[10]=value_prediction_debug_o.matched_values;\n"
         "    policy_counters[11]=value_prediction_debug_o.trains;\n  end\n"),
    rule("flush_on_committed_policy_change",
         "  assign value_table_flush=invalidate&&!(retired[0].valid&&!retired[0].trap&&\n"
         "    retired[0].insn[6:0]==7'h0f&&retired[0].insn[14:12]==0);",
         "  assign value_table_flush=policy_change_o||(invalidate&&!(retired[0].valid&&!retired[0].trap&&\n"
         "    retired[0].insn[6:0]==7'h0f&&retired[0].insn[14:12]==0));"),
    rule("select_policy_backend",
         "  cpu15_runahead_backend #(.WIDTH(WIDTH),.ENTRIES(ENTRIES),.INTEGER_REGS(INTEGER_REGS),.FP_REGS(FP_REGS),.BANKS(BANKS),.HART_ID(HART_ID)) backend(",
         "  cpu15_closure_backend #(.WIDTH(WIDTH),.ENTRIES(ENTRIES),.INTEGER_REGS(INTEGER_REGS),.FP_REGS(FP_REGS),.BANKS(BANKS),.HART_ID(HART_ID),\n"
         "    .VP_ENTRIES(VP_ENTRIES),.VP_THRESHOLD(VP_THRESHOLD)) backend("),
    rule("gate_value_prediction_and_pass_domain",
         "    .value_prediction_enable_i(value_prediction_enable_i&&!ra_barrier),.value_table_flush_i(value_table_flush),.value_epoch_i(reset_debug_o.warm_resets),",
         "    .value_prediction_enable_i(value_prediction_enable_i&&policy_control_o[0]&&!ra_barrier),.value_table_flush_i(value_table_flush),.value_epoch_i(reset_debug_o.warm_resets),.value_domain_i(policy_domain_o),"),
    rule("select_policy_service",
         "  cpu11_service #(.WIDTH(WIDTH),.HART_ID(HART_ID)) service(\n"
         "    .clk_i,.rst_ni(core_reset_no),.irq_i,.time_i,.fetch_valid_i(fetch_valid),.fetch_ready_o(fetch_ready),.fetch_req_i(fetch_req),",
         "  cpu15_closure_service #(.WIDTH(WIDTH),.HART_ID(HART_ID)) service(\n"
         "    .clk_i,.rst_ni(core_reset_no),.irq_i,.time_i,\n"
         "    .policy_domain_o,.policy_control_o,.policy_change_o,.policy_counters_i(policy_counters),.fetch_valid_i(fetch_valid),.fetch_ready_o(fetch_ready),.fetch_req_i(fetch_req),"),
    rule("gate_runahead_entry", "assign ra_scope=runahead_enable_i&&HART_ID==0",
         "assign ra_scope=runahead_enable_i&&policy_control_o[1]&&HART_ID==0"),
    rule("cancel_runahead_on_disable", "assign ra_cancel=admission_stop_o||irq_pending||!runahead_enable_i;",
         "assign ra_cancel=admission_stop_o||irq_pending||!runahead_enable_i||!policy_control_o[1];"),
    rule("select_disjoint_owner_adapter", "  cpu15_runahead_adapter #(.EXP_SLOTS(EXP_SLOTS),.HART_ID(HART_ID)) runahead_memory(",
         "  cpu15_closure_adapter #(.EXP_SLOTS(EXP_SLOTS),.HART_ID(HART_ID)) runahead_memory("),
]

ADAPTER = [
    rule("update_scope_comment", "// The unchanged admission ledger owns", "// The admission ledger owns"),
    rule("rename_module", "module cpu15_runahead_adapter #(", "module cpu15_closure_adapter #("),
    rule("embed_normal_owner_in_disjoint_generation_namespace",
         "    core_owner.parent.token=core_serial_q;core_owner.parent.generation=core_serial_q;",
         "    // Core service and exploration have disjoint owner namespaces: no 64-bit\n"
         "    // value equals its complement, while exploration generation equals token.\n"
         "    // Domain and physical tags are not reserved; all software domains are legal.\n"
         "    core_owner.parent.token=core_serial_q;core_owner.parent.generation=~core_serial_q;"),
    rule("allow_domains_while_asserting_exploration_namespace",
         "          assert(engine_context_i[23:8]==16'b0&&engine_sequence_i!=0)",
         "          assert(engine_owner.parent.generation==engine_owner.parent.token&&\n"
         "            engine_owner.parent.hart==HART_ID&&engine_sequence_i!=0)"),
]

PAIRS = [
    ("cores/cpu11/rtl/cpu11_service.sv", NEW + "cpu15_closure_service.sv", SERVICE),
    (OLD + "runahead_integrated/cpu15_runahead_backend.sv", NEW + "cpu15_closure_backend.sv", BACKEND),
    (OLD + "integrated/cpu15_prediction_control.sv", NEW + "cpu15_closure_prediction_control.sv", CONTROL),
    (OLD + "runahead_integrated/cpu15_runahead_core.sv", NEW + "cpu15_closure_core.sv", CORE),
    (OLD + "runahead_integrated/cpu15_runahead_adapter.sv", NEW + "cpu15_closure_adapter.sv", ADAPTER),
]


def analyze():
    previous_path = ROOT / "cores/cpu15/verification/wave3/evidence.json"
    previous = json.loads(previous_path.read_text())
    rows = []
    for original, changed, rules in PAIRS:
        old_bytes, new_bytes = (ROOT / original).read_bytes(), (ROOT / changed).read_bytes()
        old_sha = sha(old_bytes)
        if previous["source_hashes"].get(original) != old_sha:
            raise ValueError("Original is not the accepted archived input: " + original)
        candidate = old_bytes.decode()
        for step in rules:
            if candidate.count(step["before"]) != 1:
                raise ValueError("Ambiguous/missing reviewed source transformation: " + step["label"])
            candidate = candidate.replace(step["before"], step["after"], 1)
        if candidate.encode() != new_bytes:
            raise ValueError("Undeclared source change: " + changed)
        rows.append({"original": original, "original_sha256": old_sha, "derived": changed,
            "derived_sha256": sha(new_bytes), "exact_transform": True,
            "reviewed_transformations": [{"label": r["label"], "before_sha256": sha(r["before"].encode()),
                                          "after_sha256": sha(r["after"].encode())} for r in rules]})
    csr_path = NEW + "cpu15_policy_csr.sv"
    csr = (ROOT / csr_path).read_text()
    # These pinned guards are the premises of the documented induction. They
    # are source observations, not an independent RTL transition-system proof.
    premises = {
        "reset_policy": "if(!rst_ni)begin domain_q<=0;control_q<=2'b11;end",
        "guarded_update": "else if(policy_change_o)begin",
        "committed_machine_control": "assign policy_change_o=rst_ni&&custom_control&&write_i&&commit_i&&!custom_denied&&!trap_i;",
        "standard_csr_reads": ".read_i(read_i&&!custom_address),.write_i(write_i&&!custom_address)",
        "standard_csr_commit": ".commit_i(commit_i&&!custom_address),.wdata_i,.rdata_o(inherited_value)",
        "standard_csr_result": "assign illegal_o=custom_address?((read_i||write_i)&&custom_denied):inherited_illegal;",
        "standard_csr_data": "rdata_o=inherited_value;",
    }
    for name, expression in premises.items():
        if csr.count(expression) != 1:
            raise ValueError("Policy correspondence premise changed: " + name)
    return {"schema_version": 1, "cpu": 15, "scope": "reviewed_source_correspondence",
        "status": "pass", "claim": "exact_textual_delta_and_documented_mathematical_relation",
        "whole_core_formal_equivalence": False, "new_processor_executions": 0,
        "prior_certificate": {"path": str(previous_path.relative_to(ROOT)), "sha256": sha(previous_path.read_bytes())},
        "script_sha256": sha(Path(__file__).read_bytes()), "pairs": rows,
        "policy_wrapper": {"path": csr_path, "sha256": sha(csr.encode()),
                           "premises": {k: sha(v.encode()) for k, v in premises.items()}},
        "specialization": {"custom_csr_accesses": "none", "domain": 0, "control": 3,
                           "vp_entries": 16, "vp_threshold": 2,
                           "other_parameters": "identical_to_the_reused_archived_profile"},
        "owner_relation": {"normal": "(token=t,generation=t)->(token=t,generation=~t)",
                           "exploration": "identity_map; generation=token",
                           "within_class_equality": "preserved_because_token_and_all_other_identity_fields_are_preserved",
                           "cross_class_disjointness": "t=~t_has_no_boolean_bit_vector_solution",
                           "lifetime": "unchanged_nonreuse_and_exhaustion_contracts"},
        "limits": ["Does not grant new nonzero-domain or disabled-policy behavior from old tests.",
                   "Does not replace new integration tests for the added CSR path and owner namespace.",
                   "Does not prove finite identity allocation, arbitrary reset histories or unbounded progress.",
                   "Does not promote the original CPU15 graduation requirements."]}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--check", action="store_true", help="Validate the already recorded correspondence JSON")
    args = parser.parse_args()
    result = analyze()
    if args.check:
        if json.loads(OUTPUT.read_text()) != result:
            raise ValueError("Recorded correspondence differs from current reviewed source")
    else:
        OUTPUT.parent.mkdir(parents=True, exist_ok=True)
        OUTPUT.write_text(json.dumps(result, indent=2, sort_keys=True) + "\n")
    print("CPU15_SOURCE_CORRESPONDENCE_PASS pairs=" + str(len(result["pairs"])) +
          " new_processor_executions=0 whole_core_formal_equivalence=false")


if __name__ == "__main__":
    main()
