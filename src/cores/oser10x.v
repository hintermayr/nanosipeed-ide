// oser10x – kapselt den Gowin-OSER10 (10:1-Serializer, D0 zuerst).
// Für HDMI/TMDS: serialisiert ein 10-Bit-TMDS-Symbol pro Pixeltakt auf die
// doppelte Datenrate des Serialtakts (FCLK = 5x PCLK).
`default_nettype none

module oser10x (
    input  wire       pclk,
    input  wire       fclk,
    input  wire [9:0] d,
    output wire       q
);
    OSER10 #(.GSREN("false"), .LSREN("true")) u (
        .Q(q), .D0(d[0]), .D1(d[1]), .D2(d[2]), .D3(d[3]), .D4(d[4]),
        .D5(d[5]), .D6(d[6]), .D7(d[7]), .D8(d[8]), .D9(d[9]),
        .PCLK(pclk), .FCLK(fclk), .RESET(1'b0)
    );
endmodule
