// soc_pipe_busadapter.v – Ein-Port-Bus-Adapter fuer rv32ima_mmu_pipe.
//
// Der Kern hat ZWEI logische 1-Takt-Ports (imem_*, dmem_*) und nimmt an, dass
// imem_rdata/dmem_rdata im Freigabetakt (mem_wait=0) gueltig sind. Der SoC-Bus
// ist EIN valid/ready-Port mit variabler Latenz. Dieser Adapter serialisiert
// pro Pipeline-Schritt: erst den Datenzugriff (wenn dmem_valid), dann den Fetch,
// jeweils ueber den einen Bus; die Ergebnisse werden gepuffert und im Freigabe-
// takt gemeinsam an den Kern gelegt. `mem_wait` friert den Kern waehrenddessen.
//
// NACHWEIS der Korrektheit: der Adapter reproduziert EXAKT das Aussenverhalten
// des getakteten Lese-Speichers aus tb_pipe_wait (imem_rdata/dmem_rdata werden
// im Freigabetakt auf mem[Adresse-dieses-Schritts] aktualisiert) – nur ueber
// mehrere Bus-Takte auf einem Port. Da tb_pipe_wait gruen ist, muss das hier
// ebenfalls funktionieren; getestet in tb_pipe_soc.
`default_nettype none
module soc_pipe_busadapter (
    input  wire        clk,
    input  wire        rstn,
    // ---- Kern-Seite (zwei logische Ports) ----
    input  wire [31:0] imem_addr,
    input  wire        imem_valid,      // (immer 1; Platzhalter fuer spaetere Fetch-Unterdrueckung)
    output reg  [31:0] imem_rdata,
    input  wire [31:0] dmem_addr,
    input  wire [31:0] dmem_wdata,
    input  wire [3:0]  dmem_wstrb,
    input  wire        dmem_valid,
    output reg  [31:0] dmem_rdata,
    output wire        mem_wait,
    // ---- Physischer Ein-Port-Bus (zum Slave/SoC) ----
    output reg         bus_valid,
    output wire        bus_instr,       // 1 = Fetch (= SoC-mem_instr)
    output reg  [31:0] bus_addr,
    output reg  [31:0] bus_wdata,
    output reg  [3:0]  bus_wstrb,
    input  wire        bus_ready,
    input  wire [31:0] bus_rdata
);
    localparam S_DATA = 2'd0, S_FETCH = 2'd1, S_REL = 2'd2;
    reg [1:0]  st;
    reg [31:0] dhold, ihold;   // in diesem Schritt geholte Ergebnisse

    // mem_wait = 1 ausser im Freigabetakt (S_REL): dann advanced der Kern um
    // genau einen Pipeline-Schritt und uebernimmt die gepufferten Ergebnisse.
    assign mem_wait = (st != S_REL);
    assign bus_instr = (st == S_FETCH);   // Fetch-Phase -> mem_instr=1

    // Bus-Ansteuerung (kombinatorisch): im Datenschritt die Datentransaktion,
    // im Fetch-Schritt die Befehlsadresse (reiner Read).
    always @* begin
        bus_valid = 1'b0;
        bus_addr  = imem_addr;
        bus_wdata = 32'd0;
        bus_wstrb = 4'b0000;
        case (st)
            S_DATA: if (dmem_valid) begin           // nur bei echter Transaktion!
                        bus_valid = 1'b1;
                        bus_addr  = dmem_addr;
                        bus_wdata = dmem_wdata;
                        bus_wstrb = dmem_wstrb;
                    end
            S_FETCH: begin
                        bus_valid = 1'b1;
                        bus_addr  = imem_addr;
                        bus_wstrb = 4'b0000;        // Fetch = Read
                    end
            default: ;                              // S_REL: kein Buszugriff
        endcase
    end

    always @(posedge clk) begin
        if (!rstn) begin
            st <= S_DATA; imem_rdata <= 32'd0; dmem_rdata <= 32'd0;
            dhold <= 32'd0; ihold <= 32'd0;
        end else case (st)
            S_DATA:  if (!dmem_valid)      st <= S_FETCH;              // kein Datenzugriff -> weiter
                     else if (bus_ready) begin dhold <= bus_rdata; st <= S_FETCH; end
            S_FETCH: if (bus_ready) begin ihold <= bus_rdata; st <= S_REL; end
            S_REL:   begin                                            // Freigabetakt
                         imem_rdata <= ihold;
                         dmem_rdata <= dhold;
                         st <= S_DATA;                                // naechster Schritt
                     end
            default: st <= S_DATA;
        endcase
    end
endmodule
`default_nettype wire
