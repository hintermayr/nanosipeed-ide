// periph_mac.v – memory-mapped Peripherie für den eigenen RISC-V-SoC:
// PWM, SPI-Master, I2C-Master und I2S-Sender (Cores aus src/cores).
//
// Registerkarte (Basis z. B. 0x0200_3000, off = addr[7:0]):
//   0x00 W  PWM_DUTY   [7:0]  Tastgrad 0..255 -> pwm_out
//   0x10 W  SPI_TX     [7:0]  Byte senden (startet Transfer)
//   0x14 R  SPI_STAT   Bit8=busy, [7:0]=zuletzt empfangenes Byte
//   0x20 W  I2C_ADDR   [6:0]  7-Bit-Slave-Adresse
//   0x24 W  I2C_WDATA  [7:0]  zu schreibendes Byte
//   0x28 W  I2C_CTRL   Bit0=start_wr, Bit1=start_rd
//   0x2C R  I2C_STAT   Bit9=ackerr, Bit8=busy, [7:0]=rdata
//   0x30 W  I2S_SAMPLE [15:0]=links, [31:16]=rechts
`default_nettype none

module periph_mac (
    input  wire        clk,
    input  wire        resetn,
    input  wire        wen,
    input  wire        ren,
    input  wire [31:0] addr,
    input  wire [31:0] wdata,
    output reg  [31:0] rdata,
    // Pins
    output wire        pwm_out,
    output wire        spi_sck, spi_mosi,
    input  wire        spi_miso,
    output wire        i2c_scl,
    inout  wire        i2c_sda,
    output wire        i2s_bclk, i2s_lrck, i2s_sd
);
    wire [7:0] off = addr[7:0];

    // ---- PWM ----
    reg [7:0] pwm_duty;
    pwm #(.BITS(8)) u_pwm (.clk(clk), .duty(pwm_duty), .out(pwm_out));

    // ---- SPI ----
    reg        spi_start; reg [7:0] spi_tx;
    wire [7:0] spi_rx; wire spi_busy;
    spi_master #(.DIV(8)) u_spi (.clk(clk), .start(spi_start), .tx(spi_tx), .rx(spi_rx),
        .busy(spi_busy), .sck(spi_sck), .mosi(spi_mosi), .miso(spi_miso));

    // ---- I2C ----
    reg        i2c_swr, i2c_srd; reg [6:0] i2c_addr; reg [7:0] i2c_wdata;
    wire [7:0] i2c_rdata; wire i2c_busy, i2c_ackerr;
    i2c_master #(.DIV(16)) u_i2c (.clk(clk), .start_wr(i2c_swr), .start_rd(i2c_srd),
        .addr(i2c_addr), .wdata(i2c_wdata), .rdata(i2c_rdata), .busy(i2c_busy),
        .ackerr(i2c_ackerr), .scl(i2c_scl), .sda(i2c_sda));

    // ---- I2S ----
    reg [15:0] i2s_l, i2s_r; wire i2s_fstb;
    i2s_tx #(.DIV(4)) u_i2s (.clk(clk), .resetn(resetn), .sample_l(i2s_l), .sample_r(i2s_r),
        .bclk(i2s_bclk), .lrck(i2s_lrck), .sd(i2s_sd), .frame_stb(i2s_fstb));

    always @(posedge clk) begin
        spi_start <= 1'b0; i2c_swr <= 1'b0; i2c_srd <= 1'b0;
        if (!resetn) begin
            pwm_duty<=0; spi_tx<=0; i2c_addr<=0; i2c_wdata<=0; i2s_l<=0; i2s_r<=0;
        end else if (wen) case (off)
            8'h00: pwm_duty  <= wdata[7:0];
            8'h10: begin spi_tx <= wdata[7:0]; spi_start <= 1'b1; end
            8'h20: i2c_addr  <= wdata[6:0];
            8'h24: i2c_wdata <= wdata[7:0];
            8'h28: begin i2c_swr <= wdata[0]; i2c_srd <= wdata[1]; end
            8'h30: begin i2s_l <= wdata[15:0]; i2s_r <= wdata[31:16]; end
            default: ;
        endcase
    end

    always @* begin
        case (off)
            8'h14: rdata = {23'b0, spi_busy, spi_rx};
            8'h2C: rdata = {22'b0, i2c_ackerr, i2c_busy, i2c_rdata};
            default: rdata = 32'd0;
        endcase
    end
endmodule
