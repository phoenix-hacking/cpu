  logic f_past,f_held,f_mmioheld,f_active,f_previous_active;
  bus_req_t f_mem,f_mmio,f_request;
  logic [1:0] f_owner;
  logic [2:0] f_request_wait,f_response_wait;
  logic [3:0] f_rank,f_previous_rank;
  logic [2:0] f_bypassed[3];
  always_comb begin
    f_active=state_q!=BUS_IDLE;
    f_rank=0;
    if(state_q==BUS_ISSUE)f_rank=9-{1'b0,f_request_wait};
    if(state_q==BUS_WAIT||state_q==BUS_ERROR)f_rank=5-{1'b0,f_response_wait};
  end
  always_ff @(posedge clk_i)begin
    if(!rst_ni)begin
      f_past<=0;f_held<=0;f_mmioheld<=0;f_previous_active<=0;f_mem<='0;f_mmio<='0;f_request<='0;f_owner<=0;
      f_request_wait<=0;f_response_wait<=0;f_previous_rank<=0;
      for(integer m=0;m<3;m=m+1)f_bypassed[m]<=0;
    end else begin
      f_past<=1;f_held<=mem_req_o.valid&&!mem_req_ready_i;f_mem<=mem_req_o;
      f_mmioheld<=mmio_req_o.valid&&!mmio_req_ready_i;f_mmio<=mmio_req_o;
      if(state_q==BUS_IDLE&&found)begin f_request<=master_req_i[chosen];f_owner<=chosen;end
      f_request_wait<=state_q==BUS_ISSUE&&!fire ? f_request_wait+1'b1:0;
      f_response_wait<=(state_q==BUS_WAIT||state_q==BUS_ERROR)&&!done ? f_response_wait+1'b1:0;
      f_previous_rank<=f_rank;f_previous_active<=f_active;
      for(integer m=0;m<3;m=m+1)
        if(!master_req_i[m].valid||master_req_ready_o[m])f_bypassed[m]<=0;
        else if(done&&owner_q!=m)f_bypassed[m]<=f_bypassed[m]+1'b1;
    end
  end
  always_comb begin
    proof_bad=0;
    proof_bad[0]=rst_ni&&((master_req_ready_o!=0&&(master_req_ready_o&(master_req_ready_o-1'b1))!=0)||
      owner_q>2||round_robin_q>2||
      (state_q!=BUS_IDLE&&(request_q!=f_request||owner_q!=f_owner))||
      (mem_req_o.valid&&mmio_req_o.valid));
    proof_bad[1]=rst_ni&&((mem_req_o.valid&&owner_q==2&&!in_shared(mem_req_o.addr))||
      (mmio_req_o.valid&&owner_q==2)||
      (mem_req_o.valid&&mem_req_o.addr[1:0]!=0)||
      (mmio_req_o.valid&&mmio_req_o.addr[1:0]!=0));
    proof_bad[2]=rst_ni&&f_past&&((f_held&&(!mem_req_o.valid||mem_req_o!=f_mem))||
      (f_mmioheld&&(!mmio_req_o.valid||mmio_req_o!=f_mmio)));
    for(integer m=0;m<3;m=m+1)begin
      proof_bad[3]|=rst_ni&&master_rsp_o[m].valid&&(state_q==BUS_IDLE||state_q==BUS_ISSUE||owner_q!=m);
      proof_bad[4]|=rst_ni&&(f_bypassed[m]>2||
        (state_q==BUS_IDLE&&master_req_i[m].valid&&f_bypassed[m]==2&&chosen!=m)||
        (f_bypassed[m]==2&&(state_q!=BUS_IDLE||round_robin_q!=m))||
        (f_bypassed[m]==1&&state_q==BUS_IDLE&&round_robin_q==(m+1)%3)||
        (f_bypassed[m]==1&&state_q!=BUS_IDLE&&owner_q!=(m+2)%3));
    end
    proof_bad[5]=rst_ni&&(f_request_wait>3||f_response_wait>3||
      (f_active&&(f_rank==0||f_rank>9))||
      (f_previous_active&&!(f_rank<f_previous_rank)));
    proof_witness=0;
    proof_witness[0]=rst_ni&&f_past&&state_q==BUS_IDLE;
    proof_witness[1]=rst_ni&&mem_req_o.valid&&owner_q==0;
    proof_witness[2]=rst_ni&&mem_req_o.valid&&owner_q==1;
    proof_witness[3]=rst_ni&&mem_req_o.valid&&owner_q==2;
    proof_witness[4]=rst_ni&&state_q==BUS_ERROR&&owner_q==2;
    proof_witness[5]=rst_ni&&f_held;
    proof_witness[6]=rst_ni&&f_mmioheld;
    proof_witness[7]=rst_ni&&f_request_wait==3;
    proof_witness[8]=rst_ni&&f_response_wait==3;
    proof_witness[9]=rst_ni&&f_bypassed[0]==2&&master_req_ready_o[0];
    proof_witness[10]=rst_ni&&f_bypassed[1]==2&&master_req_ready_o[1];
    proof_witness[11]=rst_ni&&f_bypassed[2]==2&&master_req_ready_o[2];
  end
`ifdef BOUNDED_FAIRNESS
  always_comb if(rst_ni)begin
    assume(f_request_wait<3||fire);
    assume(f_response_wait<3||done);
  end
`endif
