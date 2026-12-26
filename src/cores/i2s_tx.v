// i2s_tx.v – einfacher I2S-Sender (Stereo, 16 Bit je Kanal, MSB-first).
// Erzeugt BCLK (Bit-Takt) und LRCK (Word-/Kanal-Takt) selbst und serialisiert
// zwei 16-Bit-Samples (links/rechts) im I2S-Standardformat auf SD.
// LRCK low = linker Kanal, high = rechter Kanal (I2S). Samples werden am
// Frame-Anfang übernommen. Für einen echten DAC: bclk/lrck/sd an den I2S-DAC.
`default_nettype none

module i2s_tx #(parameter DIV = 4) (        // BCLK = clk / (2*DIV)
    input  wire        clk,
    input  wire        resetn,
    input  wire [15:0] sample_l,            // aktuelles linkes Sample
    input  wire [15:0] sample_r,            // aktuelles rechtes Sample
    output reg         bclk,
    output reg         lrck,
    output reg         sd,
    output reg         frame_stb            // 1-Takt-Puls am Frame-Anfang (neues Sample holen)
);
    reg [15:0] dcnt;      // Taktteiler für BCLK
    reg [5:0]  bitc;      // Bitzähler 0..31 (16 L + 16 R)
    reg [31:0] shreg;     // {L[15:0], R[15:0]} MSB-first

    initial begin bclk=0; lrck=0; sd=0; frame_stb=0; bitc=0; dcnt=0; shreg=0; end

    always @(posedge clk) begin
        frame_stb <= 1'b0;
        if (!resetn) begin
            bclk<=0; lrck<=0; sd<=0; bitc<=0; dcnt<=0; shreg<=0;
        end else begin
            if (dcnt != DIV-1) begin
                dcnt <= dcnt + 16'd1;
            end else begin
                dcnt <= 0;
                bclk <= ~bclk;
                if (bclk) begin                 // fallende BCLK-Flanke: nächstes Bit vorbereiten
                    if (bitc == 6'd0) begin      // Frame-Anfang: Samples laden
                        shreg <= {sample_l, sample_r};
                        frame_stb <= 1'b1;
                    end
                    sd   <= shreg[31];           // MSB zuerst
                    shreg<= {shreg[30:0], 1'b0};
                    lrck <= (bitc >= 6'd16);     // low = links, high = rechts
                    bitc <= (bitc == 6'd31) ? 6'd0 : bitc + 6'd1;
                end
            end
        end
    end
endmodule
