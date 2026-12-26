// automatisch erzeugt von gen_tflm.py – NICHT von Hand aendern
#ifndef TFLM_DATA_H
#define TFLM_DATA_H
#include <stdint.h>
#define TFLM_IN 16
#define TFLM_N1 8
#define TFLM_N2 4
#define TFLM_IN_OFF1 5
#define TFLM_IN_OFF2 -3
#define TFLM_ZP1 3
#define TFLM_ZP2 -2
#define TFLM_ACT_MIN1 3
#define TFLM_ACT_MAX1 127
#define TFLM_ACT_MIN2 -128
#define TFLM_ACT_MAX2 127
static const int8_t  tflm_in[TFLM_IN] = { -5, 2, -8, -1, 6, -4, 3, -7, 0, 7, -3, 4, -6, 1, 8, -2 };
static const int8_t  tflm_w1[TFLM_N1][TFLM_IN] = {
  { -4, -3, -2, -1, 0, 1, 2, 3, 4, -4, -3, -2, -1, 0, 1, 2 },
  { -1, 0, 1, 2, 3, 4, -4, -3, -2, -1, 0, 1, 2, 3, 4, -4 },
  { 2, 3, 4, -4, -3, -2, -1, 0, 1, 2, 3, 4, -4, -3, -2, -1 },
  { -4, -3, -2, -1, 0, 1, 2, 3, 4, -4, -3, -2, -1, 0, 1, 2 },
  { -1, 0, 1, 2, 3, 4, -4, -3, -2, -1, 0, 1, 2, 3, 4, -4 },
  { 2, 3, 4, -4, -3, -2, -1, 0, 1, 2, 3, 4, -4, -3, -2, -1 },
  { -4, -3, -2, -1, 0, 1, 2, 3, 4, -4, -3, -2, -1, 0, 1, 2 },
  { -1, 0, 1, 2, 3, 4, -4, -3, -2, -1, 0, 1, 2, 3, 4, -4 },
};
static const int32_t tflm_b1[TFLM_N1] = { 120, -80, 40, -150, 60, -30, 90, -110 };
static const int32_t tflm_m1[TFLM_N1] = { 0x5A827999, 0x6C000000, 0x40000000, 0x7FFFFFFF, 0x50000000, 0x68000000, 0x4C000000, 0x72000000 };
static const int32_t tflm_s1[TFLM_N1] = { -1, -2, 0, -3, -1, -2, -1, -2 };
static const int8_t  tflm_w2[TFLM_N2][TFLM_N1] = {
  { -4, -3, -2, -1, 0, 1, 2, 3 },
  { 1, 2, 3, 4, -4, -3, -2, -1 },
  { -3, -2, -1, 0, 1, 2, 3, 4 },
  { 2, 3, 4, -4, -3, -2, -1, 0 },
};
static const int32_t tflm_b2[TFLM_N2] = { 50, -70, 20, -40 };
static const int32_t tflm_m2[TFLM_N2] = { 0x5A827999, 0x6C000000, 0x44000000, 0x60000000 };
static const int32_t tflm_s2[TFLM_N2] = { -2, -1, -3, -2 };
#endif
