// pwm – einfacher 8-Bit-PWM-Generator für die NanoSipeed IDE
// Freilaufender Zähler; Ausgang high solange Zähler < duty. duty=0 -> dauerhaft 0,
// duty=255 -> ~255/256. PWM-Frequenz = clk / 256.
`default_nettype none

module pwm #(parameter BITS = 8) (
    input  wire            clk,
    input  wire [BITS-1:0] duty,
    output reg             out
);
    reg [BITS-1:0] cnt = 0;
    initial out = 1'b0;
    always @(posedge clk) begin
        cnt <= cnt + 1'b1;
        out <= (cnt < duty);
    end
endmodule
