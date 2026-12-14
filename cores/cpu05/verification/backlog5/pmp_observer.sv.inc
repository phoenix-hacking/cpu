  always_comb begin
    logic [65:0] first,last,base,size,encoded,lower,upper;
    logic selected,reference_allow,permission;
    // Reduced protection table: both entries retain arbitrary full-width
    // addresses/configurations; all later entries are disabled.
    for(int j=2;j<PMP_ENTRIES;j++)assume(cfg_i[j][4:3]==0);
    first={2'b0,address_i};last=first+{61'b0,bytes_i}-1;
    selected=0;reference_allow=privilege_i==PRIV_M;lower=0;upper=0;
    for(int k=0;k<PMP_ENTRIES;k++)begin
      encoded={12'b0,addr_i[k]};base=encoded<<2;size=0;
      case(cfg_i[k][4:3])
        1:begin lower=k==0?66'd0:({12'b0,addr_i[(k+15)%16]}<<2);upper=base;end
        2:begin lower=base;upper=base+4;end
        3:begin size=((encoded+1)&~encoded)<<3;lower=base&~(size-1);upper=lower+size;end
        default:begin lower=0;upper=0;end
      endcase
      permission=(execute_i&&cfg_i[k][2])||(!execute_i&&write_i&&cfg_i[k][1])||(!execute_i&&!write_i&&cfg_i[k][0])||(privilege_i==3&&!cfg_i[k][7]);
      if(!selected&&cfg_i[k][4:3]!=0&&upper>lower&&first<upper&&last>=lower)begin
        selected=1;reference_allow=first>=lower&&last<upper&&permission;
      end
    end
    if(bytes_i==0||first[65:56]!=0||last>=66'h100000000000000)reference_allow=0;
    proof_bad=0;proof_bad[0]=allow_o!=reference_allow;
    proof_witness=0;
    proof_witness[0]=allow_o&&privilege_i==PRIV_U;
    proof_witness[1]=!allow_o&&selected;
    proof_witness[2]=allow_o&&privilege_i==PRIV_M;
    proof_witness[3]=allow_o&&execute_i;
  end
