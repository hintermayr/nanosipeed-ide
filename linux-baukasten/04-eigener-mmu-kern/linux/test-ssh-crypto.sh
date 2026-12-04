#!/usr/bin/env bash
# test-ssh-crypto.sh - Host-Selbsttest der SSH-Krypto-Grundlage.
# Baut und laeuft die freistehenden C-Implementierungen gegen ihre offiziellen
# Testvektoren (NIST / RFC). Alles reiner Integer-Code, host-verifiziert, bevor es
# spaeter auf den FPGA-Kern (bzw. den Co-Prozessor) wandert.
#   - sha256.c            SHA-256 + HMAC-SHA256   (FIPS 180-4 / RFC 4231)
#   - chacha20poly1305.c  ChaCha20 + Poly1305 AEAD (RFC 8439)
#   - curve25519.c        X25519-Schluesselaustausch (RFC 7748)
#   - hmac_drbg.c         HMAC-DRBG (CSPRNG)      (NIST SP 800-90A)
#   - ed25519.c           Ed25519-Signaturen      (RFC 8032, mit SHA-512)
#   - ssh_proto.c         SSH-Transport (openssh-Chiffre + KEX-Hash + KDF + Handshake)
#   - ssh_msg.c           SSH-Nachrichtenschicht (KEXINIT/ECDH, Auth, Kanal/Shell - voller In-Memory-Handschlag)
#   - ssh_server.c        zusammengesetzter SSH-Server+Client, komplette Sitzung ueber socketpair
#   - ssh_tcpd.c          Interop-Harness (TCP): eigener Server gegen ECHTEN OpenSSH-Client (falls ssh da)
#   - sshd_nano.c         deploybarer Server ueber reinen Byte-Strom (Board-Form: UART/Pipe)
set -euo pipefail
cd "$(dirname "$0")"
CC="${CC:-cc}"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
rc=0

echo "== SHA-256 / HMAC-SHA256 (FIPS 180-4, RFC 4231) =="
"$CC" -O2 -Wall -Wextra -o "$TMP/sha" sha256_test.c
"$TMP/sha" || rc=1

echo
echo "== ChaCha20-Poly1305 AEAD (RFC 8439) =="
"$CC" -O2 -Wall -Wextra -o "$TMP/ccp" chacha20poly1305_test.c
"$TMP/ccp" || rc=1

echo
echo "== X25519 Schluesselaustausch (RFC 7748) =="
"$CC" -O2 -Wall -Wextra -o "$TMP/x25519" curve25519_test.c
"$TMP/x25519" || rc=1

echo
echo "== HMAC-DRBG CSPRNG (NIST SP 800-90A) =="
"$CC" -O2 -Wall -Wextra -o "$TMP/drbg" hmac_drbg_test.c
"$TMP/drbg" || rc=1

echo
echo "== Ed25519-Signaturen (RFC 8032) =="
"$CC" -O2 -Wall -Wextra -o "$TMP/ed25519" ed25519_test.c
"$TMP/ed25519" || rc=1

echo
echo "== SSH-Transport (openssh-Chiffre, KEX-Hash, KDF, Handshake) =="
# ssh_proto.c bindet die vollen Krypto-Module ein und nutzt bewusst nur einen Teil
"$CC" -O2 -Wall -Wextra -Wno-unused-function -o "$TMP/sshproto" ssh_proto_test.c
"$TMP/sshproto" || rc=1

echo
echo "== SSH-Handschlag (KEXINIT/ECDH, Auth, Kanal/Shell - In-Memory Ende-zu-Ende) =="
"$CC" -O2 -Wall -Wextra -Wno-unused-function -o "$TMP/sshmsg" ssh_msg_test.c
"$TMP/sshmsg" || rc=1

echo
echo "== SSH-Server (komplette Sitzung ueber socketpair, Ende-zu-Ende) =="
"$CC" -O2 -Wall -Wextra -Wno-unused-function -o "$TMP/sshsrv" ssh_server_test.c
"$TMP/sshsrv" || rc=1

echo
# OpenSSH-Interop: eigener Server gegen den echten ssh-Client (self-skip ohne ssh)
CC="$CC" ./test-ssh-interop.sh || rc=1

echo
if [ "$rc" -eq 0 ]; then echo "SSH-KRYPTO: alle Selbsttests bestanden."
else echo "SSH-KRYPTO: FEHLER in mindestens einem Test."; fi
exit $rc
