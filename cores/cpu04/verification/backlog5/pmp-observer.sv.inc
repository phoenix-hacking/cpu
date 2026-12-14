  // An interval oracle uses (x XOR (x+1)) for the NAPOT mask, independently
  // of the DUT's trailing-bit loop. CSR proof establishes the high-address
  // mask assumed by this component's physical-address interface contract.
  logic [33:0] f_lo,f_hi,f_mask,f_first,f_end;
  logic f_found,f_expected,f_partial,f_denied_permission;
  integer f_selected;
  always_comb begin
    f_first={2'b0,address_i};f_end=f_first+{29'b0,bytes_i};
    f_found=0;f_expected=privilege_i==PRIV_M;f_selected=-1;
    f_partial=0;f_denied_permission=0;f_lo=0;f_hi=0;f_mask=0;
    for(integer e=0;e<PMP_ENTRIES;e=e+1)begin
      f_lo=0;f_hi=0;
      if(cfg_i[e][4:3]==1)begin
        f_lo=e==0 ? 0:{addr_i[e-1],2'b0};f_hi={addr_i[e],2'b0};
      end
      if(cfg_i[e][4:3]==2)begin f_lo={addr_i[e],2'b0};f_hi=f_lo+4;end
      if(cfg_i[e][4:3]==3)begin
        f_mask={2'b0,addr_i[e]}^({2'b0,addr_i[e]}+34'd1);
        f_lo=({2'b0,addr_i[e]}&~f_mask)<<2;
        f_hi=f_lo+((f_mask+34'd1)<<2);
      end
      if(!f_found&&cfg_i[e][4:3]!=0&&f_lo<f_hi&&f_first<f_hi&&f_end>f_lo)begin
        f_found=1;f_selected=e;
        f_partial=f_first<f_lo||f_end>f_hi;
        f_denied_permission=!(privilege_i==PRIV_M&&!cfg_i[e][7])&&
          !(execute_i ? cfg_i[e][2]:write_i ? cfg_i[e][1]:cfg_i[e][0]);
        f_expected=!f_partial&&!f_denied_permission;
      end
      assume(addr_i[e][31:30]==0);
    end
    if(bytes_i==0||f_end>34'h100000000)f_expected=0;
    proof_bad=0;proof_bad[0]=allow_o!=f_expected;
    proof_witness=0;
    proof_witness[0]=!f_found&&privilege_i==PRIV_U&&!allow_o&&bytes_i!=0;
    proof_witness[1]=!f_found&&privilege_i==PRIV_M&&allow_o;
    proof_witness[2]=f_found&&f_partial&&!allow_o&&privilege_i==PRIV_M;
    proof_witness[3]=f_found&&f_denied_permission&&!allow_o&&privilege_i==PRIV_M;
    proof_witness[4]=f_found&&f_selected==0&&allow_o;
    proof_witness[5]=f_found&&f_selected==PMP_ENTRIES-1&&allow_o;
    proof_witness[6]=f_found&&cfg_i[f_selected][4:3]==1&&allow_o;
    proof_witness[7]=f_found&&cfg_i[f_selected][4:3]==2&&allow_o;
    proof_witness[8]=f_found&&cfg_i[f_selected][4:3]==3&&allow_o;
    proof_witness[9]=f_end>34'h100000000&&!allow_o;
    proof_witness[10]=bytes_i==0&&!allow_o;
  end
