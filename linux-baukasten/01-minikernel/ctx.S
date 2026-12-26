/* ctx.S – Kontextwechsel für den kooperativen Scheduler (RV32I).
 *
 * void ctx_switch(unsigned **old_sp, unsigned *new_sp);
 *   a0 = Zeiger auf das sp-Feld des alten Tasks (dort wird der neue sp gespeichert)
 *   a1 = sp des neuen Tasks (dessen gesicherter Kontext)
 *
 * Gesichert werden nur die aufrufer-erhaltenen Register (ra + s0..s11), weil
 * ctx_switch wie ein normaler Funktionsaufruf wirkt: die Caller-Save-Register
 * (t*, a*) darf der Compiler ohnehin als zerstört annehmen.
 * Kontext-Layout auf dem Stack (13 Wörter): [ra, s0, s1, ..., s11].
 */
    .section .text
    .global ctx_switch
ctx_switch:
    addi sp, sp, -52
    sw   ra,  0(sp)
    sw   s0,  4(sp)
    sw   s1,  8(sp)
    sw   s2, 12(sp)
    sw   s3, 16(sp)
    sw   s4, 20(sp)
    sw   s5, 24(sp)
    sw   s6, 28(sp)
    sw   s7, 32(sp)
    sw   s8, 36(sp)
    sw   s9, 40(sp)
    sw   s10,44(sp)
    sw   s11,48(sp)

    sw   sp, 0(a0)      /* *old_sp = aktueller sp (mit gesichertem Kontext) */
    mv   sp, a1         /* auf den Stack des neuen Tasks umschalten */

    lw   ra,  0(sp)
    lw   s0,  4(sp)
    lw   s1,  8(sp)
    lw   s2, 12(sp)
    lw   s3, 16(sp)
    lw   s4, 20(sp)
    lw   s5, 24(sp)
    lw   s6, 28(sp)
    lw   s7, 32(sp)
    lw   s8, 36(sp)
    lw   s9, 40(sp)
    lw   s10,44(sp)
    lw   s11,48(sp)
    addi sp, sp, 52
    ret                 /* springt in den neuen Task (bzw. dessen Einsprung) */
