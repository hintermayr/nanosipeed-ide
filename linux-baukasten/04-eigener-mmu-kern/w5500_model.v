// w5500_model.v – Verhaltensmodell des WIZnet W5500 (nur fuer die SIMULATION).
// Bildet das SPI-Rahmenprotokoll nach: CS tief, dann [AddrHi][AddrLo][Control]
// [Daten...], CS hoch. Control-Byte: Bits[7:3]=BSB (Block-Select), Bit[2]=RWB
// (1=schreiben,0=lesen), Bits[1:0]=OM. VDM-Modus mit Adress-Auto-Increment.
// Genug Verhalten, um den SPI-Master + W5500-Treiber zu verifizieren:
//   - VERSIONR (Common-Block 0x0039) liefert 0x04 (der echte W5500-Wert),
//   - jede andere Adresse ist ein 256-Byte-Scratch-RAM (Lese-/Schreib-Loopback).
// SPI Mode 0: MOSI an steigender SCK-Flanke abtasten, MISO an fallender setzen.
`default_nettype none

module w5500_model (
    input  wire clk,
    input  wire cs_n,
    input  wire sck,
    input  wire mosi,
    output wire miso
);
    reg [7:0]  mem [0:255];
    reg [7:0]  ireg;         // einlaufendes Byte
    reg [7:0]  oreg;         // auslaufendes Byte (MISO)
    reg [2:0]  bc;           // Bitzaehler 0..7
    reg [2:0]  byi;          // Bytezaehler im Rahmen (0=AddrHi,1=AddrLo,2=Ctrl,>=3 Daten)
    reg [15:0] addr;
    reg        rwb;
    reg        skipshift;
    reg        psck;
    integer i;
    initial begin
        for (i=0;i<256;i=i+1) mem[i] = 8'h00;
        mem[8'h39] = 8'h04;      // VERSIONR
        bc=0; byi=0; oreg=0; ireg=0; skipshift=0; psck=0; addr=0; rwb=0;
    end

    assign miso = cs_n ? 1'b1 : oreg[7];

    // ein abgeschlossenes Byte verarbeiten; 'full' = gerade komplettiertes Byte
    task do_byte(input [7:0] full);
        begin
            case (byi)
                3'd0: addr[15:8] <= full;
                3'd1: addr[7:0]  <= full;
                3'd2: begin
                    rwb <= full[2];
                    if (!full[2]) begin oreg <= mem[addr[7:0]]; skipshift <= 1'b1; end  // Lesen: erstes Datenbyte laden
                end
                default: begin
                    if (rwb) mem[addr[7:0]] <= full;                 // Schreiben
                    else begin oreg <= mem[(addr[7:0]+8'd1)]; skipshift <= 1'b1; end  // naechstes Lesebyte
                    addr <= addr + 16'd1;                            // Auto-Increment (VDM)
                end
            endcase
            if (byi < 3'd3) byi <= byi + 3'd1;   // bei 3 saettigen: alle Datenbytes -> default-Zweig
        end
    endtask

    always @(posedge clk) begin
        psck <= sck;
        if (cs_n) begin
            bc <= 0; byi <= 0; skipshift <= 0;
        end else begin
            if (sck && !psck) begin                      // steigende Flanke: MOSI abtasten
                if (bc == 3'd7) begin do_byte({ireg[6:0], mosi}); bc <= 0; end
                else begin ireg <= {ireg[6:0], mosi}; bc <= bc + 3'd1; end
            end
            if (!sck && psck) begin                      // fallende Flanke: naechstes MISO-Bit
                if (skipshift) skipshift <= 1'b0;        // erstes Datenbit: oreg[7] steht schon
                else oreg <= {oreg[6:0], 1'b0};
            end
        end
    end
endmodule
