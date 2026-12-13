  bit [63:0] ram[4][1<<21];
  cpu21_pkg::cmd_t cmd[4][2];
  logic [63:0] rd[4][2];
  cpu21_history::history hist[4][2];
  int columns,refresh,write_beats;
  int hits[4];
  initial begin
    for(int d=0;d<4;d++) for(int c=0;c<2;c++) hist[d][c]=new();
  end
  int ram_cycle;
  always @(posedge clk) if(!rst_n || !boot) ram_cycle=0; else begin
    ram_cycle++;
    for(int d=0;d<4;d++) for(int c=0;c<2;c++) begin
      cpu21_history::fault_t failure;
      cpu21_pkg::cmd_t beat;
      int word_index;
      beat=cmd[d][c];
      failure=hist[d][c].observe(ram_cycle,beat);
      if(failure!=cpu21_history::OK) $fatal(1,"TIMING d=%0d c=%0d %s",d,c,failure.name());
      if(beat.op==cpu21_pkg::REF) refresh++;
      if(beat.op inside {cpu21_pkg::READ,cpu21_pkg::WRITE}) begin
        word_index=cpu21_history::physical(c,beat,'{1,1,0,1,0,4,128,8})/8;
        if(beat.key.domain!=2'(d) || beat.mask!=8'hff) $fatal(1,"COLUMN");
        if(beat.op==cpu21_pkg::WRITE) begin ram[d][word_index]=beat.data;write_beats++;end
        else rd[d][c]<=ram[d][word_index];
        columns++;hits[d]++;
      end
    end
  end
