// sha256_accel.v – speicher-gemappte SHA-256-Kryptoeinheit fuer den SoC.
// Kapselt den verifizierten Blockkern src/cores/sha256.v als MMIO-Peripherie,
// damit Software (z.B. SSH: HMAC-SHA-256, Schluesselableitung, Host-Key-
// Fingerprints) die teure Hash-Runde in Hardware rechnen laesst statt ~65
// Takte/Runde * viele Runden in Firmware.
//
// Registerkarte (relativ zur Basis, Big-Endian-Worte wie der Kern):
//   0x00..0x3C  BLOCK[0..15]  Nachrichtenblock M0..M15 (512 Bit), schreibbar
//   0x40..0x5C  INIT[0..7]    Startzustand H0..H7: SHA-256-IV fuer den 1. Block,
//                             sonst der Hash des Vorblocks (Midstate-Verkettung)
//   0x60        CTRL          Schreiben startet EINE Blockrunde
//   0x64        STATUS        Bit0=busy, Bit1=done (seit letztem Start fertig)
//   0x80..0x9C  HASH[0..7]    Ergebnis H0..H7 (256 Bit), lesbar
//
// Mehrblock-Nachrichten: Software fuegt SHA-256-Padding an, faehrt die Bloecke
// nacheinander durch und uebergibt jeweils den vorigen HASH als neues INIT.
`default_nettype none

module sha256_accel (
    input  wire        clk,
    input  wire        resetn,
    input  wire        wen,        // 1-Takt-Schreibstrobe (Zugriff im Accel-Bereich)
    input  wire        ren,        // 1-Takt-Lesestrobe (hier nicht zwingend noetig)
    input  wire [31:0] addr,
    input  wire [31:0] wdata,
    output reg  [31:0] rdata       // kombinatorisch
);
    wire [7:0] off = addr[7:0];

    reg [31:0] blk [0:15];         // M0..M15
    reg [31:0] ini [0:7];          // H0..H7 (Startzustand)
    reg        start;
    reg        busy_r, done_r;

    wire [511:0] block_bus = {blk[0],blk[1],blk[2],blk[3],blk[4],blk[5],blk[6],blk[7],
                              blk[8],blk[9],blk[10],blk[11],blk[12],blk[13],blk[14],blk[15]};
    wire [255:0] init_bus  = {ini[0],ini[1],ini[2],ini[3],ini[4],ini[5],ini[6],ini[7]};
    wire         done_pulse;
    wire [255:0] hash_bus;

    sha256 u_core (
        .clk(clk), .start(start), .block(block_bus), .init(init_bus),
        .done(done_pulse), .hash(hash_bus));

    integer i;
    always @(posedge clk) begin
        start <= 1'b0;                        // Start ist nur 1 Takt breit
        if (!resetn) begin
            busy_r <= 1'b0; done_r <= 1'b0;
            for (i=0;i<16;i=i+1) blk[i] <= 32'd0;
            for (i=0;i<8;i=i+1)  ini[i] <= 32'd0;
        end else begin
            if (wen) begin
                if      (off < 8'h40)  blk[off[5:2]]          <= wdata;   // 0x00..0x3C
                else if (off < 8'h60)  ini[off[4:2]]          <= wdata;   // 0x40..0x5C
                else if (off == 8'h60) begin start <= 1'b1; busy_r <= 1'b1; done_r <= 1'b0; end
            end
            if (done_pulse) begin busy_r <= 1'b0; done_r <= 1'b1; end
        end
    end

    // Lese-Mux (kombinatorisch)
    always @* begin
        rdata = 32'd0;
        if      (off == 8'h64)          rdata = {30'd0, done_r, busy_r};
        else if (off >= 8'h80 && off < 8'hA0) begin
            case (off[4:2])
                3'd0: rdata = hash_bus[255:224];  3'd1: rdata = hash_bus[223:192];
                3'd2: rdata = hash_bus[191:160];  3'd3: rdata = hash_bus[159:128];
                3'd4: rdata = hash_bus[127:96];   3'd5: rdata = hash_bus[95:64];
                3'd6: rdata = hash_bus[63:32];    3'd7: rdata = hash_bus[31:0];
            endcase
        end
    end
endmodule
