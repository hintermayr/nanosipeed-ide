# K1 – Code-Durchgang: der RV32I-Basiskern (`rv32i_core.v`)

Teil VIII zeigt die **echten Quelltexte** des Projekts, in verdauliche Stücke
zerlegt und kommentiert. Wir beginnen mit dem vollständigen RV32I-Kern
([Kapitel 7](07-rv32i-kern.md)) – hier siehst du *jede* Zeile und verstehst, wie ein
Prozessor wirklich gebaut ist.

## K1.1 Modulkopf und Speicherbus

```verilog
module rv32i_core (
    input  wire        clk,
    input  wire        resetn,
    output reg         mem_valid,
    output reg         mem_instr,
    output reg  [31:0] mem_addr,
    output reg  [31:0] mem_wdata,
    output reg  [3:0]  mem_wstrb,
    input  wire        mem_ready,
    input  wire [31:0] mem_rdata
);
```
Der Kern hat nur einen Takt, einen Reset und den **Speicherbus** im PicoRV32-Stil
([Kapitel 5](05-prozessor-grundlagen.md)): `mem_valid/addr/wdata/wstrb` raus,
`mem_ready/rdata` rein. `mem_instr` markiert einen Befehlsabruf (nützlich für
Caches/Debug). Mehr braucht eine CPU nach außen nicht.

## K1.2 Registerfile und Zustände

```verilog
    reg [31:0] regs [0:31];              // 32 Register à 32 Bit
    integer i;
    initial for (i = 0; i < 32; i = i + 1) regs[i] = 32'd0;
    wire [31:0] x_rs1, x_rs2;
    reg [31:0] pc;                       // Programmzähler
    reg [31:0] ir;                       // aktuelles Befehlswort
    localparam S_FETCH=0, S_FWAIT=1, S_EXEC=2, S_LWAIT=3, S_SWAIT=4;
    reg [2:0] state;
```
Das **Registerfile** ist ein Array (32 × 32 Bit). `pc` und `ir` sind der
Programmzähler und das Befehlsregister. Die **FSM** hat fünf Zustände (Fetch,
Fetch-Wait, Execute, Load-Wait, Store-Wait) – das Skelett aus [Kapitel 7](07-rv32i-kern.md).

## K1.3 Dekodierung – nur Bit-Auswahl

```verilog
    wire [6:0] opcode = ir[6:0];
    wire [4:0] rd     = ir[11:7];
    wire [2:0] f3     = ir[14:12];
    wire [4:0] rs1    = ir[19:15];
    wire [4:0] rs2    = ir[24:20];
    wire [6:0] f7     = ir[31:25];
    assign x_rs1 = (rs1==5'd0) ? 32'd0 : regs[rs1];
    assign x_rs2 = (rs2==5'd0) ? 32'd0 : regs[rs2];
```
Das **Decode** ist reine Verdrahtung – die Befehlsfelder werden aus `ir`
herausgeschnitten ([Kapitel 6](06-riscv-isa.md)). Beachte den `x0`-Trick: Register 0
liefert immer 0.

## K1.4 Die Immediate-Werte

```verilog
    wire [31:0] imm_i = {{20{ir[31]}}, ir[31:20]};
    wire [31:0] imm_s = {{20{ir[31]}}, ir[31:25], ir[11:7]};
    wire [31:0] imm_b = {{19{ir[31]}}, ir[31], ir[7], ir[30:25], ir[11:8], 1'b0};
    wire [31:0] imm_u = {ir[31:12], 12'd0};
    wire [31:0] imm_j = {{11{ir[31]}}, ir[31], ir[19:12], ir[20], ir[30:21], 1'b0};
```
Jedes Befehlsformat (I/S/B/U/J) setzt seine Konstante anders zusammen. `{{20{ir[31]}}
, ...}` wiederholt das Vorzeichenbit → korrekte **Vorzeichenerweiterung**. Die
krumme Bit-Verteilung bei `imm_b`/`imm_j` ist RISC-V-Spezifikation (sie erlaubt
einfacheres Hardware-Routing).

## K1.5 Die ALU

```verilog
    wire [4:0]  shamt  = (opcode==7'b0010011) ? ir[24:20] : x_rs2[4:0];
    wire [31:0] opnd_b = (opcode==7'b0010011) ? imm_i : x_rs2;   // OP-IMM vs OP
    reg  [31:0] alu;
    always @* begin
        case (f3)
            3'b000: alu = (opcode==7'b0110011 && f7[5]) ? (x_rs1 - x_rs2)
                                                        : (x_rs1 + opnd_b);   // ADD/SUB/ADDI
            3'b001: alu = x_rs1 << shamt;                                      // SLL/SLLI
            3'b010: alu = ($signed(x_rs1) < $signed(opnd_b)) ? 32'd1 : 32'd0;  // SLT/SLTI
            3'b011: alu = (x_rs1 < opnd_b) ? 32'd1 : 32'd0;                    // SLTU/SLTIU
            3'b100: alu = x_rs1 ^ opnd_b;                                      // XOR
            3'b101: alu = f7[5] ? ($signed(x_rs1) >>> shamt) : (x_rs1 >> shamt); // SRA/SRL
            3'b110: alu = x_rs1 | opnd_b;                                      // OR
            3'b111: alu = x_rs1 & opnd_b;                                      // AND
        endcase
    end
```
Das Rechenwerk ist ein **kombinatorischer `case`** über `f3` (funct3). Der zweite
Operand `opnd_b` ist bei OP-IMM die Konstante, bei OP das Register – so teilen sich
`ADDI` und `ADD` dieselbe Logik. `f7[5]` unterscheidet ADD/SUB bzw. SRL/SRA.
`$signed(...)` erzwingt vorzeichenbehaftetes Rechnen/Vergleichen.

## K1.6 Verzweigungsbedingungen

```verilog
    reg take_branch;
    always @* begin
        case (f3)
            3'b000: take_branch = (x_rs1 == x_rs2);                  // BEQ
            3'b001: take_branch = (x_rs1 != x_rs2);                  // BNE
            3'b100: take_branch = ($signed(x_rs1) <  $signed(x_rs2)); // BLT
            3'b101: take_branch = ($signed(x_rs1) >= $signed(x_rs2)); // BGE
            3'b110: take_branch = (x_rs1 <  x_rs2);                  // BLTU
            3'b111: take_branch = (x_rs1 >= x_rs2);                  // BGEU
        endcase
    end
```
Für jeden bedingten Sprung ein Vergleich. Das Ergebnis `take_branch` entscheidet
später, ob der PC zum Sprungziel oder auf PC+4 geht.

## K1.7 Speicherzugriff vorbereiten

```verilog
    wire [31:0] addr_ls = (opcode==7'b0100011) ? (x_rs1 + imm_s) : (x_rs1 + imm_i);
    wire [1:0]  boff    = addr_ls[1:0];
    reg  [31:0] st_wdata; reg [3:0] st_wstrb;
    always @* begin
        st_wdata = x_rs2; st_wstrb = 4'b0000;
        case (f3)
            3'b000: begin st_wdata = {4{x_rs2[7:0]}};  st_wstrb = (4'b0001 << boff); end        // SB
            3'b001: begin st_wdata = {2{x_rs2[15:0]}}; st_wstrb = boff[1] ? 4'b1100 : 4'b0011; end // SH
            default:begin st_wdata = x_rs2;            st_wstrb = 4'b1111; end                   // SW
        endcase
    end
```
Die **Lade-/Speicheradresse** = Basisregister + Immediate. `boff` sind die unteren
zwei Adressbits (Byte-Position im Wort). Beim Speichern eines Bytes (`SB`) wird der
Wert in alle vier Lanes kopiert (`{4{...}}`) und die **Byte-Maske** `st_wstrb` an die
richtige Position geschoben – so landet das Byte an der korrekten Stelle
([Kapitel 7](07-rv32i-kern.md)).

## K1.8 Geladene Daten aufbereiten

```verilog
    wire [7:0]  ld_b = mem_rdata[8*boff +: 8];
    wire [15:0] ld_h = boff[1] ? mem_rdata[31:16] : mem_rdata[15:0];
    reg  [31:0] ld_data;
    always @* begin
        case (f3)
            3'b000: ld_data = {{24{ld_b[7]}},  ld_b};   // LB  (vorzeichenerweitert)
            3'b001: ld_data = {{16{ld_h[15]}}, ld_h};   // LH
            3'b010: ld_data = mem_rdata;                // LW
            3'b100: ld_data = {24'd0, ld_b};            // LBU (null-erweitert)
            3'b101: ld_data = {16'd0, ld_h};            // LHU
        endcase
    end
```
Beim Laden wird das richtige Byte/Halbwort aus dem 32-Bit-Wort gezogen (`[8*boff +:
8]` ist Verilogs „ab Bit 8·boff, 8 Bit breit") und je nach Befehl vorzeichen- oder
null-erweitert.

## K1.9 Das Herz: die getaktete FSM

```verilog
    always @(posedge clk) begin
        if (!resetn) begin
            state <= S_FETCH; pc <= 32'd0; mem_valid <= 1'b0; mem_wstrb <= 4'b0;
        end else case (state)
            S_FETCH: begin
                mem_valid <= 1'b1; mem_instr <= 1'b1; mem_addr <= pc; mem_wstrb <= 4'b0;
                state <= S_FWAIT;
            end
            S_FWAIT: if (mem_ready) begin
                ir <= mem_rdata; mem_valid <= 1'b0; state <= S_EXEC;
            end
```
Beim **Reset** startet alles bei PC 0 im Fetch. `S_FETCH` legt den PC als Adresse an
und fordert einen Zugriff; `S_FWAIT` wartet auf `mem_ready` und übernimmt den Befehl
in `ir`. Das ist der Handshake aus [Vertiefung V1](V1-datenpfad-detail.md).

## K1.10 Execute

```verilog
            S_EXEC: begin
                wb_en = 1'b0; wb = 32'd0; npc = pc + 32'd4;
                case (opcode)
                    7'b0110111: begin wb = imm_u;      wb_en = 1'b1; end   // LUI
                    7'b0010111: begin wb = pc + imm_u; wb_en = 1'b1; end   // AUIPC
                    7'b0010011: begin wb = alu;        wb_en = 1'b1; end   // OP-IMM
                    7'b0110011: begin wb = alu;        wb_en = 1'b1; end   // OP
                    7'b1101111: begin wb = pc + 4; wb_en = 1'b1; npc = pc + imm_j; end          // JAL
                    7'b1100111: begin wb = pc + 4; wb_en = 1'b1; npc = (x_rs1 + imm_i) & ~1; end // JALR
                    7'b1100011: if (take_branch) npc = pc + imm_b;         // BRANCH
                    7'b0001111: ;   // FENCE  -> nop
                    7'b1110011: ;   // SYSTEM -> nop (kein CSR in M1)
                endcase
```
Hier wird der Befehl **ausgeführt**: `wb` ist der zurückzuschreibende Wert, `npc` der
nächste Programmzähler (Standard PC+4, bei Sprüngen anders). Jeder `opcode` setzt
diese Größen. Rechenbefehle übernehmen `alu`, Sprünge setzen `npc` und schreiben die
Rücksprungadresse. `FENCE`/`SYSTEM` sind in M1 noch No-Ops (CSRs kommen in M4).

```verilog
                if (opcode==7'b0000011) begin          // LOAD
                    mem_valid <= 1'b1; mem_addr <= addr_ls; mem_wstrb <= 4'b0;
                    state <= S_LWAIT;
                end else if (opcode==7'b0100011) begin // STORE
                    mem_valid <= 1'b1; mem_addr <= addr_ls;
                    mem_wdata <= st_wdata; mem_wstrb <= st_wstrb;
                    state <= S_SWAIT;
                end else begin
                    if (wb_en && rd != 5'd0) regs[rd] <= wb;
                    pc <= npc; state <= S_FETCH;
                end
            end
```
Lade-/Speicherbefehle starten einen **zweiten Buszugriff** und wechseln nach
`S_LWAIT`/`S_SWAIT`. Alle anderen Befehle schreiben hier das Ergebnis ins Register
(außer `x0`), setzen den PC und gehen zurück zum Fetch.

## K1.11 Load/Store abschließen

```verilog
            S_LWAIT: if (mem_ready) begin
                if (rd != 5'd0) regs[rd] <= ld_data;
                mem_valid <= 1'b0; pc <= pc + 32'd4; state <= S_FETCH;
            end
            S_SWAIT: if (mem_ready) begin
                mem_valid <= 1'b0; mem_wstrb <= 4'b0;
                pc <= pc + 32'd4; state <= S_FETCH;
            end
        endcase
    end
endmodule
```
`S_LWAIT` übernimmt die geladenen (aufbereiteten) Daten ins Zielregister, `S_SWAIT`
wartet nur die Schreib-Quittung ab. Danach PC+4, zurück zum Fetch – der Zyklus
beginnt von vorn.

## K1.12 Das war der ganze Prozessor

Das sind **~170 Zeilen Verilog** für eine vollständige RV32I-CPU. Kein Trick, keine
Black Box: ein Registerfile, eine ALU, etwas Decode-Logik und eine Zustandsmaschine.
Jede weitere Fähigkeit (M, A, CSRs, MMU) kommt als Erweiterung genau dieses Musters
hinzu – siehe die folgenden Code-Durchgänge.

---

*Weiter mit [K2 – Code-Durchgang: die SBI-Firmware](K2-code-sbi.md).*
