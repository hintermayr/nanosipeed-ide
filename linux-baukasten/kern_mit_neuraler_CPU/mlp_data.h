// automatisch erzeugt von gen_mlp.py – NICHT von Hand aendern
#ifndef MLP_DATA_H
#define MLP_DATA_H
#include <stdint.h>
#define MLP_IN_LEN 8
#define MLP_N1 4
#define MLP_N2 2
#define MLP_RELU1 1
#define MLP_M0_1 0x5A827999
#define MLP_SHIFT_1 -1
#define MLP_ZP_1 3
#define MLP_M0_2 0x6C000000
#define MLP_SHIFT_2 -2
#define MLP_ZP_2 -4
static const int8_t  mlp_in[MLP_IN_LEN] = { 1, 2, 3, 4, 5, 6, 7, 8 };
static const int8_t  mlp_w1[MLP_N1][MLP_IN_LEN] = {
  { 1, 1, 1, 1, 1, 1, 1, 1 },
  { 1, 0, 1, 0, 1, 0, 1, 0 },
  { -1, 1, -1, 1, -1, 1, -1, 1 },
  { 2, 2, 2, 2, 2, 2, 2, 2 },
};
static const int32_t mlp_b1[MLP_N1] = { 100, -50, 40, -120 };
static const int8_t  mlp_w2[MLP_N2][MLP_N1] = {
  { 1, 1, 1, 1 },
  { 1, -1, 1, -1 },
};
static const int32_t mlp_b2[MLP_N2] = { 60, -75 };
#endif
