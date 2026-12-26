// i2c_slave_model.v – minimales I2C-Slave-Modell für die Simulation.
// Reagiert auf eine feste 7-Bit-Adrese: ACKt Adresse + Schreibdaten, und liefert
// bei Lesezugriffen ein festes Byte (READVAL). Nur zur funktionalen Prüfung des
// I2C-Masters (kein vollständiges Timing-Modell).
`default_nettype none

module i2c_slave_model #(parameter [6:0] ADDR = 7'h50, parameter [7:0] READVAL = 8'hA5) (
    input  wire scl,
    inout  wire sda
);
    reg drive_low = 1'b0;          // wenn 1: SDA auf 0 ziehen (ACK oder Lese-0-Bit)
    assign sda = drive_low ? 1'b0 : 1'bz;

    reg [3:0] bitc = 0;
    reg [7:0] shin = 0;
    reg       rw   = 0;
    reg [3:0] st   = 0;            // 0=idle,1=addr,2=ack_addr,3=wdata,4=ack_w,5=rdata,6=ack_r
    reg [7:0] rdsh = READVAL;
    reg       sda_q = 1, scl_q = 1;

    // START/STOP erkennen (kombinatorisch über Flanken von SDA bei SCL=1)
    always @(*) ;

    always @(posedge scl or negedge scl) begin
    end

    // einfache, taktflankenbasierte Abtastung
    reg sda_s;
    always @(*) sda_s = sda;

    // START: SDA fällt während SCL high ; STOP: SDA steigt während SCL high
    always @(negedge sda) if (scl) begin st<=1; bitc<=0; shin<=0; drive_low<=0; end  // START
    always @(posedge sda) if (scl) begin st<=0; drive_low<=0; end                    // STOP

    // Datenbits an SCL-Flanken
    always @(posedge scl) begin
        case (st)
            1: begin shin<={shin[6:0], sda_s}; bitc<=bitc+1;      // Adresse einlesen
                     if (bitc==7) begin rw<=sda_s; st<=2; end end
            7: begin st<=3; bitc<=0; end                         // ACK-Takt ueberspringen
            3: begin shin<={shin[6:0], sda_s}; bitc<=bitc+1;      // Schreibdaten
                     if (bitc==7) st<=4; end
            default: ;
        endcase
    end
    always @(negedge scl) begin
        drive_low <= 1'b0;
        case (st)
            2: begin // ACK der Adresse, wenn sie passt
                 if (shin[7:1]==ADDR) begin drive_low<=1'b1;
                     if (rw) begin st<=5; bitc<=0; rdsh<=READVAL; end
                     else      begin st<=7; bitc<=0; end   // 7 = ACK-Takt ueberspringen
                 end else st<=0;
               end
            4: begin drive_low<=1'b1; st<=3; bitc<=0; end          // ACK Schreibbyte
            5: begin drive_low <= ~rdsh[7];                        // Lesebit ausgeben (MSB first)
                     rdsh<={rdsh[6:0],1'b0}; bitc<=bitc+1;
                     if (bitc==7) st<=6; end
            6: begin drive_low<=1'b0; st<=5; bitc<=0; rdsh<=READVAL; end  // Master-ACK abwarten
            default: ;
        endcase
    end
endmodule
