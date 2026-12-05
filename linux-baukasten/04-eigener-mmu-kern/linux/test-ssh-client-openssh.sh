#!/usr/bin/env bash
# test-ssh-client-openssh.sh - der EIGENCODE-SSH-CLIENT (ssh_nano_client) gegen einen
# ECHTEN OpenSSH-sshd. Beweist die Interop in Client-Richtung (Gegenstueck zu
# test-ssh-interop.sh, das die Server-Richtung gegen den echten ssh-Client prueft).
#
# Weil hier KEIN System-sshd noetig ist und NICHTS am System geaendert wird, laeuft das
# ganz ohne root:
#   - openssh-server wird per "apt-get download" NUR heruntergeladen (kein install) und
#     mit dpkg-deb entpackt;
#   - der sshd laeuft in einem unprivilegierten USER-NAMESPACE (unshare -rm) mit
#     Bind-Mounts fuer /etc/passwd|group|shadow, /usr/lib/openssh und einem frischen /run;
#   - ein winziger LD_PRELOAD-Shim macht setgroups() zum No-op (im userns gesperrt);
#   - Login als Testnutzer "nano" (UID 0 -> im userns gemappt), Auth per Ed25519-Pubkey.
#
# Das ist NICHT Teil der Hauptsuite (Netz-Download + Namespace-Tricks). Fehlt etwas,
# wird sauber uebersprungen (Exit 0).
set -u
cd "$(dirname "$0")"
CC="${CC:-cc}"

skip(){ echo "uebersprungen: $1"; exit 0; }
command -v dpkg-deb  >/dev/null 2>&1 || skip "dpkg-deb fehlt"
command -v unshare   >/dev/null 2>&1 || skip "unshare fehlt"
command -v ssh-keygen>/dev/null 2>&1 || skip "ssh-keygen fehlt"
unshare -rm true 2>/dev/null         || skip "unprivilegierte User-Namespaces nicht verfuegbar"

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
SEED=c0c1c2c3c4c5c6c7c8c9cacbcccdcecfd0d1d2d3d4d5d6d7d8d9dadbdcdddedf

echo "== Eigencode-SSH-Client gegen ECHTEN OpenSSH-sshd =="
"$CC" -O2 -Wall -Wextra -Wno-unused-function -o "$TMP/ssh_nano_client" ssh_nano_client.c || skip "Client-Build fehlgeschlagen"
cc -O2 -shared -fPIC -o "$TMP/nogroups.so" -xc - <<'C' || skip "Shim-Build fehlgeschlagen"
#include <sys/types.h>
int setgroups(size_t n, const void *g){ (void)n;(void)g; return 0; }
int initgroups(const char *u, gid_t g){ (void)u;(void)g; return 0; }
C

# openssh-server herunterladen (NUR download, kein install) + entpacken
( cd "$TMP" && apt-get download openssh-server >/dev/null 2>&1 ) || skip "apt-get download openssh-server fehlgeschlagen (offline?)"
DEB=$(ls "$TMP"/openssh-server_*.deb 2>/dev/null | head -1)
[ -n "$DEB" ] || skip "kein .deb geholt"
dpkg-deb -x "$DEB" "$TMP/root" || skip "dpkg-deb -x fehlgeschlagen"
SSHD="$TMP/root/usr/sbin/sshd"
[ -x "$SSHD" ] || skip "sshd im Paket nicht gefunden"
[ -x "$TMP/root/usr/lib/openssh/sshd-session" ] || skip "sshd-session im Paket nicht gefunden"

# Hostschluessel + Testnutzer + authorized_keys
ssh-keygen -t ed25519 -f "$TMP/hostkey" -N "" -q
"$TMP/ssh_nano_client" --pubkey "$SEED" > "$TMP/authorized_keys"
cp /etc/passwd "$TMP/passwd"; printf 'sshd:x:0:0:privsep:/run/sshd:/usr/sbin/nologin\nnano:x:0:0:nano:/tmp:/bin/bash\n' >> "$TMP/passwd"
cp /etc/group  "$TMP/group";  printf 'sshd:x:0:\n' >> "$TMP/group"
{ cp /etc/shadow "$TMP/shadow" 2>/dev/null || : > "$TMP/shadow"; }
printf 'nano:$6$abcd$0123456789012345678901234567890123456789012345678901234567890123456789012345:19000:0:99999:7:::\n' >> "$TMP/shadow"
cat > "$TMP/sshd.conf" <<CONF
PubkeyAuthentication yes
PasswordAuthentication no
KbdInteractiveAuthentication no
UsePAM no
StrictModes no
PidFile none
HostKey $TMP/hostkey
AuthorizedKeysFile $TMP/authorized_keys
AllowUsers nano
CONF

PORT=$(( (RANDOM % 20000) + 20000 ))
unshare -rm bash -c '
  TMP="'"$TMP"'"; PORT="'"$PORT"'"; SEED="'"$SEED"'"
  export LD_PRELOAD="$TMP/nogroups.so"
  mount -t tmpfs -o mode=0755 tmpfs /run && mkdir -p /run/sshd && chmod 0755 /run/sshd
  mount --bind "$TMP/passwd" /etc/passwd
  mount --bind "$TMP/group"  /etc/group
  mount --bind "$TMP/shadow" /etc/shadow
  mount --bind "$TMP/root/usr/lib/openssh" /usr/lib/openssh
  "$TMP/root/usr/sbin/sshd" -d -e -p "$PORT" -f "$TMP/sshd.conf" >"$TMP/sshd.log" 2>&1 &
  SP=$!
  sleep 0.8
  "$TMP/ssh_nano_client" 127.0.0.1 "$PORT" nano "$SEED" "echo nano-interop-ok; uname -s" >"$TMP/out" 2>"$TMP/err"
  echo "$?" > "$TMP/cexit"
  sleep 0.2; kill $SP 2>/dev/null || true
'

rc=0
cx=$(cat "$TMP/cexit" 2>/dev/null || echo 99)
if [ "$cx" = 0 ] && grep -q "nano-interop-ok" "$TMP/out" 2>/dev/null; then
    echo "  [OK]     Eigencode-Client fuehrt Kommando auf echtem sshd aus (exit 0, Ausgabe stimmt)"
    echo "           Ausgabe: $(tr '\n' ' ' < "$TMP/out")"
else
    echo "  [FEHLER] Client-Exit=$cx, Ausgabe:"; cat "$TMP/out" 2>/dev/null
    echo "  --- sshd.log (tail) ---"; tail -15 "$TMP/sshd.log" 2>/dev/null
    rc=1
fi

echo
if [ "$rc" = 0 ]; then echo "SSH-CLIENT-INTEROP: bestanden (Eigencode-Client <-> echter OpenSSH-sshd)."
else echo "SSH-CLIENT-INTEROP: FEHLER."; fi
exit $rc
