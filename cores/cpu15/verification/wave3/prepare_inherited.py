#!/usr/bin/env python3
"""Run unchanged inherited and value-prediction programs on the new core."""
import hashlib
from pathlib import Path
ROOT = Path(__file__).resolve().parents[4]
ORIGIN = ROOT / "cores/cpu15/verification/wave2/cpu15_disabled_inherited_tb.sv"
TARGET = Path(__file__).with_name("cpu15_runahead_disabled_inherited_tb.sv")
ORIGIN_SHA = "addd14ae049e5da42c82a49935aa2bbc2f95b8e5fb4697978a26491314ce302a"
PREDICTION_ORIGIN = ROOT / "cores/cpu15/verification/wave2/cpu15_integrated_tb.sv"
PREDICTION_TARGET = Path(__file__).with_name("cpu15_runahead_inherited_prediction_tb.sv")
PREDICTION_SHA = "92d66e1b4b584b7f799e9d7a3406821de65437cad68fd9158eda16f9eefd6b46"


def transform(text):
    assert hashlib.sha256(text.encode()).hexdigest() == ORIGIN_SHA
    edits = [
        ("module cpu15_disabled_inherited_tb #(", "module cpu15_runahead_disabled_inherited_tb #("),
        ("  cpu15_core #(", "  cpu15_runahead_core #("),
        (".value_prediction_enable_i(1'b0),.value_prediction_debug_o(),.value_prediction_use_o(),",
         ".value_prediction_enable_i(1'b0),.value_prediction_debug_o(),.value_prediction_use_o(),\n"
         "    .runahead_enable_i(1'b0),.runahead_debug_o(),.runahead_pseudo_o(),\n"
         "    .runahead_checkpoint_o(),.runahead_restore_o(),.runahead_admit_o(),\n"
         "    .runahead_send_o(),.runahead_response_o(),.runahead_architectural_o(),"),
        ("CPU15_W2_INHERITED_BEGIN", "CPU15_W3_INHERITED_BEGIN"),
        ("CPU15_W2_INHERITED_PASS", "CPU15_W3_INHERITED_PASS"),
    ]
    for old, new in edits:
        assert text.count(old) == 1, old
        text = text.replace(old, new)
    return text


def transform_prediction(text):
    assert hashlib.sha256(text.encode()).hexdigest() == PREDICTION_SHA
    edits = [
        ("module cpu15_integrated_tb #(", "module cpu15_runahead_inherited_prediction_tb #("),
        ("  cpu15_core #(", "  cpu15_runahead_core #("),
        (".predictive_enable_i(1'b1),.value_prediction_enable_i(value_prediction_enable),",
         ".predictive_enable_i(1'b1),.value_prediction_enable_i(value_prediction_enable),\n"
         "    .runahead_enable_i(1'b0),.runahead_debug_o(),.runahead_pseudo_o(),\n"
         "    .runahead_checkpoint_o(),.runahead_restore_o(),.runahead_admit_o(),\n"
         "    .runahead_send_o(),.runahead_response_o(),.runahead_architectural_o(),"),
        ("CPU15_W2_BEGIN", "CPU15_W3_PREDICTION_INHERITED_BEGIN"),
        ("CPU15_W2_PASS", "CPU15_W3_PREDICTION_INHERITED_PASS"),
    ]
    for old, new in edits:
        assert text.count(old) == 1, old
        text = text.replace(old, new)
    return text


def validate():
    assert TARGET.read_text() == transform(ORIGIN.read_text()), "Inherited checker transformation changed"
    assert PREDICTION_TARGET.read_text() == transform_prediction(PREDICTION_ORIGIN.read_text()), "Inherited prediction checker transformation changed"


if __name__ == "__main__":
    TARGET.write_text(transform(ORIGIN.read_text()))
    PREDICTION_TARGET.write_text(transform_prediction(PREDICTION_ORIGIN.read_text()))
    validate()
    print("CPU15_W3_INHERITED_ADAPTER source=" + ORIGIN_SHA)
    print("CPU15_W3_PREDICTION_ADAPTER source=" + PREDICTION_SHA)
