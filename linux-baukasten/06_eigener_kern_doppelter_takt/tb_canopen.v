`timescale 1ns/1ps
`default_nettype none
// tb_canopen.v – CANopen-Slave (eigener RISC-V + can_mac) am gemeinsamen CAN-Bus
// mit einem TB-"Master" (can_tx/can_rx). Der Master wartet auf den Bootup, schickt
// NMT-Start und einen SDO-Read und prüft die Antworten des Knotens. "PASS n/n".
module tb_canopen;
    localparam DIV = 8;
    localparam NODE = 11'h00A;
    reg clk=0; always #5 clk=~clk;
    reg resetn=0; initial begin repeat(20) @(posedge clk); resetn=1; end

    // ---- CPU-Bus ----
    wire mem_valid, mem_instr; wire [31:0] mem_addr, mem_wdata; wire [3:0] mem_wstrb;
    reg mem_ready=0; reg [31:0] mem_rdata=0;
    rv32ima_mmu_core cpu(.clk(clk),.resetn(resetn),.mem_valid(mem_valid),.mem_instr(mem_instr),
        .mem_addr(mem_addr),.mem_wdata(mem_wdata),.mem_wstrb(mem_wstrb),
        .mem_ready(mem_ready),.mem_rdata(mem_rdata),.irq_timer(1'b0),.irq_soft(1'b0),.irq_ext(1'b0));

    wire access = mem_valid && !mem_ready;
    wire we = (mem_wstrb!=4'b0);
    wire is_ram  = (mem_addr < 32'h0008_0000);
    wire is_utx  = (mem_addr == 32'h0200_0008);
    wire is_ust  = (mem_addr == 32'h0200_000C);
    wire is_mtime= (mem_addr == 32'h0201_BFF8);
    wire is_can  = (mem_addr[31:12] == 20'h02002);

    // freilaufender mtime-Zähler
    reg [31:0] mtime=0; always @(posedge clk) mtime<=mtime+1;

    // ---- CAN-Controller des Knotens (DUT) ----
    wire dut_tx; wire [31:0] can_rdata;
    wire canbus;                              // wired-AND-Bus
    can_mac #(.DIV(DIV)) u_can(.clk(clk),.resetn(resetn),
        .wen(is_can&&access&&we),.ren(is_can&&access&&!we),.addr(mem_addr),.wdata(mem_wdata),
        .rdata(can_rdata),.can_tx_o(dut_tx),.can_rx_i(canbus));

    // ---- TB-Master ----
    reg mstart=0; reg [10:0] mid; reg [3:0] mdlc; reg [63:0] mdata;
    wire m_can, m_busy, m_done, m_bitstb;
    can_tx #(.DIV(DIV)) m_tx(.clk(clk),.rst(~resetn),.start(mstart),.id(mid),.dlc(mdlc),
        .data(mdata),.can(m_can),.busy(m_busy),.done(m_done),.bitstb(m_bitstb));
    wire [10:0] mrid; wire [3:0] mrdlc; wire [63:0] mrdata; wire mrvalid,mrcrcok,mrbusy;
    can_rx #(.DIV(DIV)) m_rx(.clk(clk),.rst(~resetn),.canrx(canbus),.rid(mrid),.rdlc(mrdlc),
        .rdata(mrdata),.valid(mrvalid),.crcok(mrcrcok),.busy(mrbusy));

    assign canbus = dut_tx & m_can;           // rezessiv=1, dominant=0

    // ---- RAM + UART-Print + mtime ----
    reg [31:0] ram[0:131071];
    initial $readmemh("firmware.hex", ram);
    wire [16:0] widx = mem_addr[18:2];
    always @(posedge clk) begin
        mem_ready<=1'b0;
        if (access) begin
            mem_ready<=1'b1;
            if (we) begin
                if (is_ram) begin
                    if(mem_wstrb[0]) ram[widx][7:0]<=mem_wdata[7:0];
                    if(mem_wstrb[1]) ram[widx][15:8]<=mem_wdata[15:8];
                    if(mem_wstrb[2]) ram[widx][23:16]<=mem_wdata[23:16];
                    if(mem_wstrb[3]) ram[widx][31:24]<=mem_wdata[31:24];
                end else if (is_utx) $write("%c", mem_wdata[7:0]);
                // CAN-Schreibzugriffe laufen über u_can (wen)
            end else begin
                if      (is_ram)   mem_rdata<=ram[widx];
                else if (is_can)   mem_rdata<=can_rdata;
                else if (is_ust)   mem_rdata<=32'd0;
                else if (is_mtime) mem_rdata<=mtime;
                else               mem_rdata<=32'd0;
            end
        end
    end

    // ---- Master-Ablauf + Prüfungen ----
    integer pass=0, total=0;
    task chk(input cond, input [127:0] name);
        begin total=total+1; if(cond) begin pass=pass+1; $display("  [ok] %0s",name); end
              else $display("  [FAIL] %0s",name); end
    endtask

    // Frames des Knotens einsammeln
    integer got_bootup=0, got_ophb=0, got_tpdo=0, got_sdoresp=0;
    reg [63:0] sdoresp_data;
    always @(posedge clk) if (mrvalid) begin
        $display("[BUS] id=0x%03x dlc=%0d data=0x%08x%08x crc=%b",
                 mrid, mrdlc, mrdata[63:32], mrdata[31:0], mrcrcok);
        if (mrid==11'h70A && (mrdata[7:0]==8'h00)) got_bootup=1;
        if (mrid==11'h70A && (mrdata[7:0]==8'h05)) got_ophb=1;
        if (mrid==11'h18A) got_tpdo=1;
        if (mrid==(11'h58A)) begin got_sdoresp=1; sdoresp_data=mrdata; end
    end

    // Master sendet (bus-idle-gegated) in Schritten
    reg [2:0] mstate=0; integer idle=0;
    always @(posedge clk) begin
        mstart<=1'b0;
        // Bus-Idle zählen (beide rezessiv, keiner sendet/empfängt)
        if (dut_tx && m_can && !mrbusy) idle<=idle+1; else idle<=0;
        if (resetn && !m_busy && idle>200) case(mstate)
            0: if (got_bootup) begin          // nach Bootup: SDO-Read 0x1000
                 mid<=11'h60A; mdlc<=8;
                 mdata<={32'h0,8'h00,8'h10,8'h00,8'h40}; // b0=0x40,idx=0x1000,sub0
                 mstart<=1'b1; mstate<=1; idle<=0;
               end
            1: if (got_sdoresp) begin          // dann NMT-Start
                 mid<=11'h000; mdlc<=2; mdata<={48'h0,NODE[7:0],8'h01};
                 mstart<=1'b1; mstate<=2; idle<=0;
               end
            2: if (got_ophb && got_tpdo) mstate<=3;  // fertig
            default: ;
        endcase
    end

    // Auswertung nach genug Zeit
    initial begin
        #4000000;
        $display("\n== CANopen-TB Auswertung ==");
        chk(got_bootup!=0,   "Bootup (0x70A, 0x00)");
        chk(got_sdoresp!=0,  "SDO-Response (0x58A)");
        chk(got_sdoresp && sdoresp_data[7:0]==8'h43, "SDO cmd=0x43 (4-Byte Upload)");
        chk(got_ophb!=0,     "Operational-Heartbeat (0x70A, 0x05)");
        chk(got_tpdo!=0,     "TPDO1 (0x18A)");
        $display("CANopen PASS %0d/%0d", pass, total);
        $finish;
    end
endmodule
