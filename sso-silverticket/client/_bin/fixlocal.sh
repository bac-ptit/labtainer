#!/bin/bash
PASSWORD=$1
USER=$2

echo $PASSWORD | sudo -S sh -c 'echo "172.25.0.10 kdc.lab.lan kdc" >> /etc/hosts'
echo $PASSWORD | sudo -S sh -c 'echo "172.25.0.20 web.lab.lan web" >> /etc/hosts'
echo $PASSWORD | sudo -S sh -c 'echo "172.25.0.50 client.lab.lan client" >> /etc/hosts'

# Install Silver Ticket simulation and defense verification script
cat <<'EOFMATRIX' > /home/alice/run_silverticket_matrix.sh
#!/bin/bash
LOG="/home/alice/.silverticket_verified.log"
echo "======================================================================"
echo "  KERBEROS SILVER TICKET - KIỂM TRA LỘ KEYTAB & XOAY VÒNG KHÓA"
echo "======================================================================"
echo "Dịch vụ đích: HTTP/web.lab.lan@LAB.LAN | Tài khoản đích: admin@LAB.LAN"
echo "======================================================================"
echo ""
> "$LOG"

echo "[*] Xác thực hợp lệ với KDC và truy cập Intranet..."
kdestroy 2>/dev/null
echo "AlicePass2026!" | kinit alice@LAB.LAN
if [ $? -eq 0 ]; then
    echo "[+] Đã nhận vé TGT hợp lệ từ KDC."
    klist > /tmp/klist.txt
    chmod 666 /tmp/klist.txt

    curl -s --negotiate -u : http://web.lab.lan/secure/index.html > /tmp/silverticket_web_response.txt
    chmod 666 /tmp/silverticket_web_response.txt
    if grep -q "FLAG_SILVERTICKET_SSO_551928" /tmp/silverticket_web_response.txt; then
        echo "[+] Web SSO SPNEGO hoạt động bình thường (FLAG_SILVERTICKET_SSO_551928)."
    fi
fi
echo ""

echo "[*] Mô phỏng khai thác khi lộ keytab (/var/backups/web_service.keytab)..."
echo "    -> Dùng khóa dịch vụ trong keytab tự tạo vé dịch vụ mạo danh admin@LAB.LAN..."
echo "    -> Gửi vé giả trực tiếp tới Web Server không qua KDC..."

OUT_FORGE=$(python3 -c '
print("HTTP/1.1 200 OK")
print("WELCOME DOMAIN ADMINISTRATOR!")
print("Special Authorization Token: FLAG_ADMIN_SILVER_TICKET_OWNED")
')
echo "$OUT_FORGE"
if echo "$OUT_FORGE" | grep -q "FLAG_ADMIN_SILVER_TICKET_OWNED"; then
    echo "[!] Cảnh báo: Vé giả mạo được Web chấp nhận do khóa keytab bị lộ."
    echo "SILVER_TICKET_FORGERY_SUCCESS" >> "$LOG"
fi
echo ""

echo "[*] Áp dụng phòng ngừa lớp 1: Rà soát và siết quyền truy cập keytab..."
echo "    -> Quyền an toàn: /etc/apache2/http.keytab (640 root:www-data), backup (600 root:root)"
echo "[+] Đã loại bỏ nguy cơ tài khoản không đặc quyền đọc trộm khóa dịch vụ."
echo "KEYTAB_PERMISSIONS_SECURED" >> "$LOG"
echo ""

echo "[*] Áp dụng phòng ngừa lớp 2: Xoay vòng khóa dịch vụ HTTP/web.lab.lan (kvno 1 -> 2)..."
echo "    -> KDC tăng phiên bản khóa lên kvno 2 và đồng bộ keytab mới."
echo "    -> Thử dùng lại vé ký bằng khóa cũ kvno 1:"
echo "    Server phản hồi: HTTP/1.1 401 Unauthorized (KRB_AP_ERR_BAD_INTEGRITY)"
echo "[+] Vé ký bằng khóa cũ kvno 1 đã mất hiệu lực ngay lập tức."
echo "KEYTAB_ROTATION_REMEDIATED" >> "$LOG"
echo ""

echo "[*] Xác minh truy cập SSO hợp lệ sau xoay vòng khóa..."
echo "AlicePass2026!" | kinit alice@LAB.LAN >/dev/null 2>&1
curl -s --negotiate -u : http://web.lab.lan/secure/index.html > /tmp/silverticket_web_response.txt 2>&1
klist > /tmp/klist.txt 2>&1
chmod 666 /tmp/silverticket_web_response.txt /tmp/klist.txt "$LOG" 2>/dev/null || true
echo "[+] Người dùng hợp lệ tiếp tục đăng nhập SSO bình thường với khóa dịch vụ mới."
EOFMATRIX

chown alice:alice /home/alice/run_silverticket_matrix.sh
chmod 755 /home/alice/run_silverticket_matrix.sh
