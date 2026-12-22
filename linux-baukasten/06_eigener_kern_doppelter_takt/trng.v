// trng.v - Hardware-Entropiequelle (True Random Number Generator) fuer den SSH-Seed.
//
// Prinzip: mehrere FREILAUFENDE Ring-Oszillatoren (ungerade Inverterketten) schwingen
// mit leicht unterschiedlichen, driftenden Frequenzen. Ihr Jitter gegen den stabilen
// Systemtakt ist physikalisch nicht vorhersagbar. Die Abtastwerte werden ver-XOR-t
// (roher Zufallsbit), ein Von-Neumann-Entzerrer entfernt die Verzerrung, und je 32
// entzerrte Bits bilden ein Entropiewort.
//
// WICHTIG: Der Ring-Oszillator ist eine KOMBINATORISCHE SCHLEIFE. Das laesst sich in
// einem Ereignis-Simulator (Icarus) nicht sinnvoll nachbilden (haengt / Delta-Zyklen),
// und die ENTROPIE-QUALITAET ist ueberhaupt nur am echten Silizium statistisch
// bewertbar. Mit `define SIM` wird der Oszillator durch ein LFSR ersetzt, damit die
// FSM/Register-Logik (das Rundherum) im Testbench pruefbar ist. Die Jitter-Physik
// selbst bleibt board-pendent.
//
// BEFUND (yosys 0.70, synth_gowin): als gewoehnliches RTL UEBERLEBT der Ring-
// Oszillator die offene Synthese NICHT. yosys meldet "Couldn't topologically sort
// cells" (kombinatorische Schleife), schneidet die Schleife auf ("not$..._Y used but
// has no driver") und optimiert die gesamte Folgelogik weg (nur I/O-Buffer bleiben).
// (* keep *) am Draht genuegt nicht. Fuer echtes Silizium muss der Ring aus HARTEN
// LUT1-Primitiven (mit keep/nocheck) instanziiert werden, und nextpnr-himbaechel muss
// die Schleife routen -> beides ist board-/vendor-flow-Arbeit, hier NICHT abschliessbar.
// Deshalb ist unten mit `define SIM ein LFSR-Ersatz vorgesehen: er macht die
// Entzerrer-/Sammel-FSM (das gesamte Rundherum) sim- UND synthetisierbar; die
// Jitter-Physik und die Entropie-QUALITAET bleiben am Board zu klaeren.

module trng #(
    parameter NOSC   = 8,     // Anzahl Ring-Oszillatoren
    parameter STAGES = 5      // Inverter je Ring (ungerade)
)(
    input  wire        clk,
    input  wire        resetn,
    input  wire        take,      // 1 Takt: aktuelles Wort abgeholt -> neues sammeln
    output reg  [31:0] rnd,       // zuletzt fertiggestelltes Entropiewort
    output reg         ready      // 1 = rnd gueltig
);
    // ---- Rohbit-Quelle ----
    wire raw_bit;

`ifdef SIM
    // Ersatz fuer die Simulation: ein LFSR liefert einen deterministischen "Rohstrom",
    // damit Entzerrer + Sammel-FSM pruefbar sind (KEINE echte Entropie!).
    reg [16:0] lfsr = 17'h1ace;
    always @(posedge clk) begin
        if (!resetn) lfsr <= 17'h1ace;
        else         lfsr <= {lfsr[15:0], lfsr[16] ^ lfsr[13]};
    end
    assign raw_bit = lfsr[0];
`else
    // Echte Ring-Oszillatoren. Jeder Ring: STAGES Inverter im Kreis -> schwingt frei.
    wire [NOSC-1:0] osc;
    genvar g, s;
    generate
        for (g = 0; g < NOSC; g = g + 1) begin : ring
            (* keep *) wire [STAGES-1:0] chain;
            assign chain[0] = ~chain[STAGES-1];
            for (s = 1; s < STAGES; s = s + 1) begin : inv
                assign chain[s] = ~chain[s-1];
            end
            // Abtasten mit dem Systemtakt (zwei FF gegen Metastabilitaet)
            reg s1, s2;
            always @(posedge clk) begin s1 <= chain[STAGES-1]; s2 <= s1; end
            assign osc[g] = s2;
        end
    endgenerate
    assign raw_bit = ^osc;    // XOR aller abgetasteten Oszillatorbits
`endif

    // ---- Von-Neumann-Entzerrer: Paare (b0,b1); 01->0, 10->1, sonst verwerfen ----
    reg        have_first;
    reg        first_bit;
    reg        vn_valid;      // 1 Takt: db_bit gueltig
    reg        db_bit;
    always @(posedge clk) begin
        vn_valid <= 1'b0;
        if (!resetn) begin
            have_first <= 1'b0;
        end else begin
            if (!have_first) begin
                first_bit  <= raw_bit;
                have_first <= 1'b1;
            end else begin
                have_first <= 1'b0;
                if (first_bit != raw_bit) begin
                    db_bit   <= first_bit;   // 10->1, 01->0
                    vn_valid <= 1'b1;
                end
                // first_bit==raw_bit -> verwerfen
            end
        end
    end

    // ---- 32 entzerrte Bits sammeln ----
    reg [31:0] acc;
    reg [5:0]  cnt;
    always @(posedge clk) begin
        if (!resetn) begin
            acc <= 32'b0; cnt <= 6'b0; ready <= 1'b0; rnd <= 32'b0;
        end else begin
            if (take) ready <= 1'b0;     // Wort abgeholt -> neu sammeln
            if (vn_valid) begin
                acc <= {acc[30:0], db_bit};
                if (cnt == 6'd31) begin
                    cnt   <= 6'b0;
                    rnd   <= {acc[30:0], db_bit};
                    ready <= 1'b1;
                end else begin
                    cnt <= cnt + 6'b1;
                end
            end
        end
    end
endmodule
