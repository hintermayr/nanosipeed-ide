// automatisch erzeugt von gen_conv.py – NICHT von Hand aendern
#ifndef CONV_DATA_H
#define CONV_DATA_H
#include <stdint.h>
#define CONV_IH 5
#define CONV_IW 5
#define CONV_IC 2
#define CONV_FH 2
#define CONV_FW 2
#define CONV_OC 2
#define CONV_OH 4
#define CONV_OW 4
#define CONV_L 8
static const int8_t  conv_in[CONV_IH*CONV_IW*CONV_IC] = { -5, 2, -8, -1, 6, -4, 3, -7, 0, 7, -3, 4, -6, 1, 8, -2, 5, -5, 2, -8, -1, 6, -4, 3, -7, 0, 7, -3, 4, -6, 1, 8, -2, 5, -5, 2, -8, -1, 6, -4, 3, -7, 0, 7, -3, 4, -6, 1, 8, -2 };
static const int8_t  conv_w[CONV_OC][CONV_L] = {
  { -4, -3, -2, -1, 0, 1, 2, 3 },
  { 1, 2, 3, 4, -4, -3, -2, -1 },
};
static const int32_t conv_bias[CONV_OC] = { 50, -80 };
static const int32_t conv_m0[CONV_OC]   = { 1518500249, 1811939328 };
static const int32_t conv_shift[CONV_OC] = { -1, -2 };
static const int32_t conv_zp[CONV_OC]    = { 3, -4 };
#endif
