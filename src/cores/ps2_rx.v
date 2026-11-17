// ps2_rx – PS/2-Empfänger (Tastatur/Maus) für die NanoSipeed IDE
// PS/2-Rahmen: Startbit (0), 8 Datenbits (LSB zuerst), ungerade Parität, Stopp (1).
// Das Gerät treibt ps2_clk/ps2_data (Open-Collector, 3V3 mit Pull-Up). Der Host
// tastet die Daten an der fallenden PS/2-Taktflanke ab. Liefert das Datenbyte +
// 1-Takt-Puls `valid`. Timeout setzt die Bitzählung zur Resynchronisierung zurück.
`default_nettype none

module ps2_rx (
    input  wire       clk,         // Systemtakt (z. B. 27 MHz)
    input  wire       ps2_clk,     // PS/2-Takt vom Gerät
    input  wire       ps2_data,    // PS/2-Daten vom Gerät
    output reg  [7:0] data,
    output reg        valid
);
    reg [1:0]  csync = 2'b11, dsync = 2'b11;
    reg        cprev = 1'b1;
    reg [10:0] sh = 0;
    reg [3:0]  cnt = 0;
    reg [15:0] tout = 0;

    initial begin data = 8'd0; valid = 1'b0; end

    wire [10:0] sh_next = {dsync[1], sh[10:1]};

    always @(posedge clk) begin
        valid <= 1'b0;
        csync <= {csync[0], ps2_clk};
        dsync <= {dsync[0], ps2_data};
        cprev <= csync[1];

        // Resynchronisierung bei Inaktivität
        if (cnt != 4'd0) tout <= tout + 16'd1; else tout <= 16'd0;
        if (&tout) cnt <= 4'd0;

        if (cprev && !csync[1]) begin          // fallende PS/2-Taktflanke
            tout <= 16'd0;
            sh <= sh_next;
            if (cnt == 4'd10) begin            // 11. Bit -> Rahmen komplett
                cnt <= 4'd0;
                if (sh_next[0] == 1'b0 && sh_next[10] == 1'b1) begin  // Start=0, Stopp=1
                    data  <= sh_next[8:1];
                    valid <= 1'b1;
                end
            end else cnt <= cnt + 4'd1;
        end
    end
endmodule
