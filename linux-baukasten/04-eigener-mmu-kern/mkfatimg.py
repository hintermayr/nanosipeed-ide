#!/usr/bin/env python3
# mkfatimg.py – baut ein kleines FAT12-Image (64 Sektoren = 32 KB) mit einer Datei
# HELLO.TXT und gibt es als sdcard.hex (Byte je Zeile) für $readmemh aus.
import sys
SEC=512; NSEC=64
RESERVED=1; NFATS=1; ROOTENT=16; SECPERCLUS=1; SECPERFAT=1
img=bytearray(SEC*NSEC)

# --- Boot-Sektor / BPB (Sektor 0) ---
img[0:3]=b'\xEB\x3C\x90'                 # Sprung
img[3:11]=b'MSDOS5.0'                    # OEM
img[11:13]=(SEC).to_bytes(2,'little')    # bytes/sector
img[13]=SECPERCLUS                       # sectors/cluster
img[14:16]=(RESERVED).to_bytes(2,'little')
img[16]=NFATS
img[17:19]=(ROOTENT).to_bytes(2,'little')
img[19:21]=(NSEC).to_bytes(2,'little')   # total sectors (16-bit)
img[21]=0xF8                             # media
img[22:24]=(SECPERFAT).to_bytes(2,'little')
img[36]=0x80                             # drive
img[38]=0x29                             # ext boot sig
img[39:43]=(0x12345678).to_bytes(4,'little')  # volume id
img[43:54]=b'NANOSIPEED '                # volume label
img[54:62]=b'FAT12   '                   # fs type
img[510:512]=b'\x55\xAA'                 # boot signature

# --- FAT (Sektor 1): cluster0=FF8, cluster1=FFF, cluster2=FFF (EOF, HELLO.TXT) ---
fat_off=RESERVED*SEC
img[fat_off+0]=0xF8; img[fat_off+1]=0xFF; img[fat_off+2]=0xFF   # entry0,1
img[fat_off+3]=0xFF; img[fat_off+4]=0x0F; img[fat_off+5]=0x00   # entry2=FFF, entry3=0

# --- Root-Directory (Sektor 2): ein Eintrag HELLO.TXT ---
root_off=(RESERVED+NFATS*SECPERFAT)*SEC
data=b"Hallo von der SD-Karte, gemountet auf dem eigenen RISC-V!\r\n"
ent=bytearray(32)
ent[0:11]=b'HELLO   TXT'                 # 8.3 name
ent[11]=0x20                             # Attribut: Archiv
ent[26:28]=(2).to_bytes(2,'little')      # Start-Cluster 2
ent[28:32]=(len(data)).to_bytes(4,'little')  # Dateigröße
img[root_off:root_off+32]=ent

# --- Daten (Cluster 2 = erster Datensektor) ---
rootsecs=(ROOTENT*32 + SEC-1)//SEC       # Sektoren für Root-Dir
data_off=(RESERVED+NFATS*SECPERFAT+rootsecs)*SEC
img[data_off:data_off+len(data)]=data

open("sdcard.bin","wb").write(img)
with open("sdcard.hex","w") as f:
    for b in img: f.write("%02x\n"%b)
print("sdcard.hex: %d Sektoren, HELLO.TXT (%d Bytes) @ Cluster 2"%(NSEC,len(data)))
