# CPU15 external tag namespace induction

The actual guard's wider next-tag counter does not wrap before a
certified recycle. A fresh tag cannot equal a retained live tag:
every retained allocation is below the next counter, and exhausted
transport cannot send. Qualified recycle requires no live tag and no
current response; a held acknowledgement blocks allocations. The
same-edge fresh match and stale nonmatching response paths are
preserved.

The source-bound induction covers one, two, seven and 65,536 tags
(24 exclusions and 12 allowed controls). The numeric namespace is
intentionally reused after certification; the proof does not replace
the external provider's guarantee that a certified old response
cannot reappear, or cover arbitrary reset and program schedules.

    python3 check.py /path/to/exact-candidate /path/to/z3 /path/to/output
