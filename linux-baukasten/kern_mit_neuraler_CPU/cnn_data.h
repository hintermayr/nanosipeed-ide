// automatisch erzeugt von gen_cnn.py – NICHT von Hand aendern
#ifndef CNN_DATA_H
#define CNN_DATA_H
#include <stdint.h>
#define CNN_IH 8
#define CNN_IW 8
#define CNN_IC 1
#define CNN_C1F 2
#define CNN_C1O 4
#define CNN_P 2
#define CNN_C2F 2
#define CNN_C2O 4
#define CNN_NCLS 4
#define CNN_C1H 7
#define CNN_C1W 7
#define CNN_PH 3
#define CNN_PW 3
#define CNN_C2H 2
#define CNN_C2W 2
#define CNN_FLAT 16
#define CNN_L1 4
#define CNN_L2 16
#define CNN_C1_M0 0x5A827999
#define CNN_C1_SH -2
#define CNN_C1_ZP 2
#define CNN_C2_M0 0x6C000000
#define CNN_C2_SH -3
#define CNN_C2_ZP -3
#define CNN_FC_M0 0x40000000
#define CNN_FC_SH -1
#define CNN_FC_ZP 1
static const int8_t  cnn_in[CNN_IH*CNN_IW*CNN_IC] = { -6, 5, -7, 4, -8, 3, -9, 2, -10, 1, -11, 0, 11, -1, 10, -2, 9, -3, 8, -4, 7, -5, 6, -6, 5, -7, 4, -8, 3, -9, 2, -10, 1, -11, 0, 11, -1, 10, -2, 9, -3, 8, -4, 7, -5, 6, -6, 5, -7, 4, -8, 3, -9, 2, -10, 1, -11, 0, 11, -1, 10, -2, 9, -3 };
static const int8_t  cnn_w1[CNN_C1O][CNN_L1] = {
  { -3, -2, -1, 0 },
  { 0, 1, 2, 3 },
  { 3, -3, -2, -1 },
  { -1, 0, 1, 2 },
};
static const int32_t cnn_b1[CNN_C1O] = { 20, -30, 10, -15 };
static const int8_t  cnn_w2[CNN_C2O][CNN_L2] = {
  { -3, -2, -1, 0, 1, 2, 3, -3, -2, -1, 0, 1, 2, 3, -3, -2 },
  { 2, 3, -3, -2, -1, 0, 1, 2, 3, -3, -2, -1, 0, 1, 2, 3 },
  { 0, 1, 2, 3, -3, -2, -1, 0, 1, 2, 3, -3, -2, -1, 0, 1 },
  { -2, -1, 0, 1, 2, 3, -3, -2, -1, 0, 1, 2, 3, -3, -2, -1 },
};
static const int32_t cnn_b2[CNN_C2O] = { -40, 25, -10, 35 };
static const int8_t  cnn_wf[CNN_NCLS][CNN_FLAT] = {
  { -2, -1, 0, 1, 2, -2, -1, 0, 1, 2, -2, -1, 0, 1, 2, -2 },
  { 0, 1, 2, -2, -1, 0, 1, 2, -2, -1, 0, 1, 2, -2, -1, 0 },
  { 2, -2, -1, 0, 1, 2, -2, -1, 0, 1, 2, -2, -1, 0, 1, 2 },
  { -1, 0, 1, 2, -2, -1, 0, 1, 2, -2, -1, 0, 1, 2, -2, -1 },
};
static const int32_t cnn_bf[CNN_NCLS] = { 10, -20, 30, -5 };
#endif
