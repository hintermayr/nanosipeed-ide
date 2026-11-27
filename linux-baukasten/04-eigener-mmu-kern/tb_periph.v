`timescale 1ns/1ps
`default_nettype none
// tb_periph.v – Peripherie-Demo: eigener RISC-V + periph_mac (PWM/SPI/I2C/I2S).
// SPI im Loopback (miso<-mosi), I2C gegen ein Slave-Modell (ADR 0x50 -> 0xA5).
// Firmware prueft SPI/I2C selbst; der TB prueft PWM-Tastgrad und I2S-Aktivitaet.
module tb_periph;
    reg clk=0; always #5 clk=~clk;
    reg resetn=0; initial begin repeat(20) @(posedge clk); resetn=1; end

    wire mem_valid, mem_instr; wire [31:0] mem_addr, mem_wdata; wire [3:0] mem_wstrb;
    reg mem_ready=0; reg [31:0] mem_rdata=0;
    rv32ima_mmu_core cpu(.clk(clk),.resetn(resetn),.mem_valid(mem_valid),.mem_instr(mem_instr),
        .mem_addr(mem_addr),.mem_wdata(mem_wdata),.mem_wstrb(mem_wstrb),
        .mem_ready(mem_ready),.mem_rdata(mem_rdata),.irq_timer(1'b0),.irq_soft(1'b0),.irq_ext(1'b0));

    wire access = mem_valid && !mem_ready; wire we = (mem_wstrb!=4'b0);
    wire is_ram    = (mem_addr < 32'h0008_0000);
    wire is_utx    = (mem_addr == 32'h0200_0008);
    wire is_periph = (mem_addr[31:12] == 20'h02003);

    // Peripherie
    wire pwm_out, spi_sck, spi_mosi, i2c_scl, i2s_bclk, i2s_lrck, i2s_sd;
    wire spi_miso = spi_mosi;            // SPI-Loopback
    wire i2c_sda; pullup(i2c_sda);       // Open-Drain-Pullup
    wire [31:0] periph_rdata;
    periph_mac u_p(.clk(clk),.resetn(resetn),.wen(is_periph&&access&&we),.ren(is_periph&&access&&!we),
        .addr(mem_addr),.wdata(mem_wdata),.rdata(periph_rdata),
        .pwm_out(pwm_out),.spi_sck(spi_sck),.spi_mosi(spi_mosi),.spi_miso(spi_miso),
        .i2c_scl(i2c_scl),.i2c_sda(i2c_sda),.i2s_bclk(i2s_bclk),.i2s_lrck(i2s_lrck),.i2s_sd(i2s_sd));
    i2c_slave_model #(.ADDR(7'h50),.READVAL(8'hA5)) u_slv(.scl(i2c_scl),.sda(i2c_sda));

    // RAM + UART
    reg [31:0] ram[0:131071]; initial $readmemh("firmware.hex", ram);
    wire [16:0] widx = mem_addr[18:2]; integer done=0;
    always @(posedge clk) begin
        mem_ready<=1'b0;
        if (access) begin
            mem_ready<=1'b1;
            if (we) begin
                if (is_ram) begin
                    if(mem_wstrb[0]) ram[widx][7:0]<=mem_wdata[7:0];
                    if(mem_wstrb[1]) ram[widx][15:8]<=mem_wdata[15:8];
                    if(mem_wstrb[2]) ram[widx][23:16]<=mem_wdata[23:16];
                    if(mem_wstrb[3]) ram[widx][31:24]<=mem_wdata[31:24];
                end else if (is_utx) begin
                    if (mem_wdata[7:0]==8'h24) done=1; else $write("%c", mem_wdata[7:0]);
                end
            end else begin
                if      (is_ram)    mem_rdata<=ram[widx];
                else if (is_periph) mem_rdata<=periph_rdata;
                else                mem_rdata<=32'd0;
            end
        end
        if (done) begin end
    end

    // ---- TB-Beobachter: PWM-Tastgrad + I2S-Aktivitaet ----
    integer pwm_hi=0, pwm_tot=0, i2s_edges=0, bclk_edges=0;
    reg lrck_q=0, bclk_q=0;
    always @(posedge clk) if (resetn) begin
        // PWM: nach dem Setzen mitzaehlen (grob ueber den ganzen Lauf)
        pwm_tot<=pwm_tot+1; if (pwm_out) pwm_hi<=pwm_hi+1;
        lrck_q<=i2s_lrck; if (i2s_lrck!=lrck_q) i2s_edges<=i2s_edges+1;
        bclk_q<=i2s_bclk; if (i2s_bclk!=bclk_q) bclk_edges<=bclk_edges+1;
    end

    // Auf Sentinel warten, dann TB-Checks
    integer tpass=0, ttot=0;
    task tchk(input c, input [127:0] n); begin ttot=ttot+1; if(c) begin tpass=tpass+1; $display("  [ok] %0s",n); end else $display("  [FAIL] %0s",n); end endtask
    always @(posedge clk) if (done) begin
        $display("\n== TB-Peripherie-Checks ==");
        $display("  PWM: %0d/%0d high (~%0d%%)", pwm_hi, pwm_tot, (pwm_tot?100*pwm_hi/pwm_tot:0));
        tchk(pwm_hi>0 && pwm_hi<pwm_tot, "PWM schaltet (0<duty<100%)");
        tchk(i2s_edges>4,  "I2S LRCK toggelt (Frames laufen)");
        tchk(bclk_edges>20,"I2S BCLK toggelt");
        $display("TB-PASS %0d/%0d", tpass, ttot);
        $finish;
    end
    initial begin #30000000; $display("TIMEOUT"); $finish; end
endmodule
