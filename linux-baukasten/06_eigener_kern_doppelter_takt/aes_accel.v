// aes_accel.v – speicher-gemappte AES-128-Kryptoeinheit fuer den SoC.
// Kapselt den verifizierten Blockkern src/cores/aes128.v als MMIO-Peripherie.
// Encrypt-only genuegt fuer SSH: AES-CTR und AES-GCM nutzen auch beim
// Entschluesseln NUR die Verschluesselungsfunktion (Keystream = AES(counter)).
//
// Registerkarte (relativ zur Basis, Big-Endian-Worte):
//   0x00..0x0C  KEY[0..3]     128-Bit-Schluessel (KEY0 = key[127:96]), schreibbar
//   0x10..0x1C  BLOCK[0..3]   128-Bit-Eingangsblock (Klartext / Counter), schreibbar
//   0x20        CTRL          Schreiben startet eine Blockverschluesselung
//   0x24        STATUS        Bit0=busy, Bit1=done
//   0x30..0x3C  OUT[0..3]     128-Bit-Ergebnis (Chiffrat / Keystream), lesbar
`default_nettype none

module aes_accel (
    input  wire        clk,
    input  wire        resetn,
    input  wire        wen,
    input  wire        ren,
    input  wire [31:0] addr,
    input  wire [31:0] wdata,
    output reg  [31:0] rdata
);
    wire [7:0] off = addr[7:0];

    reg [31:0] kw [0:3];      // KEY-Worte
    reg [31:0] bw [0:3];      // BLOCK-Worte
    reg        start;
    reg        busy_r, done_r;

    wire [127:0] key_bus   = {kw[0],kw[1],kw[2],kw[3]};
    wire [127:0] block_bus = {bw[0],bw[1],bw[2],bw[3]};
    wire         done_pulse;
    wire [127:0] ct_bus;

    aes128 u_core (
        .clk(clk), .start(start), .key(key_bus), .plaintext(block_bus),
        .done(done_pulse), .ciphertext(ct_bus));

    integer i;
    always @(posedge clk) begin
        start <= 1'b0;
        if (!resetn) begin
            busy_r <= 1'b0; done_r <= 1'b0;
            for (i=0;i<4;i=i+1) begin kw[i] <= 32'd0; bw[i] <= 32'd0; end
        end else begin
            if (wen) begin
                if      (off < 8'h10)  kw[off[3:2]] <= wdata;        // 0x00..0x0C
                else if (off < 8'h20)  bw[off[3:2]] <= wdata;        // 0x10..0x1C
                else if (off == 8'h20) begin start <= 1'b1; busy_r <= 1'b1; done_r <= 1'b0; end
            end
            if (done_pulse) begin busy_r <= 1'b0; done_r <= 1'b1; end
        end
    end

    always @* begin
        rdata = 32'd0;
        if      (off == 8'h24)                 rdata = {30'd0, done_r, busy_r};
        else if (off >= 8'h30 && off < 8'h40)  begin
            case (off[3:2])
                2'd0: rdata = ct_bus[127:96];  2'd1: rdata = ct_bus[95:64];
                2'd2: rdata = ct_bus[63:32];   2'd3: rdata = ct_bus[31:0];
            endcase
        end
    end
endmodule
