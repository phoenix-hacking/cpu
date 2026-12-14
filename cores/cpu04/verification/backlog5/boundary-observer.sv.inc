  // Composition boundary: the actual permission modules feed the actual
  // production cache request ports. Authorized old dirty data may drain after
  // a trap; denial forbids admitting a *new* CPU demand at either cache.
  logic f_iowner,f_downer,f_iline,f_dline;
  logic [31:0] f_iaddress,f_daddress;
  always_ff @(posedge clk_i or negedge rst_ni)begin
    if(!rst_ni)begin f_iowner<=0;f_downer<=0;f_iline<=0;f_dline<=0;f_iaddress<=0;f_daddress<=0;end
    else begin
      if(engine.icache.req_valid_i&&engine.icache.req_ready_o)begin
        f_iowner<=ifetch_access.valid&&ifetch_result.allow;
        f_iline<=iline_result.allow&&iline_result.cacheable;
        f_iaddress<=engine.icache.req_addr_i;
      end
      if(engine.dcache.req_valid_i&&engine.dcache.req_ready_o)begin
        f_downer<=data_access.valid&&data_result.allow;
        f_dline<=dline_result.allow&&dline_result.cacheable;
        f_daddress<=engine.dcache.req_addr_i;
      end
    end
  end
  always_comb begin
    proof_bad=0;
    proof_bad[0]=rst_ni&&(
      (engine.icache.req_valid_i&&(!ifetch_access.valid||!ifetch_result.allow||!ifetch_allow))||
      (engine.dcache.req_valid_i&&(!data_access.valid||!data_result.allow||!data_allow))||
      (engine.icache.req_valid_i&&engine.icache.req_cacheable_i&&(!iline_result.allow||!iline_allow))||
      (engine.dcache.req_valid_i&&engine.dcache.req_cacheable_i&&(!dline_result.allow||!dline_allow)));
    proof_bad[1]=rst_ni&&(
      (engine.icache.state_q>10)||(engine.dcache.state_q>10)||
      (engine.icache.state_q==2)||(engine.icache.state_q==3)||
      (engine.icache.maintenance_q&&engine.icache.state_q!=9&&engine.icache.state_q!=10)||
      (!engine.icache.maintenance_q&&(engine.icache.state_q==9||engine.icache.state_q==10))||
      (engine.dcache.maintenance_q&&engine.dcache.state_q!=2&&engine.dcache.state_q!=3&&engine.dcache.state_q!=9&&engine.dcache.state_q!=10)||
      (!engine.dcache.maintenance_q&&(engine.dcache.state_q==9||engine.dcache.state_q==10))||
      ((engine.icache.state_q==4||engine.icache.state_q==5)&&!engine.icache.owner_cacheable_q)||
      (!engine.dcache.maintenance_q&&engine.dcache.state_q>=2&&engine.dcache.state_q<=5&&!engine.dcache.owner_cacheable_q)||
      ((engine.icache.state_q==6||engine.icache.state_q==7)&&engine.icache.owner_cacheable_q)||
      ((engine.dcache.state_q==6||engine.dcache.state_q==7)&&engine.dcache.owner_cacheable_q)||
      (!engine.icache.maintenance_q&&engine.icache.state_q!=4'd0&&
        (!f_iowner||engine.icache.owner_addr_q!=f_iaddress||(engine.icache.owner_cacheable_q&&!f_iline)))||
      (!engine.dcache.maintenance_q&&engine.dcache.state_q!=4'd0&&
        (!f_downer||engine.dcache.owner_addr_q!=f_daddress||(engine.dcache.owner_cacheable_q&&!f_dline)))||
      (engine.icache.bus_req_valid_o&&!engine.icache.maintenance_q&&(!f_iowner||engine.icache.owner_addr_q!=f_iaddress))||
      (engine.dcache.bus_req_valid_o&&!engine.dcache.maintenance_q&&(!f_downer||engine.dcache.owner_addr_q!=f_daddress))||
      (engine.icache.bus_req_valid_o&&engine.icache.debug_o.refill&&!f_iline)||
      (engine.dcache.bus_req_valid_o&&engine.dcache.debug_o.refill&&!f_dline));
    proof_witness=0;
    proof_witness[0]=rst_ni&&engine.icache.req_valid_i&&engine.icache.req_ready_o;
    proof_witness[1]=rst_ni&&engine.dcache.req_valid_i&&engine.dcache.req_ready_o;
    proof_witness[2]=rst_ni&&ifetch_access.valid&&!ifetch_result.allow;
    proof_witness[3]=rst_ni&&data_access.valid&&!data_result.allow;
    proof_witness[4]=rst_ni&&engine.icache.bus_req_valid_o&&engine.icache.debug_o.refill;
    proof_witness[5]=rst_ni&&engine.dcache.bus_req_valid_o&&engine.dcache.debug_o.refill;
  end
