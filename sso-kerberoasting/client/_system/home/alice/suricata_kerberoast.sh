#!/bin/bash
# Suricata inspection lab for Kerberoasting.
#
#   Step 1 (IDS): Suricata passively inspects Kerberos on TCP/88 and alerts on
#                 the RC4-HMAC TGS-REP that Kerberoasting needs.
#   Step 2 (IPS): the same ruleset runs inline via NFQUEUE and drops the
#                 offending TGS-REP before the crackable ticket reaches the
#                 client.
#
# Evidence for the grader is appended to ~/.suricata_kerberoast.log.
set -u

LOG=/var/log/suricata/fast.log
EVIDENCE=/home/alice/.suricata_kerberoast.log
REALM=LAB.LAN
KDC=172.25.0.10

reset_log() {
    sudo /usr/local/sbin/suricata-ctl stop >/dev/null 2>&1
    sudo /usr/local/sbin/suricata-ctl clear >/dev/null 2>&1
}

get_tgt() {
    kdestroy 2>/dev/null
    printf '%s\n' 'AlicePass2026!' | kinit "alice@$REALM" >/dev/null 2>&1
}

echo "======================================================================"
echo "  SURICATA vs KERBEROASTING (RC4 TGS-REP)"
echo "======================================================================"

get_tgt || { echo "[-] kinit failed; is the KDC running?"; exit 1; }

echo
echo "[*] Step 1: Suricata IDS mode (passive inspection on eth0)"
reset_log
sudo /usr/local/sbin/suricata-ctl ids || exit 1
sleep 1

echo "    Requesting the RC4 service ticket for HTTP/web.lab.lan ..."
kvno HTTP/web.lab.lan@$REALM >/tmp/kvno_ids.out 2>&1
sleep 2

echo "    --- /var/log/suricata/fast.log ---"
cat "$LOG" 2>/dev/null | sed 's/^/    /'
if grep -q "Kerberoasting artifact" "$LOG" 2>/dev/null; then
    echo "    [+] DETECTED: RC4-HMAC TGS-REP observed for HTTP/web.lab.lan."
    echo "SURICATA_KERBEROAST_DETECTED" >> "$EVIDENCE"
else
    echo "    [-] No alert. Check that kvno returned an etype-23 ticket."
fi

echo
echo "[*] Step 2: Suricata IPS mode (inline NFQUEUE on port 88)"
reset_log
sudo /usr/local/sbin/suricata-ctl ips || exit 1
sleep 1
get_tgt

echo "    Requesting the same ticket again (expected to be dropped) ..."
timeout 25 kvno HTTP/web.lab.lan@$REALM >/tmp/kvno_ips.out 2>&1
kvno_rc=$?
sleep 2

echo "    --- /var/log/suricata/fast.log ---"
cat "$LOG" 2>/dev/null | sed 's/^/    /'
if grep -q "KERBEROASTING BLOCKED" "$LOG" 2>/dev/null; then
    echo "    [+] BLOCKED: the RC4 TGS-REP was dropped in flight."
    if klist 2>/dev/null | grep -q "HTTP/web.lab.lan"; then
        echo "    [-] Warning: a service ticket is still in the cache."
    else
        echo "    [+] No HTTP service ticket reached the client."
        echo "SURICATA_IPS_BLOCKED" >> "$EVIDENCE"
    fi
else
    echo "    [-] Drop rule did not fire."
fi
echo "    (kvno exit status: $kvno_rc)"

echo
echo "[*] Step 3: stop Suricata and restore normal Kerberos"
sudo /usr/local/sbin/suricata-ctl stop
echo "    done. Evidence: $EVIDENCE"
echo "======================================================================"
