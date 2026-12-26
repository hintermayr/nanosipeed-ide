// automatisch erzeugt von gen_tflm_cnn.py – NICHT von Hand aendern
#ifndef TFLM_CNN_DATA_H
#define TFLM_CNN_DATA_H
#include <stdint.h>
#define TCN_IH 8
#define TCN_IW 8
#define TCN_IC 1
#define TCN_C1F 2
#define TCN_C1O 4
#define TCN_P 2
#define TCN_C2F 2
#define TCN_C2O 4
#define TCN_NCLS 4
#define TCN_C1H 7
#define TCN_C1W 7
#define TCN_PH 3
#define TCN_PW 3
#define TCN_C2H 2
#define TCN_C2W 2
#define TCN_FLAT 16
#define TCN_L1 4
#define TCN_L2 16
#define TCN_IN_OFF 4
#define TCN_ZP1 2
#define TCN_ZP2 -3
#define TCN_ZPF 1
#define TCN_A1MIN 2
#define TCN_A2MIN -3
static const int8_t  tcn_in[TCN_IH*TCN_IW*TCN_IC] = { -6, 5, -7, 4, -8, 3, -9, 2, -10, 1, -11, 0, 11, -1, 10, -2, 9, -3, 8, -4, 7, -5, 6, -6, 5, -7, 4, -8, 3, -9, 2, -10, 1, -11, 0, 11, -1, 10, -2, 9, -3, 8, -4, 7, -5, 6, -6, 5, -7, 4, -8, 3, -9, 2, -10, 1, -11, 0, 11, -1, 10, -2, 9, -3 };
static const int8_t  tcn_w1[TCN_C1O][TCN_L1] = {
  { -3, -2, -1, 0 },
  { 0, 1, 2, 3 },
  { 3, -3, -2, -1 },
  { -1, 0, 1, 2 },
};
static const int32_t tcn_b1[TCN_C1O] = { 20, -30, 10, -15 };
static const int32_t tcn_m1[TCN_C1O] = { 0x5A827999, 0x6C000000, 0x40000000, 0x72000000 };
static const int32_t tcn_s1[TCN_C1O] = { -2, -1, 0, -2 };
static const int8_t  tcn_w2[TCN_C2O][TCN_L2] = {
  { -3, -2, -1, 0, 1, 2, 3, -3, -2, -1, 0, 1, 2, 3, -3, -2 },
  { 2, 3, -3, -2, -1, 0, 1, 2, 3, -3, -2, -1, 0, 1, 2, 3 },
  { 0, 1, 2, 3, -3, -2, -1, 0, 1, 2, 3, -3, -2, -1, 0, 1 },
  { -2, -1, 0, 1, 2, 3, -3, -2, -1, 0, 1, 2, 3, -3, -2, -1 },
};
static const int32_t tcn_b2[TCN_C2O] = { -40, 25, -10, 35 };
static const int32_t tcn_m2[TCN_C2O] = { 0x5A827999, 0x6C000000, 0x44000000, 0x60000000 };
static const int32_t tcn_s2[TCN_C2O] = { -3, -2, -1, -2 };
static const int8_t  tcn_wf[TCN_NCLS][TCN_FLAT] = {
  { -2, -1, 0, 1, 2, -2, -1, 0, 1, 2, -2, -1, 0, 1, 2, -2 },
  { 0, 1, 2, -2, -1, 0, 1, 2, -2, -1, 0, 1, 2, -2, -1, 0 },
  { 2, -2, -1, 0, 1, 2, -2, -1, 0, 1, 2, -2, -1, 0, 1, 2 },
  { -1, 0, 1, 2, -2, -1, 0, 1, 2, -2, -1, 0, 1, 2, -2, -1 },
};
static const int32_t tcn_bf[TCN_NCLS] = { 10, -20, 30, -5 };
static const int32_t tcn_mf[TCN_NCLS] = { 0x40000000, 0x5A827999, 0x6C000000, 0x50000000 };
static const int32_t tcn_sf[TCN_NCLS] = { -1, -2, -1, -3 };
#endif
