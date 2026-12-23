// automatisch erzeugt von gen_tflm_conv.py – NICHT von Hand aendern
#ifndef TFLM_CONV_DATA_H
#define TFLM_CONV_DATA_H
#include <stdint.h>
#define TCV_IH 6
#define TCV_IW 6
#define TCV_IC 4
#define TCV_FH 2
#define TCV_FW 2
#define TCV_OC 4
#define TCV_STRIDE 1
#define TCV_OH 5
#define TCV_OW 5
#define TCV_L 16
#define TCV_IN_OFF 4
#define TCV_OUT_ZP 2
#define TCV_ACT_MIN 2
#define TCV_ACT_MAX 127
static const int8_t  tcv_in[TCV_IH*TCV_IW*TCV_IC] = { -5, 2, -8, -1, 6, -4, 3, -7, 0, 7, -3, 4, -6, 1, 8, -2, 5, -5, 2, -8, -1, 6, -4, 3, -7, 0, 7, -3, 4, -6, 1, 8, -2, 5, -5, 2, -8, -1, 6, -4, 3, -7, 0, 7, -3, 4, -6, 1, 8, -2, 5, -5, 2, -8, -1, 6, -4, 3, -7, 0, 7, -3, 4, -6, 1, 8, -2, 5, -5, 2, -8, -1, 6, -4, 3, -7, 0, 7, -3, 4, -6, 1, 8, -2, 5, -5, 2, -8, -1, 6, -4, 3, -7, 0, 7, -3, 4, -6, 1, 8, -2, 5, -5, 2, -8, -1, 6, -4, 3, -7, 0, 7, -3, 4, -6, 1, 8, -2, 5, -5, 2, -8, -1, 6, -4, 3, -7, 0, 7, -3, 4, -6, 1, 8, -2, 5, -5, 2, -8, -1, 6, -4, 3, -7 };
static const int8_t  tcv_w[TCV_OC][TCV_L] = {
  { -4, -3, -2, -1, 0, 1, 2, 3, 4, -4, -3, -2, -1, 0, 1, 2 },
  { 1, 2, 3, 4, -4, -3, -2, -1, 0, 1, 2, 3, 4, -4, -3, -2 },
  { -3, -2, -1, 0, 1, 2, 3, 4, -4, -3, -2, -1, 0, 1, 2, 3 },
  { 2, 3, 4, -4, -3, -2, -1, 0, 1, 2, 3, 4, -4, -3, -2, -1 },
};
static const int32_t tcv_bias[TCV_OC]  = { 60, -90, 30, -120 };
static const int32_t tcv_m0[TCV_OC]    = { 0x5A827999, 0x6C000000, 0x40000000, 0x72000000 };
static const int32_t tcv_shift[TCV_OC] = { -1, -2, 0, -2 };
#endif
