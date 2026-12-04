#!/usr/bin/env python3
# bin2hex.py – wandelt ein rohes Binaer in das von $readmemh erwartete
# Wort-Hex-Format (ein 32-Bit-Wort je Zeile, little-endian).
import sys
data = open(sys.argv[1], 'rb').read()
while len(data) % 4:
    data += b'\x00'
words = []
for i in range(0, len(data), 4):
    w = data[i] | (data[i+1] << 8) | (data[i+2] << 16) | (data[i+3] << 24)
    words.append('%08x' % w)
open(sys.argv[2], 'w').write('\n'.join(words) + '\n')
print('%d Woerter -> %s' % (len(words), sys.argv[2]))
