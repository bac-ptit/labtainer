#!/bin/bash
PASSWORD=$1
USER=$2

echo $PASSWORD | sudo -S sh -c 'grep -q "kdc.lab.lan" /etc/hosts || echo "172.25.0.10 kdc.lab.lan kdc" >> /etc/hosts'
echo $PASSWORD | sudo -S sh -c 'grep -q "web.lab.lan" /etc/hosts || echo "172.25.0.20 web.lab.lan web" >> /etc/hosts'
echo $PASSWORD | sudo -S sh -c 'grep -q "client.lab.lan" /etc/hosts || echo "172.25.0.50 client.lab.lan client" >> /etc/hosts'

echo $PASSWORD | sudo -S touch /var/log/krb5kdc.log /var/log/kadmin.log
echo $PASSWORD | sudo -S chmod 640 /var/log/krb5kdc.log /var/log/kadmin.log

if [ ! -f /var/lib/krb5kdc/principal ]; then
    echo $PASSWORD | sudo -S kdb5_util create -s -P MasterKey2026!
fi

echo $PASSWORD | sudo -S kadmin.local -q "add_principal -pw AlicePass2026! alice@LAB.LAN" 2>/dev/null || true
echo $PASSWORD | sudo -S kadmin.local -q "add_principal -pw AppKey2026! HTTP/web.lab.lan@LAB.LAN" 2>/dev/null || true

echo $PASSWORD | sudo -S systemctl daemon-reload 2>/dev/null || true
echo $PASSWORD | sudo -S service krb5-kdc restart || echo $PASSWORD | sudo -S /usr/sbin/krb5kdc
echo $PASSWORD | sudo -S service krb5-admin-server restart || true

echo $PASSWORD | sudo -S tee /usr/local/bin/kdc_skew_detector.sh <<'EOFDET' >/dev/null
#!/bin/bash
LOG_OUT="/var/log/kdc_skew_alert.log"
touch "$LOG_OUT" 2>/dev/null || true
chmod 666 "$LOG_OUT" 2>/dev/null || true
TS=$(date -u +"%Y-%m-%dT%H:%M:%SZ")
echo "=== KDC Clock Skew Detection ($TS) ===" | tee -a "$LOG_OUT"
grep -hE "Clock skew|SKEW|PREAUTH_FAILED|AS_REQ" /var/log/krb5kdc.log /var/log/auth.log 2>/dev/null | tail -n 15 | tee -a "$LOG_OUT" || true
EOFDET
echo $PASSWORD | sudo -S chmod 755 /usr/local/bin/kdc_skew_detector.sh
