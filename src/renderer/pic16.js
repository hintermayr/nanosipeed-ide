'use strict';
// In eine IIFE gekapselt (siehe pic8.js): vermeidet Kollision der top-level `const`
// (OPCODES/EXAMPLES/assemble/...) mit pic8.js/project.js im gemeinsamen Script-Scope,
// die sonst window.Pic16 fehlen liess und app.js abstuerzen liess.
(function () {
/*
 * PIC16 – Assembler + Hilfsgeneratoren für den 16-Bit-Mikrocontroller.
 * Instruktionswort (32 bit): [31:24]=Opcode, [15:0]=Operand (16-bit Literal/Adresse).
 * Bit-Befehle: Operand = (bit<<8) | file. Muss zu src/cores/pic16.v passen.
 */

const OPCODES = {
  NOP: 0x00, MOVLW: 0x01, MOVWF: 0x02, MOVF: 0x03, ADDLW: 0x04,
  ADDWF: 0x05, SUBLW: 0x06, SUBWF: 0x07, ANDLW: 0x08, IORLW: 0x09,
  XORLW: 0x0A, INCF: 0x0B, DECF: 0x0C, GOTO: 0x0D, BZ: 0x0E,
  BNZ: 0x0F, BC: 0x10, BNC: 0x11, CALL: 0x12, RET: 0x13,
  CLRW: 0x14, CLRF: 0x15, HALT: 0x16,
  BSF: 0x17, BCF: 0x18, BTFSS: 0x19, BTFSC: 0x1A, RLF: 0x1B, RRF: 0x1C,
  RETI: 0x1D,
};
const NO_OPERAND = new Set(['NOP', 'RET', 'CLRW', 'HALT', 'RETI']);
const BIT_OPS = new Set(['BSF', 'BCF', 'BTFSS', 'BTFSC']);
const SYMBOLS = {
  GPIO_OUT: 0x10, GPIO_IN: 0x11, TMR: 0x12, UART_TX: 0x13, UART_ST: 0x14,
  UART_RX: 0x15, UART_RST: 0x16, INTCON: 0x17,
  SPI_DATA: 0x28, SPI_ST: 0x29, SPI_CS: 0x2A,
  I2C_ADDR: 0x30, I2C_DATA: 0x31, I2C_CMD: 0x32, I2C_ST: 0x33, PWM_DUTY: 0x34,
  IRQ_PER: 0x35,
  SD_CTRL: 0x36, SD_BLKL: 0x37, SD_BLKH: 0x38, SD_DATA: 0x39, SD_IDX: 0x3A,
  CAN_ID: 0x18, CAN_DLC: 0x19, CAN_D0: 0x1A, CAN_D1: 0x1B, CAN_D2: 0x1C,
  CAN_D3: 0x1D, CAN_CTRL: 0x1E,
  CAN_RSTAT: 0x20, CAN_RID: 0x21, CAN_RDLC: 0x22, CAN_RD0: 0x23,
  CAN_RD1: 0x24, CAN_RD2: 0x25, CAN_RD3: 0x26,
};

function assemble(src) {
  const rawLines = String(src || '').split(/\r?\n/);
  const insns = [];
  const labels = {};
  let addr = 0;
  for (let n = 0; n < rawLines.length; n++) {
    let line = rawLines[n].replace(/;.*$/, '').trim();
    if (!line) continue;
    const lm = line.match(/^([A-Za-z_]\w*)\s*:\s*(.*)$/);
    if (lm) {
      if (labels[lm[1]] != null) return { ok: false, error: `Label „${lm[1]}“ doppelt (Zeile ${n + 1})` };
      labels[lm[1]] = addr;
      line = lm[2].trim();
      if (!line) continue;
    }
    const parts = line.split(/\s+/);
    const mnem = parts[0].toUpperCase();
    if (OPCODES[mnem] == null) return { ok: false, error: `Unbekannter Befehl „${parts[0]}“ (Zeile ${n + 1})` };
    const rest = line.slice(parts[0].length).trim();
    const args = rest ? rest.split(/[\s,]+/).filter(Boolean) : [];
    insns.push({ mnem, args, line: n + 1 });
    addr++;
    if (addr > 256) return { ok: false, error: 'Programm zu groß (max. 256 Befehle).' };
  }

  const words = [];
  for (const ins of insns) {
    let operand = 0;
    if (NO_OPERAND.has(ins.mnem)) {
      operand = 0;
    } else if (BIT_OPS.has(ins.mnem)) {
      if (ins.args.length < 2) return { ok: false, error: `${ins.mnem} erwartet „f, bit“ (Zeile ${ins.line})` };
      const rf = resolve(ins.args[0], labels);
      const rb = resolve(ins.args[1], labels);
      if (rf.error) return { ok: false, error: `${rf.error} (Zeile ${ins.line})` };
      if (rb.error) return { ok: false, error: `${rb.error} (Zeile ${ins.line})` };
      operand = (((rb.value & 15) << 8) | (rf.value & 0xff)) & 0xffff;
    } else {
      const r = resolve(ins.args[0], labels);
      if (r.error) return { ok: false, error: `${r.error} (Zeile ${ins.line})` };
      operand = r.value;
    }
    words.push((((OPCODES[ins.mnem] & 0xff) << 24) | (operand & 0xffff)) >>> 0);
  }

  const prog = words.slice();                 // reine Programmwörter (ohne Padding)
  const map = insns.map((ins) => ins.line);   // Befehlsadresse -> Quellzeile (1-basiert)
  while (words.length < 256) words.push(0);
  const hex = words.map((w) => (w >>> 0).toString(16).padStart(8, '0')).join('\n') + '\n';
  return { ok: true, hex, words: insns.length, prog, map, labels };
}

function resolve(tok, labels) {
  if (tok == null || tok === '') return { value: 0 };
  const t = tok.trim();
  if (SYMBOLS[t] != null) return { value: SYMBOLS[t] };
  if (labels[t] != null) return { value: labels[t] };
  if (/^0x[0-9a-fA-F]+$/.test(t)) return { value: parseInt(t, 16) & 0xffff };
  if (/^\d+$/.test(t)) {
    const v = parseInt(t, 10);
    if (v > 65535) return { error: `Operand ${v} > 65535` };
    return { value: v };
  }
  return { error: `Unbekannter Operand „${tok}“` };
}

function cst() {
  const C = [];
  C.push('// PIC16 Constraints – Tang Nano 20K (NanoSipeed IDE)');
  C.push('IO_LOC  "clk27" 4;');
  C.push('IO_PORT "clk27" IO_TYPE=LVCMOS33;');
  ['15', '16', '17', '18', '19', '20'].forEach((p, i) => {
    C.push(`IO_LOC  "led[${i}]" ${p};`);
    C.push(`IO_PORT "led[${i}]" IO_TYPE=LVCMOS33 DRIVE=8;`);
  });
  C.push('IO_LOC  "btn[0]" 88;\nIO_PORT "btn[0]" IO_TYPE=LVCMOS33;');
  C.push('IO_LOC  "btn[1]" 87;\nIO_PORT "btn[1]" IO_TYPE=LVCMOS33;');
  // UART an der On-Board-USB-Brücke (BL616): TX=69, RX=70 – so empfängt der
  // Bootloader Programme direkt über das USB-Kabel.
  C.push('IO_LOC  "uart" 69;\nIO_PORT "uart" IO_TYPE=LVCMOS33;');
  C.push('IO_LOC  "uartrx" 70;\nIO_PORT "uartrx" IO_TYPE=LVCMOS33 PULL_MODE=UP;');
  C.push('IO_LOC  "can" 72;\nIO_PORT "can" IO_TYPE=LVCMOS33;');
  C.push('IO_LOC  "canrx" 71;\nIO_PORT "canrx" IO_TYPE=LVCMOS33 PULL_MODE=UP;');
  C.push('IO_LOC  "sck" 73;\nIO_PORT "sck" IO_TYPE=LVCMOS33;');
  C.push('IO_LOC  "mosi" 74;\nIO_PORT "mosi" IO_TYPE=LVCMOS33;');
  C.push('IO_LOC  "miso" 75;\nIO_PORT "miso" IO_TYPE=LVCMOS33 PULL_MODE=UP;');
  C.push('IO_LOC  "spics" 76;\nIO_PORT "spics" IO_TYPE=LVCMOS33;');
  C.push('IO_LOC  "i2c_scl" 77;\nIO_PORT "i2c_scl" IO_TYPE=LVCMOS33 PULL_MODE=UP;');
  C.push('IO_LOC  "i2c_sda" 79;\nIO_PORT "i2c_sda" IO_TYPE=LVCMOS33 PULL_MODE=UP OPEN_DRAIN=ON;');
  C.push('IO_LOC  "pwm_out" 80;\nIO_PORT "pwm_out" IO_TYPE=LVCMOS33 DRIVE=8;');
  // microSD-Slot (SPI-Modus) des Tang Nano 20K
  C.push('IO_LOC  "sd_sck" 83;\nIO_PORT "sd_sck" IO_TYPE=LVCMOS33;');
  C.push('IO_LOC  "sd_mosi" 82;\nIO_PORT "sd_mosi" IO_TYPE=LVCMOS33;');
  C.push('IO_LOC  "sd_miso" 84;\nIO_PORT "sd_miso" IO_TYPE=LVCMOS33 PULL_MODE=UP;');
  C.push('IO_LOC  "sd_cs" 81;\nIO_PORT "sd_cs" IO_TYPE=LVCMOS33;');
  return C.join('\n') + '\n';
}

function testbench(cycles) {
  cycles = Math.max(100, parseInt(cycles || 12000, 10));
  return [
    '`timescale 1ns/1ps',
    'module tb;',
    '  reg clk27 = 0;',
    "  reg [1:0] btn = 2'b11;",
    '  wire [5:0] led; wire uart; wire can; wire sck; wire mosi; wire spics;',
    '  wire i2c_scl; wire pwm_out; wire [7:0] i2c_cap;',
    '  wire i2c_sda; pullup(i2c_sda);   // I2C Open-Drain mit Pull-Up',
    '  wire sd_sck, sd_mosi, sd_cs; wire sd_miso;   // SD-Karte (SPI) mit Modell',
    '  // Loopback: CAN und UART auf sich selbst, SPI MISO=MOSI, I2C-Slave 0x50, SD-Modell',
    '  pic16_top dut (.clk27(clk27), .led(led), .btn(btn),',
    '    .uart(uart), .uartrx(uart), .can(can), .canrx(can),',
    '    .sck(sck), .mosi(mosi), .miso(mosi), .spics(spics),',
    '    .i2c_scl(i2c_scl), .i2c_sda(i2c_sda), .pwm_out(pwm_out),',
    '    .sd_sck(sd_sck), .sd_mosi(sd_mosi), .sd_miso(sd_miso), .sd_cs(sd_cs));',
    '  i2c_slave_sim #(.ADDR(7\'h50), .RDATA(8\'h5C)) i2cs (.scl(i2c_scl), .sda(i2c_sda), .wr_capture(i2c_cap));',
    '  sd_model sdcard (.clk(clk27), .cs(sd_cs), .sck(sd_sck), .mosi(sd_mosi), .miso(sd_miso));',
    '  always #18.5 clk27 = ~clk27;',
    '  initial begin',
    '    $dumpfile("sim.vcd");',
    '    $dumpvars(1, tb);',
    '    $dumpvars(1, dut);',
    `    repeat (${cycles}) @(posedge clk27);`,
    '    $finish;',
    '  end',
    'endmodule',
    '',
    '// I2C-Slave-Modell (nur Simulation): ACKt Adresse 0x50, liefert RDATA beim Lesen',
    'module i2c_slave_sim #(parameter [6:0] ADDR = 7\'h50, parameter [7:0] RDATA = 8\'h5C)',
    '   (input wire scl, inout wire sda, output reg [7:0] wr_capture);',
    '  reg drive0 = 1\'b0; assign sda = drive0 ? 1\'b0 : 1\'bz;',
    '  reg [3:0] bitc = 0; reg [7:0] sh = 0; reg [2:0] st = 0; reg [7:0] rsh = 0;',
    '  initial wr_capture = 8\'h00;',
    '  always @(negedge sda) if (scl) begin st<=1; bitc<=0; drive0<=0; end',
    '  always @(posedge sda) if (scl) begin st<=0; drive0<=0; end',
    '  always @(posedge scl) if (st==1 || st==3) begin sh<={sh[6:0], (sda===1\'b1)}; bitc<=bitc+1; end',
    '  always @(negedge scl) case (st)',
    '    1: if (bitc==8) begin if (sh[7:1]==ADDR) begin drive0<=1; st<=2; end else st<=0; end',
    '    2: begin drive0<=0;',
    '         if (sh[0]) begin rsh<={RDATA[6:0],1\'b0}; drive0<=~RDATA[7]; bitc<=1; st<=5; end',
    '         else begin bitc<=0; st<=3; end end',
    '    3: if (bitc==8) begin wr_capture<=sh; drive0<=1; st<=4; end',
    '    4: begin drive0<=0; bitc<=0; st<=3; end',
    '    5: if (bitc==8) begin drive0<=0; st<=6; end',
    '       else begin drive0<=~rsh[7]; rsh<={rsh[6:0],1\'b0}; bitc<=bitc+1; end',
    '    6: begin drive0<=0; st<=0; end',
    '  endcase',
    'endmodule',
    '',
  ].join('\n');
}

const EXAMPLES = [
  {
    id: 'counter16', name: '16-Bit-Zähler auf LEDs',
    code: `; 16-Bit-Zähler, untere 6 Bit auf den LEDs
        CLRF  0
loop:   MOVF  0
        MOVWF GPIO_OUT
        MOVLW 8
        MOVWF 1
del:    DECF  1
        BNZ   del
        INCF  0
        GOTO  loop
`,
  },
  {
    id: 'cansend', name: 'CAN-Frame senden (ID 0x123)',
    code: `; Ein CAN-Frame senden: ID 0x123, 2 Byte (0xAB, 0xCD)
        MOVLW 0x123
        MOVWF CAN_ID
        MOVLW 2
        MOVWF CAN_DLC
        MOVLW 0xCDAB     ; Byte0=0xAB, Byte1=0xCD
        MOVWF CAN_D0
        MOVLW 1
        MOVWF CAN_CTRL   ; Senden auslösen
done:   BSF   GPIO_OUT, 0   ; LED0 = fertig
        GOTO  done
`,
  },
  {
    id: 'canloop', name: 'CAN zyklisch senden',
    code: `; Zyklisch senden; Zähler als ID, Taster-Status als Datenbyte
        CLRF  0
loop:   MOVF  0
        MOVWF CAN_ID       ; ID = Zähler
        MOVLW 1
        MOVWF CAN_DLC
        MOVF  GPIO_IN
        MOVWF CAN_D0       ; Datenbyte0 = Taster
        MOVLW 1
        MOVWF CAN_CTRL     ; senden
        MOVF  0
        MOVWF GPIO_OUT     ; Zähler auf LEDs
        MOVLW 40
        MOVWF 1
w:      DECF  1
        BNZ   w
        INCF  0
        GOTO  loop
`,
  },
  {
    id: 'canrecv', name: 'CAN empfangen (Loopback)',
    code: `; Sendet ein Frame (ID 0x123, Byte0=0x2A) und zeigt das per Loopback
; empfangene Byte0 auf den LEDs. LED5 leuchtet, wenn die CRC stimmt.
        MOVLW 0x123
        MOVWF CAN_ID
        MOVLW 1
        MOVWF CAN_DLC
        MOVLW 0x0A
        MOVWF CAN_D0
        MOVLW 1
        MOVWF CAN_CTRL      ; senden
wait:   MOVF  CAN_RSTAT
        ANDLW 1
        BZ    wait          ; auf Empfang warten
        MOVF  CAN_RD0
        MOVWF GPIO_OUT      ; empfangenes Byte0 auf die LEDs (0x0A)
        BTFSC CAN_RSTAT, 1  ; CRC ok?
        BSF   GPIO_OUT, 5   ; ja -> LED5 an
        MOVLW 0
        MOVWF CAN_RSTAT     ; Flag löschen
done:   GOTO  done
`,
  },
  {
    id: 'spi', name: 'SPI: Byte senden (Loopback)',
    code: `; SPI-Transfer: 0xA5 senden; im Loopback (MISO=MOSI) kommt 0xA5 zurück.
        MOVLW 0
        MOVWF SPI_CS        ; Chip-Select aktiv (low)
        MOVLW 0xA5
        MOVWF SPI_DATA      ; Transfer starten
        NOP
        NOP
wait:   MOVF  SPI_ST
        ANDLW 1
        BNZ   wait          ; warten bis busy = 0
        MOVLW 1
        MOVWF SPI_CS        ; Chip-Select inaktiv (high)
        MOVF  SPI_DATA      ; empfangenes Byte (0xA5)
        MOVWF GPIO_OUT      ; untere 6 Bit auf die LEDs (0x25)
done:   GOTO  done
`,
  },
  {
    id: 'serial', name: 'Seriell senden + empfangen (Loopback)',
    code: `; UART: 'A' (0x41) senden; per Loopback (uartrx=uart) wieder empfangen
; und das empfangene Byte auf die LEDs legen.
        MOVLW 0x41
        MOVWF UART_TX       ; senden
rwait:  MOVF  UART_RST
        ANDLW 1
        BZ    rwait          ; auf Empfang warten
        MOVF  UART_RX
        MOVWF GPIO_OUT      ; empfangenes Byte auf die LEDs (0x41 -> 0x01)
        MOVLW 0
        MOVWF UART_RST      ; Flag löschen
done:   GOTO  done
`,
  },
  {
    id: 'i2c', name: 'I²C: schreiben + lesen (Slave 0x50)',
    code: `; I2C: Byte 0x3C an Gerät 0x50 schreiben, danach 1 Byte lesen.
; Das Sim-Slave-Modell liefert 0x5C -> LEDs zeigen 0x5C & 0x3F = 0x1C.
        MOVLW 0x50
        MOVWF I2C_ADDR
        MOVLW 0x3C
        MOVWF I2C_DATA
        MOVLW 1
        MOVWF I2C_CMD       ; Schreiben starten
        NOP
        NOP
w1:     MOVF  I2C_ST
        ANDLW 1
        BNZ   w1            ; warten bis busy = 0
        MOVLW 2
        MOVWF I2C_CMD       ; Lesen starten
        NOP
        NOP
w2:     MOVF  I2C_ST
        ANDLW 1
        BNZ   w2
        MOVF  I2C_DATA      ; gelesenes Byte
        MOVWF GPIO_OUT      ; auf die LEDs
done:   GOTO  done
`,
  },
  {
    id: 'irq', name: 'Timer-Interrupt (ISR zählt LEDs)',
    code: `; Timer-Interrupt: die ISR erhöht bei jedem Interrupt den LED-Zähler.
; Die ISR liegt auf Adresse 1 (ISR_VECTOR). IRQ_PER legt die Periode fest
; (IRQ_PER*256 Takte). 0x8000 ≈ 3 Interrupts/s auf dem Board; für die
; Simulation einen kleinen Wert nehmen (z. B. 2).
        GOTO  main
isr:    INCF  0            ; Adresse 1 = ISR-Vektor
        MOVF  0
        MOVWF GPIO_OUT     ; Zähler auf die LEDs
        BCF   INTCON, 7    ; Interrupt-Flag T0IF löschen
        RETI
main:   CLRF  0
        MOVLW 0x8000
        MOVWF IRQ_PER      ; Interrupt-Periode
        BSF   INTCON, 1    ; Timer-Interrupt freigeben (T0IE)
        BSF   INTCON, 0    ; globale Interrupts an (GIE)
spin:   GOTO  spin         ; Hauptschleife – die Arbeit macht die ISR
`,
  },
  {
    id: 'sd', name: 'SD-Karte: Block schreiben + lesen',
    code: `; SD-Karte (SPI): initialisieren, Block 0 mit Muster (0,1,2,...) füllen und
; schreiben, danach zurücklesen. Byte 10 landet auf den LEDs (= 0x0A).
; LED5 leuchtet bei Fehler. Simulation braucht viele Zyklen (SD ist langsam);
; der eigentliche Nutzen ist auf echter Hardware mit eingesteckter Karte.
        MOVLW 1
        MOVWF SD_CTRL       ; Init starten
iw:     MOVF  SD_CTRL
        ANDLW 1
        BNZ   iw            ; warten bis busy = 0
        ; Puffer mit Muster füllen (512 Byte: 0,1,2,...)
        MOVLW 0
        MOVWF SD_IDX
        CLRF  2             ; Musterbyte
        MOVLW 512
        MOVWF 1             ; Zähler
fill:   MOVF  2
        MOVWF SD_DATA       ; buffer[ptr++] = Muster
        INCF  2
        DECF  1
        BNZ   fill
        ; Block 0 schreiben
        CLRF  3
        MOVF  3
        MOVWF SD_BLKL
        MOVWF SD_BLKH
        MOVLW 4
        MOVWF SD_CTRL       ; bit2 = schreiben
ww:     MOVF  SD_CTRL
        ANDLW 1
        BNZ   ww
        ; Block 0 lesen
        MOVLW 2
        MOVWF SD_CTRL       ; bit1 = lesen
rw:     MOVF  SD_CTRL
        ANDLW 1
        BNZ   rw
        MOVLW 10
        MOVWF SD_IDX        ; Pufferzeiger auf Byte 10
        MOVF  SD_DATA
        MOVWF GPIO_OUT      ; buffer[10] (= 0x0A) auf die LEDs
        BTFSC SD_CTRL, 2    ; Fehler?
        BSF   GPIO_OUT, 5   ; ja -> LED5
done:   GOTO  done
`,
  },
  {
    id: 'pwm', name: 'PWM: Tastgrad einstellen',
    code: `; PWM-Ausgang mit ~50% Tastgrad (128/256). Taster erhöht/senkt den Wert.
        MOVLW 128
        MOVWF 0            ; aktueller Tastgrad in Register 0
loop:   MOVF  0
        MOVWF PWM_DUTY     ; Tastgrad ausgeben
        BTFSC GPIO_IN, 0   ; Taster 0 gedrückt?
        INCF  0            ; ja -> heller
        BTFSC GPIO_IN, 1   ; Taster 1 gedrückt?
        DECF  0            ; ja -> dunkler
        MOVLW 60
        MOVWF 1
d:      DECF  1
        BNZ   d            ; kleine Entprell-/Schrittpause
        GOTO  loop
`,
  },
];

window.Pic16 = { OPCODES, assemble, cst, testbench, EXAMPLES };
})();
