#!/bin/bash
PASSWORD=$1
USER=$2

echo $PASSWORD | sudo -S chown alice:alice /home/alice 2>/dev/null || true

echo $PASSWORD | sudo -S sh -c 'grep -q "kdc.lab.lan" /etc/hosts || echo "172.25.0.10 kdc.lab.lan kdc" >> /etc/hosts'
echo $PASSWORD | sudo -S sh -c 'grep -q "app.lab.lan" /etc/hosts || echo "172.25.0.20 app.lab.lan app" >> /etc/hosts'
echo $PASSWORD | sudo -S sh -c 'grep -q "workstation.lab.lan" /etc/hosts || echo "172.25.0.50 workstation.lab.lan workstation client" >> /etc/hosts'

echo $PASSWORD | sudo -S useradd -m -s /bin/bash bob 2>/dev/null || true
echo $PASSWORD | sudo -S sh -c 'echo "bob:BobPass123!" | chpasswd'

# Install local ccache permission & anomaly monitor (Detection sensor)
echo $PASSWORD | sudo -S tee /usr/local/bin/ccache_monitor.sh <<'EOFMON' >/dev/null
#!/bin/bash
LOG_FILE="/var/log/ccache_alert.log"
sudo touch "$LOG_FILE" 2>/dev/null || touch "$LOG_FILE"
sudo chmod 666 "$LOG_FILE" 2>/dev/null || chmod 666 "$LOG_FILE" 2>/dev/null || true
TS=$(date -u +"%Y-%m-%dT%H:%M:%SZ")
ALERTS=0

shopt -s nullglob
for f in /tmp/krb5cc_* /tmp/*ccache*; do
    [ -e "$f" ] || continue
    MODE=$(stat -c "%a" "$f" 2>/dev/null)
    OWNER=$(stat -c "%U" "$f" 2>/dev/null)
    if [ "$MODE" != "600" ] || [[ "$f" == *stolen* ]] || [[ "$f" == *ccache* && "$f" != /tmp/krb5cc_* ]]; then
        MSG="$TS [ALERT][PTT-MONITOR] Suspicious ccache exposure: path=$f mode=$MODE owner=$OWNER"
        echo "$MSG" | tee -a "$LOG_FILE"
        ALERTS=$((ALERTS + 1))
    fi
done

if [ "$ALERTS" -eq 0 ]; then
    echo "$TS [OK][PTT-MONITOR] No exposed file ccache detected in /tmp." | tee -a "$LOG_FILE"
fi
EOFMON
echo $PASSWORD | sudo -S chmod 755 /usr/local/bin/ccache_monitor.sh

mkdir -p /home/alice/.ssh
cat <<'EOFSSH' > /home/alice/.ssh/config
Host *.lab.lan
    GSSAPIAuthentication yes
    StrictHostKeyChecking no
    UserKnownHostsFile /dev/null
EOFSSH
chown -R alice:alice /home/alice/.ssh
chmod 600 /home/alice/.ssh/config

# Install realistic Pass-the-Ticket audit, detection & Keyring verification script
cat <<'EOFMATRIX' > /home/alice/run_passtheticket_matrix.sh
#!/bin/bash
LOG="/home/alice/.passtheticket_verified.log"
echo "======================================================================"
echo "  KERBEROS PASS-THE-TICKET - KIỂM TRA CACHE VÉ & BẢO VỆ KEYRING"
echo "======================================================================"
echo "Principal: alice@LAB.LAN | Workstation: workstation.lab.lan"
echo "======================================================================"
echo ""
> "$LOG"

# Reset to initial vulnerable FILE ccache default for baseline check
echo "Password123!" | sudo -S sed -i 's|KEYRING:persistent:%{uid}|FILE:/tmp/krb5cc_%{uid}|g' /etc/krb5.conf 2>/dev/null || true
rm -f /tmp/krb5cc_* /tmp/stolen_alice_ccache 2>/dev/null || true

echo "[*] Kiểm tra đăng nhập SSO ban đầu với FILE ccache và truy cập cổng nội bộ..."
kdestroy -A 2>/dev/null || true
echo "AlicePass2026!" | kinit alice@LAB.LAN
if [ $? -eq 0 ]; then
    echo "[+] Đã nhận vé TGT trong ccache file: /tmp/krb5cc_$(id -u)"
    stat -c "    Quyền cache: %a %U:%G %n" /tmp/krb5cc_$(id -u)
    klist > /tmp/klist.txt
    chmod 666 /tmp/klist.txt

    curl -s --negotiate -u : http://app.lab.lan/portal/ > /tmp/passtheticket_web_response.txt
    chmod 666 /tmp/passtheticket_web_response.txt
    if grep -q "FLAG_PASSTHETICKET_SSO_882910" /tmp/passtheticket_web_response.txt; then
        echo "[+] Web SSO SPNEGO hoạt động liền mạch (FLAG_PASSTHETICKET_SSO_882910)."
    fi
fi
echo ""

echo "[*] Kiểm tra rủi ro lộ quyền đọc FILE ccache và kích hoạt giám sát cục bộ..."
chmod 644 /tmp/krb5cc_$(id -u) 2>/dev/null || true
cp /tmp/krb5cc_$(id -u) /tmp/stolen_alice_ccache 2>/dev/null || true
chmod 644 /tmp/stolen_alice_ccache
/usr/local/bin/ccache_monitor.sh
OUT_PTT=$(sudo -u bob KRB5CCNAME=FILE:/tmp/stolen_alice_ccache curl -s --negotiate -u : http://app.lab.lan/portal/)
if echo "$OUT_PTT" | grep -q "FLAG_PASSTHETICKET_SSO_882910"; then
    echo "[!] Cảnh báo: Tài khoản bob dùng ccache bị lộ truy cập được cổng không cần mật khẩu."
    echo "PASS_THE_TICKET_EXPLOITED_SUCCESS" >> "$LOG"
fi
echo ""

echo "[*] Chuyển lưu trữ vé sang Linux Kernel Keyring (KEYRING:persistent:%{uid}) và dọn /tmp..."
kdestroy -A 2>/dev/null || true
rm -f /tmp/krb5cc_* /tmp/stolen_alice_ccache 2>/dev/null || true
echo "Password123!" | sudo -S sed -i 's|FILE:/tmp/krb5cc_%{uid}|KEYRING:persistent:%{uid}|g' /etc/krb5.conf
echo "AlicePass2026!" | kinit alice@LAB.LAN >/dev/null 2>&1
CC_TYPE=$(klist 2>/dev/null | grep "Ticket cache:" | head -n 1)
echo "    $CC_TYPE"
TMP_FILES=$(ls /tmp/krb5cc_* 2>/dev/null | wc -l)
BOB_CHECK=$(sudo -u bob KRB5CCNAME=KEYRING:persistent:1000 klist 2>&1 || true)
echo "    Số tệp /tmp/krb5cc_*: $TMP_FILES | Kiểm tra bob đọc Keyring alice: $BOB_CHECK"
if echo "$CC_TYPE" | grep -q "KEYRING:persistent:" && [ "$TMP_FILES" -eq 0 ]; then
    echo "[+] Vé được lưu cô lập trong Linux Kernel Keyring, không còn tệp ccache trong /tmp."
    echo "KERNEL_KEYRING_REMEDIATED" >> "$LOG"
fi
/usr/local/bin/ccache_monitor.sh
echo ""

echo "[*] Kiểm tra hủy phiên bằng kdestroy và từ chối truy cập khi không có vé..."
kdestroy -A 2>/dev/null || true
KLIST_AFTER=$(klist 2>&1 || true)
HTTP_AFTER=$(curl -s -o /dev/null -w "%{http_code}" --negotiate -u : http://app.lab.lan/portal/)
echo "    Sau kdestroy -> HTTP $HTTP_AFTER | klist: $KLIST_AFTER"
if [ "$HTTP_AFTER" = "401" ]; then
    echo "[+] Phiên đã hủy hoàn toàn, truy cập không có vé bị từ chối HTTP 401."
    echo "SESSION_LIFECYCLE_HARDENED" >> "$LOG"
fi
echo ""

echo "[*] Khôi phục phiên KEYRING của Alice và xác minh Web SSO sau cấu hình bảo vệ..."
echo "AlicePass2026!" | kinit alice@LAB.LAN >/dev/null 2>&1
curl -s --negotiate -u : http://app.lab.lan/portal/ > /tmp/passtheticket_web_response.txt 2>&1
klist > /tmp/klist.txt 2>&1
chmod 666 /tmp/passtheticket_web_response.txt /tmp/klist.txt "$LOG" 2>/dev/null || true
if grep -q "FLAG_PASSTHETICKET_SSO_882910" /tmp/passtheticket_web_response.txt && grep -q "KEYRING:persistent:" /tmp/klist.txt; then
    echo "[+] Web SSO hoạt động ổn định trên Linux Kernel Keyring."
fi
EOFMATRIX

chown alice:alice /home/alice/run_passtheticket_matrix.sh
chmod 755 /home/alice/run_passtheticket_matrix.sh
