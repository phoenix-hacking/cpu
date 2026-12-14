(set-logic QF_BV)
(declare-fun operand () (_ BitVec 4))
(assert (not (= (bvsrem (concat #b0000000000000000000000000000 operand) #b00000000000000000000000000000101) (concat #b0000000000000000000000000000 (bvurem operand #b0101)))))
(check-sat)
