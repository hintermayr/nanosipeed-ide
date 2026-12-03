// plic.v – minimaler Platform-Level Interrupt Controller (PLIC) für M6.
// Ein Kontext (Hart0, M-Mode), Quellen 1..NSRC. Speicherabbildung (relativ zur
// Basis, an die Standardlayout-Offsets angelehnt):
//   0x000004+4*id : priority[id]            0x001000 : pending (Bits 1..NSRC)
//   0x002000      : enable  (Bits 1..NSRC)  0x200000 : threshold
//   0x200004      : claim (lesen) / complete (schreiben)
// Gateways: pending wird bei steigender Flanke der Quelle gesetzt und beim
// Claim gelöscht. meip = es existiert eine freigegebene, anstehende Quelle mit
// priority > threshold. Vereinfacht, aber für Claim/Complete funktional.
//
// NSRC = Anzahl der Interrupt-Quellen. Default 7 (so testet tb_m6 den vollen
// Resolver). Der Linux-SoC verdrahtet NUR Quelle 1 (UART-RX) -> dort NSRC=1:
// das verkürzt den kritischen Pfad massiv. Grund: der Prioritäts-Resolver
// (best_c) ist eine SERIELLE Vergleichskette über alle Quellen (jede Stufe
// prio[k] > bestp_c hängt von der vorigen ab). Bei NSRC=7 ist das die längste
// Kombinatorik im ganzen SoC und begrenzt die erreichbare Taktfrequenz
// (gerouteter Fmax ~47,7 MHz). Bei NSRC=1 bleibt ein einziger 3-Bit-Vergleich.
`default_nettype none

module plic #(
    parameter NSRC = 7
) (
    input  wire            clk,
    input  wire            resetn,
    input  wire            ren,        // 1-Takt-Lesestrobe (für Claim-Seiteneffekt)
    input  wire            wen,        // 1-Takt-Schreibstrobe
    input  wire [31:0]     addr,
    input  wire [31:0]     wdata,
    output reg  [31:0]     rdata,
    input  wire [NSRC:1]   src,        // externe Interrupt-Leitungen (Pegel)
    output wire            meip        // -> irq_ext
);
    reg [NSRC:1] pending, enable;
    reg [2:0]    prio [1:NSRC];
    reg [2:0]    threshold;
    reg [NSRC:1] src_q;
    integer k;
    wire [23:0] off = addr[23:0];

    // höchstpriore anstehende & freigegebene Quelle über Schwelle.
    // best_c = kombinatorische Auflösung (serielle NSRC-fach-Vergleichskette),
    // best = registriert. Das Registrieren zerschneidet den Pfad hinter dem
    // Resolver (best -> meip/Claim). Die 1-Takt-Latenz ist für level-basierte
    // Interrupts unkritisch. Mit NSRC=1 ist die Kette nur noch EIN Vergleich.
    reg [3:0] best_c; reg [2:0] bestp_c;
    reg [3:0] best;
    always @* begin
        best_c = 4'd0; bestp_c = 3'd0;
        for (k=1;k<=NSRC;k=k+1)
            if (pending[k] && enable[k] && (prio[k] > threshold) && (prio[k] > bestp_c))
                begin best_c = k[3:0]; bestp_c = prio[k]; end
    end
    assign meip = (best != 4'd0);

    initial begin pending=0; enable=0; threshold=0; src_q=0; best=0;
        for (k=1;k<=NSRC;k=k+1) prio[k]=0; end

    always @(posedge clk) begin
        if (!resetn) begin pending<=0; enable<=0; threshold<=0; src_q<=0; best<=0; end
        else begin
            best <= best_c;
            src_q <= src;
            for (k=1;k<=NSRC;k=k+1)
                if (src[k] && !src_q[k]) pending[k] <= 1'b1;   // steigende Flanke
            if (wen) begin
                if (off>=24'h000004 && (off[4:2]>=1) && (off[4:2]<=NSRC)) prio[off[4:2]] <= wdata[2:0];
                else if (off==24'h002000) enable    <= wdata[NSRC:1];
                else if (off==24'h200000) threshold <= wdata[2:0];
                // 0x200004 complete: kein Effekt (Gateway re-armt über Quellflanke)
            end
            if (ren && off==24'h200004 && best!=4'd0) pending[best] <= 1'b0; // Claim
        end
    end

    always @* begin
        rdata = 32'd0;
        if      (off==24'h001000) rdata = {{(31-NSRC){1'b0}}, pending, 1'b0};
        else if (off==24'h002000) rdata = {{(31-NSRC){1'b0}}, enable,  1'b0};
        else if (off==24'h200000) rdata = {29'd0, threshold};
        else if (off==24'h200004) rdata = {28'd0, best};
        else if (off>=24'h000004 && (off[4:2]>=1) && (off[4:2]<=NSRC)) rdata = {29'd0, prio[off[4:2]]};
    end
endmodule
