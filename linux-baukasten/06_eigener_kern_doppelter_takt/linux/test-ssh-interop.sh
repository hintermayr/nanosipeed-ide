#!/usr/bin/env bash
# test-ssh-interop.sh - Interoperabilitaet des Eigencode-SSH-Servers mit ECHTEM OpenSSH.
#
# Startet ssh_tcpd (ssh_server_run ueber einen TCP-Socket) und laesst den installierten
# openssh-Client eine komplette Sitzung fahren: curve25519-sha256-KEX, Ed25519-Host-
# signatur, Public-Key-Authentifizierung, Kanal + exec/shell. Pruefung:
#   (1) autorisierter Schluessel  -> Login klappt, Server-Begruessung kommt an, Exit 0
#   (2) fremder Schluessel        -> Login wird abgewiesen (Permission denied)
#   (3) interaktive Shell (-T)    -> Eingabe wird vom Server beantwortet
#   (4) sshd_nano via ProxyCommand-> derselbe Server ueber einen reinen Byte-Strom (Pipe),
#                                    exakt die Board-Deploy-Form (Transport = UART statt Pipe)
#   (5) Eigencode-Client (ssh_nano_client) gegen den eigenen Server ueber echtes TCP
#
# Client-Interop gegen einen ECHTEN OpenSSH-sshd: siehe test-ssh-client-openssh.sh
# (separat, weil es openssh-server + User-Namespace braucht).
#
# Reiner Hosttest (kein Board). Wird uebersprungen, wenn ssh/ssh-keygen fehlen.
set -u
cd "$(dirname "$0")"
CC="${CC:-cc}"

if ! command -v ssh >/dev/null 2>&1 || ! command -v ssh-keygen >/dev/null 2>&1; then
    echo "uebersprungen: ssh/ssh-keygen nicht installiert."
    exit 0
fi

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"; [ -n "${TCPD:-}" ] && kill "$TCPD" 2>/dev/null' EXIT
rc=0
pass=0; total=0
chk(){ total=$((total+1)); if [ "$1" = "ok" ]; then pass=$((pass+1)); echo "  [OK]     $2"; else echo "  [FEHLER] $2"; rc=1; fi; }

echo "== SSH-Interop mit echtem OpenSSH ($(ssh -V 2>&1)) =="
"$CC" -O2 -Wall -Wextra -Wno-unused-function -o "$TMP/ssh_tcpd"        ssh_tcpd.c        || { echo "Build fehlgeschlagen"; exit 1; }
"$CC" -O2 -Wall -Wextra -Wno-unused-function -o "$TMP/sshd_nano"       sshd_nano.c       || { echo "Build fehlgeschlagen"; exit 1; }
"$CC" -O2 -Wall -Wextra -Wno-unused-function -o "$TMP/ssh_nano_client" ssh_nano_client.c || { echo "Build fehlgeschlagen"; exit 1; }

ssh-keygen -t ed25519 -f "$TMP/uk"  -N "" -q -C interop
ssh-keygen -t ed25519 -f "$TMP/bad" -N "" -q -C bad

SSHOPT="-o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null \
        -o GlobalKnownHostsFile=/dev/null -o PasswordAuthentication=no \
        -o PreferredAuthentications=publickey -o NumberOfPasswordPrompts=0 \
        -o ConnectTimeout=5"

run_server(){ # $1=pubkey -> startet Harness auf freiem Port, setzt $PORT/$TCPD
    PORT=$(( (RANDOM % 20000) + 20000 ))
    "$TMP/ssh_tcpd" "$PORT" "$1" >"$TMP/tcpd.log" 2>&1 &
    TCPD=$!
    for _ in $(seq 1 50); do grep -q "lauscht auf" "$TMP/tcpd.log" 2>/dev/null && break; sleep 0.05; done
}

# (1) autorisierter Schluessel, exec
run_server "$TMP/uk.pub"
out=$(ssh -p "$PORT" -i "$TMP/uk" $SSHOPT testuser@127.0.0.1 'hallo' </dev/null 2>/dev/null)
sx=$?; wait "$TCPD" 2>/dev/null; srv=$?
[ "$sx" = 0 ] && chk ok "autorisiert: ssh-Client Exit 0" || chk fail "autorisiert: ssh-Client Exit 0 (war $sx)"
[ "$srv" = 0 ] && chk ok "autorisiert: Server rc 0" || chk fail "autorisiert: Server rc 0 (war $srv)"
echo "$out" | grep -q "nanosipeed ssh bereit" && chk ok "autorisiert: Server-Begruessung empfangen" || chk fail "autorisiert: Server-Begruessung empfangen"

# (2) fremder Schluessel -> abgewiesen
run_server "$TMP/uk.pub"
ssh -p "$PORT" -i "$TMP/bad" $SSHOPT testuser@127.0.0.1 'hallo' </dev/null >/dev/null 2>"$TMP/bad.err"
bx=$?; wait "$TCPD" 2>/dev/null; bsrv=$?
[ "$bx" != 0 ] && chk ok "fremder Schluessel: ssh-Client scheitert" || chk fail "fremder Schluessel: ssh-Client scheitert"
[ "$bsrv" != 0 ] && chk ok "fremder Schluessel: Server weist ab" || chk fail "fremder Schluessel: Server weist ab"

# (3) interaktive Shell ueber -T
run_server "$TMP/uk.pub"
iout=$(printf 'hallo\n' | ssh -T -p "$PORT" -i "$TMP/uk" $SSHOPT testuser@127.0.0.1 2>/dev/null)
ix=$?; wait "$TCPD" 2>/dev/null
[ "$ix" = 0 ] && echo "$iout" | grep -q "> hallo" && chk ok "interaktive Shell: Server-Echo empfangen" || chk fail "interaktive Shell: Server-Echo empfangen"

TCPD=""

# (4) sshd_nano als reiner Byte-Strom-Server ueber ssh-ProxyCommand (Board-Deploy-Form:
#     gleicher Code, Transport = Pipe statt UART). Der ssh-Client redet direkt ueber die Pipe.
pout=$(ssh -o ProxyCommand="$TMP/sshd_nano $TMP/uk.pub" \
           -i "$TMP/uk" $SSHOPT testuser@nano 'hallo' </dev/null 2>/dev/null)
px=$?
[ "$px" = 0 ] && echo "$pout" | grep -q "nanosipeed ssh bereit" \
    && chk ok "sshd_nano ueber Byte-Strom (ProxyCommand)" \
    || chk fail "sshd_nano ueber Byte-Strom (ProxyCommand)"

# (5) Eigencode-CLIENT gegen eigenen Server ueber echtes TCP (ssh_nano_client -> ssh_tcpd)
NSEED=c0c1c2c3c4c5c6c7c8c9cacbcccdcecfd0d1d2d3d4d5d6d7d8d9dadbdcdddedf
"$TMP/ssh_nano_client" --pubkey "$NSEED" > "$TMP/nano.pub"
run_server "$TMP/nano.pub"
cout=$("$TMP/ssh_nano_client" 127.0.0.1 "$PORT" nano "$NSEED" 'egal' 2>/dev/null)
cx=$?; wait "$TCPD" 2>/dev/null
[ "$cx" = 0 ] && echo "$cout" | grep -q "nanosipeed ssh bereit" \
    && chk ok "Eigencode-Client gegen eigenen Server (TCP)" \
    || chk fail "Eigencode-Client gegen eigenen Server (TCP)"
echo
if [ "$rc" -eq 0 ]; then echo "SSH-INTEROP: alle $pass/$total Pruefungen bestanden."
else echo "SSH-INTEROP: FEHLER ($pass/$total)."; fi
exit $rc
