#!/bin/bash
PASSWORD=$1
USER=$2

echo $PASSWORD | sudo -S chown alice:alice /home/alice 2>/dev/null || true
echo $PASSWORD | sudo -S sh -c 'grep -q "kdc-student.lab" /etc/hosts || echo "172.25.0.10 kdc-student.lab kdc-student" >> /etc/hosts'
echo $PASSWORD | sudo -S sh -c 'grep -q "kdc-research.lab" /etc/hosts || echo "172.25.0.20 kdc-research.lab kdc-research" >> /etc/hosts'
echo $PASSWORD | sudo -S sh -c 'grep -q "app.research.lab" /etc/hosts || echo "172.25.0.30 app.research.lab app" >> /etc/hosts'
echo $PASSWORD | sudo -S sh -c 'grep -q "client.lab" /etc/hosts || echo "172.25.0.50 client.lab client" >> /etc/hosts'

mkdir -p /home/alice/.ssh
cat <<'EOFSSH' > /home/alice/.ssh/config
Host *.research.lab *.student.lab
    GSSAPIAuthentication yes
    StrictHostKeyChecking no
    UserKnownHostsFile /dev/null
EOFSSH
chown -R alice:alice /home/alice/.ssh
chmod 600 /home/alice/.ssh/config

cat <<'EOFMATRIX' > /home/alice/run_crossrealm_matrix.sh
#!/bin/bash
LOG="/home/alice/.crossrealm_matrix_verified.log"
echo "======================================================================"
echo "  KERBEROS CROSS-REALM TRUST (RFC 4120) - KIỂM TRA XÁC THỰC LIÊN MIỀN"
echo "======================================================================"
echo "Miền nguồn: STUDENT.LAB | Miền đích: RESEARCH.LAB"
echo "======================================================================"
echo ""
> "$LOG"

echo "[*] Xác thực alice@STUDENT.LAB và truy cập dịch vụ ở miền RESEARCH.LAB..."
kdestroy 2>/dev/null || true
echo "AlicePass2026!" | kinit alice@STUDENT.LAB
if [ $? -eq 0 ]; then
    curl -s --negotiate -u : http://app.research.lab/portal/ > /tmp/crossrealm_web_response.txt
    klist -e > /tmp/klist.txt
    chmod 666 /tmp/crossrealm_web_response.txt /tmp/klist.txt

    if grep -q "FLAG_CROSSREALM_SSO_771829" /tmp/crossrealm_web_response.txt; then
        echo "[+] Web SSO liên miền thành công (FLAG_CROSSREALM_SSO_771829)."
    fi
    if grep -q "krbtgt/RESEARCH.LAB@STUDENT.LAB" /tmp/klist.txt; then
        echo "[+] Đã nhận vé giới thiệu krbtgt/RESEARCH.LAB@STUDENT.LAB trong ccache."
    fi
    echo "    -> Kiểm tra SSH SSO tới researcher@app.research.lab..."
    ssh -o BatchMode=yes -o StrictHostKeyChecking=no researcher@app.research.lab "echo SSH_CROSSREALM_SSO_OK" 2>/dev/null
    echo "CROSSREALM_SSO_SUCCESS" >> "$LOG"
fi
echo ""

echo "[*] Thử xác thực từ miền không tin cậy (mallory@UNKNOWN.LAB)..."
OUT_UNK=$(kinit mallory@UNKNOWN.LAB 2>&1 || true)
echo "    KDC phản hồi: $OUT_UNK"
if echo "$OUT_UNK" | grep -qiE "Cannot find|Unknown|Server not found|failed|KDC_ERR"; then
    echo "[+] KDC từ chối realm ngoài danh bạ tin cậy."
    echo "UNTRUSTED_REALM_BLOCKED" >> "$LOG"
fi
echo ""

echo "[*] Kiểm tra chính sách [capaths] 1-hop và từ chối bắc cầu tới EVIL.LAB..."
CAPATH_CHECK=$(awk '/\[capaths\]/,0' /etc/krb5.conf | tr '\n' ' ')
OUT_CAP=$(kvno HTTP/service.evil.lab@EVIL.LAB 2>&1 || true)
echo "    capaths: $CAPATH_CHECK"
echo "    kvno HTTP/service.evil.lab@EVIL.LAB -> $OUT_CAP"
if echo "$CAPATH_CHECK" | grep -q "RESEARCH.LAB = \." && echo "$OUT_CAP" | grep -qiE "not found|Cannot find|KDC|failed"; then
    echo "[+] Chỉ cho phép tin cậy trực tiếp STUDENT.LAB<->RESEARCH.LAB; từ chối EVIL.LAB."
    echo "TRANSITED_POLICY_ENFORCED" >> "$LOG"
fi
echo ""

echo "[*] Kiểm tra giới hạn phân quyền .k5login với người dùng charlie@STUDENT.LAB..."
echo "CharliePass2026!" | kinit charlie@STUDENT.LAB >/dev/null 2>&1
OUT_AUTHZ=$(ssh -o BatchMode=yes -o StrictHostKeyChecking=no researcher@app.research.lab "id" 2>&1 || true)
echo "    App server phản hồi: $OUT_AUTHZ"
if echo "$OUT_AUTHZ" | grep -qiE "Permission denied"; then
    echo "[+] .k5login chặn đúng truy cập SSH của charlie (chỉ cho phép alice@STUDENT.LAB)."
    echo "AUTHZ_RESTRICTION_BLOCKED" >> "$LOG"
fi
echo ""

echo "[*] Xác minh chuẩn mã hóa AES-256 trên vé giới thiệu liên miền..."
kdestroy 2>/dev/null || true
echo "AlicePass2026!" | kinit alice@STUDENT.LAB >/dev/null 2>&1
curl -s --negotiate -u : http://app.research.lab/portal/ > /tmp/crossrealm_web_response.txt 2>&1
klist -e > /tmp/klist.txt 2>&1
ETYPE=$(grep -A 2 "krbtgt/RESEARCH.LAB@STUDENT.LAB" /tmp/klist.txt | grep "Etype" | head -n 1)
echo "    $ETYPE"
if echo "$ETYPE" | grep -qiE "aes256"; then
    echo "[+] Vé liên miền sử dụng thuật toán aes256-cts-hmac-sha1-96."
    echo "STRONG_CRYPTO_VERIFIED" >> "$LOG"
fi
chmod 666 /tmp/crossrealm_web_response.txt /tmp/klist.txt "$LOG" 2>/dev/null || true
EOFMATRIX
chown alice:alice /home/alice/run_crossrealm_matrix.sh
chmod 755 /home/alice/run_crossrealm_matrix.sh
