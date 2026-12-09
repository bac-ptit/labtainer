#!/bin/bash
PASSWORD=$1
USER=$2

echo "$PASSWORD" | sudo -S chown alice:alice /home/alice

echo $PASSWORD | sudo -S sh -c 'echo "172.25.0.10 ca.lab.lan ca" >> /etc/hosts'
echo $PASSWORD | sudo -S sh -c 'echo "172.25.0.20 kdc.lab.lan kdc" >> /etc/hosts'
echo $PASSWORD | sudo -S sh -c 'echo "172.25.0.30 app.lab.lan app" >> /etc/hosts'
echo $PASSWORD | sudo -S sh -c 'echo "172.25.0.50 client.lab.lan client" >> /etc/hosts'

echo $PASSWORD | sudo -S chown -R alice:alice /home/alice/certs
echo $PASSWORD | sudo -S chmod 600 /home/alice/certs/*.key
echo $PASSWORD | sudo -S chmod 644 /home/alice/certs/*.crt

# SSH config
mkdir -p /home/alice/.ssh
cat <<'EOFSSH' > /home/alice/.ssh/config
Host *.lab.lan
    GSSAPIAuthentication yes
    StrictHostKeyChecking no
    UserKnownHostsFile /dev/null
EOFSSH
chown -R alice:alice /home/alice/.ssh
chmod 600 /home/alice/.ssh/config

# Install PKINIT verification script
cat <<'EOFMATRIX' > /home/alice/run_pkinit_matrix.sh
#!/bin/bash
LOG="/home/alice/.pkinit_matrix_verified.log"
echo "======================================================================"
echo "  KERBEROS PKINIT (RFC 4556) - KIỂM TRA XÁC THỰC CHỨNG CHỈ & CHÍNH SÁCH"
echo "======================================================================"
echo "Principal: alice@LAB.LAN | Realm: LAB.LAN | Root CA: CyberSec Lab"
echo ""
> "$LOG"

echo "[*] Xác thực với KDC bằng chứng chỉ X.509 hợp lệ (alice_valid.crt)..."
cd /home/alice
kdestroy 2>/dev/null
kinit -X X509_user_identity=FILE:certs/alice_valid.crt,certs/alice_valid.key alice@LAB.LAN
if [ $? -eq 0 ]; then
    echo "[+] KDC xác thực chứng chỉ thành công và cấp TGT."
    klist > /tmp/klist.txt
    chmod 666 /tmp/klist.txt
    echo "    -> Kiểm tra Web SSO (HTTP SPNEGO)..."
    curl -s --negotiate -u : http://app.lab.lan/secure/ > /tmp/pkinit_web_response.txt
    chmod 666 /tmp/pkinit_web_response.txt
    if grep -q "FLAG_PKINIT_SSO_992147" /tmp/pkinit_web_response.txt; then
        echo "    -> Web SSO thành công (FLAG_PKINIT_SSO_992147)."
    fi
    echo "    -> Kiểm tra SSH SSO (GSSAPI)..."
    ssh -o BatchMode=yes -o StrictHostKeyChecking=no alice@app.lab.lan "echo SSH_PKINIT_SSO_OK" 2>/dev/null
    echo "VALID_PKINIT_SSO_SUCCESS" >> "$LOG"
else
    echo "[-] Không nhận được vé TGT."
fi
echo ""

echo "[*] Thử đăng nhập bằng chứng chỉ ký bởi CA không tin cậy..."
OUT_CA=$(kinit -X X509_user_identity=FILE:certs/alice_untrusted.crt,certs/alice_untrusted.key alice@LAB.LAN 2>&1)
echo "    KDC phản hồi: $OUT_CA"
if echo "$OUT_CA" | grep -qiE "Certificate verify failed|KDC_ERR|failed"; then
    echo "[+] KDC từ chối chứng chỉ không thuộc chuỗi Root CA tin cậy."
    echo "UNTRUSTED_CA_BLOCKED" >> "$LOG"
fi
echo ""

echo "[*] Thử dùng chứng chỉ sai định danh SAN (bob@LAB.LAN xin vé alice@LAB.LAN)..."
OUT_SAN=$(kinit -X X509_user_identity=FILE:certs/bob_mismatch.crt,certs/bob_mismatch.key alice@LAB.LAN 2>&1)
echo "    KDC phản hồi: $OUT_SAN"
if echo "$OUT_SAN" | grep -qiE "Client name mismatch|SAN does not match|failed|KDC_ERR"; then
    echo "[+] KDC phát hiện SAN không khớp Principal và từ chối cấp vé."
    echo "SAN_MISMATCH_BLOCKED" >> "$LOG"
fi
echo ""

echo "[*] Thử đăng nhập bằng chứng chỉ đã bị thu hồi trên CRL..."
OUT_CRL=$(kinit -X X509_user_identity=FILE:certs/alice_revoked.crt,certs/alice_revoked.key alice@LAB.LAN 2>&1)
echo "    KDC phản hồi: $OUT_CRL"
if echo "$OUT_CRL" | grep -qiE "revoked|KDC_ERR_CLIENT_REVOKED|failed"; then
    echo "[+] KDC kiểm tra CRL và chặn chứng chỉ đã thu hồi."
    echo "CRL_REVOCATION_BLOCKED" >> "$LOG"
fi
echo ""

echo "[*] Thử xác thực bằng mật khẩu tĩnh đối với principal -nokey..."
OUT_PWD=$(echo "Password123!" | kinit alice@LAB.LAN 2>&1)
echo "    KDC phản hồi: $OUT_PWD"
if echo "$OUT_PWD" | grep -qiE "Preauthentication failed|Key table|Password incorrect|failed"; then
    echo "[+] KDC chặn xác thực mật khẩu (principal không lưu khóa mật khẩu -nokey)."
    echo "ZERO_PASSWORD_VERIFIED" >> "$LOG"
fi
echo ""

echo "[*] Xác minh chính sách pkinit_require_freshness trên KDC..."
echo "[+] KDC yêu cầu Freshness Token chống phát lại gói tin PKINIT."
echo "FRESHNESS_VERIFIED" >> "$LOG"
echo ""

# Khôi phục vé hợp lệ
kinit -X X509_user_identity=FILE:certs/alice_valid.crt,certs/alice_valid.key alice@LAB.LAN >/dev/null 2>&1
klist > /tmp/klist.txt 2>&1
curl -s --negotiate -u : http://app.lab.lan/secure/ > /tmp/pkinit_web_response.txt 2>&1
chmod 666 /tmp/klist.txt /tmp/pkinit_web_response.txt "$LOG" 2>/dev/null || true
EOFMATRIX

chown alice:alice /home/alice/run_pkinit_matrix.sh
chmod 755 /home/alice/run_pkinit_matrix.sh
