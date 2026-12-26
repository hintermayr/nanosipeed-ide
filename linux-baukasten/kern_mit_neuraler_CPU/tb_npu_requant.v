`timescale 1ns/1ps
`default_nettype none
// tb_npu_requant.v – prueft npu_requant.v bit-genau gegen die gemmlowp/TFLite-
// Referenzvektoren aus requant_vectors.txt (erzeugt von gen_requant_vectors.py).
module tb_npu_requant;
    reg signed [31:0] acc, bias, m0, out_zp;
    reg signed [6:0]  shift;
    wire signed [7:0] q;

    npu_requant dut(.acc(acc), .bias(bias), .m0(m0), .shift(shift), .out_zp(out_zp), .q(q));

    integer fd, code, errors, count;
    integer a_i, b_i, m_i, s_i, z_i, expq;

    initial begin
        errors = 0; count = 0;
        fd = $fopen("requant_vectors.txt", "r");
        if (fd == 0) begin $display("  FAIL requant_vectors.txt fehlt"); $finish; end
        while (!$feof(fd)) begin
            code = $fscanf(fd, "%d %d %d %d %d %d", a_i, b_i, m_i, s_i, z_i, expq);
            if (code == 6) begin
                acc = a_i; bias = b_i; m0 = m_i; shift = s_i[6:0]; out_zp = z_i;
                #1;
                count = count + 1;
                if (q !== expq[7:0]) begin
                    $display("  FAIL #%0d acc=%0d bias=%0d m0=%0d shift=%0d zp=%0d : q=%0d exp=%0d",
                             count, a_i, b_i, m_i, s_i, z_i, $signed(q), expq);
                    errors = errors + 1;
                end
            end
        end
        $fclose(fd);
        $display("  %0d Vektoren geprueft", count);
        if (errors == 0) $display("==> ALLE TESTS BESTANDEN");
        else             $display("==> %0d FEHLER", errors);
        $finish;
    end
endmodule
`default_nettype wire
