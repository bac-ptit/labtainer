#!/bin/bash
# fixlocal.sh for Client container (User: alice)
PASSWORD=$1
USER=$2

# Ensure FQDN host mappings exist in /etc/hosts
echo $PASSWORD | sudo -S sed -i -e '/lab\.lan/d' -e '/Password123!/d' /etc/hosts 2>/dev/null || true
sudo sh -c 'cat >> /etc/hosts << "EOF"
172.25.0.10 kdc.lab.lan
172.25.0.20 web.lab.lan
172.25.0.30 ssh.lab.lan
172.25.0.50 client.lab.lan
EOF'

# Ensure alice is in sudo and wireshark groups
echo $PASSWORD | sudo -S usermod -a -G wireshark alice 2>/dev/null
echo $PASSWORD | sudo -S usermod -a -G sudo alice 2>/dev/null

# Remove any legacy synthetic attack/defense scripts
rm -f /home/alice/attack_asrep_roast.sh /home/alice/attack_kerberoast.sh /home/alice/wordlist.txt /home/alice/defend_mitigation.sh

# Setup SSH config for automatic GSSAPI delegation
mkdir -p /home/alice/.ssh
cat <<'EOF' > /home/alice/.ssh/config
Host *.lab.lan
    GSSAPIAuthentication yes
    GSSAPIDelegateCredentials yes
    StrictHostKeyChecking no
    UserKnownHostsFile /dev/null
EOF
chmod 600 /home/alice/.ssh/config

# Setup Firefox profile with SPNEGO negotiate trusted URI
mkdir -p /home/alice/.mozilla/firefox/lab.default
cat <<'EOF' > /home/alice/.mozilla/firefox/lab.default/user.js
user_pref("network.negotiate-auth.trusted-uris", "web.lab.lan");
user_pref("network.negotiate-auth.delegation-uris", "web.lab.lan");
user_pref("network.automatic-ntlm-auth.trusted-uris", "web.lab.lan");
EOF

# Pure Python 3 RFC 4120 unauthenticated AS-REQ Pre-Authentication probe tool
cat <<'EOF' > /home/alice/probe_asreq_preauth.py
#!/usr/bin/env python3
"""
Kerberos AS-REQ Pre-Authentication Exposure Probe (RFC 4120).
Sends an unauthenticated AS-REQ to KDC (TCP port 88) without PA-ENC-TIMESTAMP
and inspects whether the KDC leaks an AS-REP (0x6b) or rejects with KRB-ERROR 25.
"""
import argparse
import random
import socket
import struct


def _der_len(n: int) -> bytes:
    if n < 0x80:
        return bytes([n])
    b = n.to_bytes((n.bit_length() + 7) // 8, "big")
    return bytes([0x80 | len(b)]) + b


def _tlv(tag: int, val: bytes) -> bytes:
    return bytes([tag]) + _der_len(len(val)) + val


def _der_int(v: int) -> bytes:
    if v == 0:
        b = b"\x00"
    else:
        b = v.to_bytes((v.bit_length() + 8) // 8, "big")
    return _tlv(0x02, b)


def _der_str(s: str) -> bytes:
    return _tlv(0x1B, s.encode("ascii"))


def _princ(nt: int, parts) -> bytes:
    return _tlv(
        0x30,
        _tlv(0xA0, _der_int(nt)) + _tlv(0xA1, _tlv(0x30, b"".join(_der_str(p) for p in parts))),
    )


def build_unauthenticated_as_req(principal: str, realm: str) -> bytes:
    nonce = random.randint(10000000, 99999999)
    body = _tlv(
        0x30,
        _tlv(0xA0, _tlv(0x03, b"\x00\x40\x81\x00\x00"))
        + _tlv(0xA1, _princ(1, [principal]))
        + _tlv(0xA2, _der_str(realm))
        + _tlv(0xA3, _princ(2, ["krbtgt", realm]))
        + _tlv(0xA5, _tlv(0x18, b"20301231235959Z"))
        + _tlv(0xA7, _der_int(nonce))
        + _tlv(0xA8, _tlv(0x30, _der_int(23) + _der_int(18) + _der_int(17))),
    )
    return _tlv(0x6A, _tlv(0x30, _tlv(0xA1, _der_int(5)) + _tlv(0xA2, _der_int(10)) + _tlv(0xA4, body)))


def parse_krb_error_code(data: bytes):
    idx = 0
    while idx < len(data) - 4:
        if data[idx] == 0xA6 and data[idx + 2] == 0x02:
            elen = data[idx + 3]
            if 1 <= elen <= 2 and idx + 4 + elen <= len(data):
                return int.from_bytes(data[idx + 4 : idx + 4 + elen], "big")
        idx += 1
    return None


def send_probe(kdc_ip: str, port: int, principal: str, realm: str):
    pkt = build_unauthenticated_as_req(principal, realm)
    with socket.create_connection((kdc_ip, port), timeout=5) as sock:
        sock.sendall(struct.pack(">I", len(pkt)) + pkt)
        hdr = sock.recv(4)
        if len(hdr) < 4:
            print("[-] Empty response from KDC")
            return
        rlen = struct.unpack(">I", hdr)[0]
        resp = b""
        while len(resp) < rlen:
            chunk = sock.recv(rlen - len(resp))
            if not chunk:
                break
            resp += chunk

    if not resp:
        print("[-] Empty payload from KDC")
    elif resp[0] == 0x6B:
        print(
            f"[VULNERABLE] KDC issued AS-REP without Pre-Authentication for "
            f"{principal}@{realm} (response: {len(resp)} bytes)"
        )
    elif resp[0] == 0x7E:
        err = parse_krb_error_code(resp)
        if err == 25:
            print(
                f"[PROTECTED] KDC rejected unauthenticated AS-REQ for "
                f"{principal}@{realm} with KRB-ERROR 25 (KDC_ERR_PREAUTH_REQUIRED)"
            )
        else:
            print(f"[INFO] KDC returned KRB-ERROR code={err} for {principal}@{realm}")
    else:
        print(f"[INFO] Unexpected KDC response tag=0x{resp[0]:02x}, len={len(resp)}")


def main():
    parser = argparse.ArgumentParser(description="Kerberos AS-REQ Pre-Authentication Probe")
    parser.add_argument("--kdc", default="172.25.0.10", help="KDC IP address")
    parser.add_argument("--port", type=int, default=88, help="KDC TCP port")
    parser.add_argument("--realm", default="LAB.LAN", help="Kerberos realm")
    parser.add_argument("--principal", default="backup_svc", help="Target principal name")
    parser.add_argument("--count", type=int, default=1, help="Number of AS-REQ probes to send")
    args = parser.parse_args()

    print(f"[*] Probing KDC {args.kdc}:{args.port} for {args.principal}@{args.realm} (no PA-ENC-TIMESTAMP)...")
    for i in range(1, args.count + 1):
        if args.count > 1:
            print(f"--- Probe #{i}/{args.count} ---")
        send_probe(args.kdc, args.port, args.principal, args.realm)


if __name__ == "__main__":
    main()
EOF
chmod +x /home/alice/probe_asreq_preauth.py

# Setup Quick Start Guide in alice's home
cat <<'EOF' > /home/alice/README.txt
================================================================================
        LABTAINERS: KERBEROS SSO, AS-REP EXPOSURE & WAZUH SIEM DETECTION
================================================================================

Realm: LAB.LAN (KDC: 172.25.0.10 | Web: 172.25.0.20 | SSH: 172.25.0.30)
Tai khoan nguoi dung: alice@LAB.LAN / Password123!

--------------------------------------------------------------------------------
CAC GIAI DOAN THUC HANH:
--------------------------------------------------------------------------------
1. Kiem tra xac thuc TGT va Web SSO (HTTP SPNEGO):
   kinit alice
   klist
   curl -i http://web.lab.lan/intranet/index.html
   curl -i --negotiate -u : http://web.lab.lan/intranet/index.html

2. Kiem tra SSH SSO (GSS-API Delegation):
   ssh alice@ssh.lab.lan "klist && cat ~/confidential_project.txt"

3. Kiem chung rui ro tat Pre-Authentication (-requires_preauth):
   python3 ~/probe_asreq_preauth.py --principal alice
   python3 ~/probe_asreq_preauth.py --principal backup_svc --count 3

4. Tren terminal KDC (172.25.0.10), quan sat canh bao Wazuh SIEM (Rule 100801/100802)
   va thuc hien Hardening (+requires_preauth + AES-256).

5. Kiem chung lai sau khi va:
   python3 ~/probe_asreq_preauth.py --principal backup_svc
   (KDC phai tra ve KRB-ERROR 25: KDC_ERR_PREAUTH_REQUIRED; Wazuh ghi Rule 100803)
================================================================================
EOF

chown -R alice:alice /home/alice
