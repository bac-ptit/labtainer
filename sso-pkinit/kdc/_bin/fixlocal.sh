#!/bin/bash
PASSWORD=$1
USER=$2

echo $PASSWORD | sudo -S sh -c 'grep -q "ca.lab.lan" /etc/hosts || echo "172.25.0.10 ca.lab.lan ca" >> /etc/hosts'
echo $PASSWORD | sudo -S sh -c 'grep -q "kdc.lab.lan" /etc/hosts || echo "172.25.0.20 kdc.lab.lan kdc" >> /etc/hosts'
echo $PASSWORD | sudo -S sh -c 'grep -q "app.lab.lan" /etc/hosts || echo "172.25.0.30 app.lab.lan app" >> /etc/hosts'
echo $PASSWORD | sudo -S sh -c 'grep -q "client.lab.lan" /etc/hosts || echo "172.25.0.50 client.lab.lan client" >> /etc/hosts'

echo $PASSWORD | sudo -S chown -R root:root /var/lib/krb5 /var/lib/krb5kdc /etc/krb5.conf /etc/krb5kdc
echo $PASSWORD | sudo -S chmod 755 /var/lib/krb5 /etc/krb5kdc
echo $PASSWORD | sudo -S chmod 700 /var/lib/krb5kdc
echo $PASSWORD | sudo -S chmod 600 /var/lib/krb5kdc/kdc.key
echo $PASSWORD | sudo -S chmod 644 /var/lib/krb5kdc/kdc.crt /var/lib/krb5/ca_root.crt /var/lib/krb5/kdc_crl.pem /etc/krb5.conf
echo $PASSWORD | sudo -S touch /var/log/krb5kdc.log /var/log/kadmin.log
echo $PASSWORD | sudo -S chmod 640 /var/log/krb5kdc.log /var/log/kadmin.log

if [ ! -f /var/lib/krb5kdc/principal ]; then
    echo $PASSWORD | sudo -S kdb5_util create -s -P MasterKey2026!
fi

echo $PASSWORD | sudo -S kadmin.local -q "add_principal -pw AppKey2026! HTTP/app.lab.lan@LAB.LAN" 2>/dev/null || true
echo $PASSWORD | sudo -S kadmin.local -q "add_principal -pw AppKey2026! host/app.lab.lan@LAB.LAN" 2>/dev/null || true
echo $PASSWORD | sudo -S kadmin.local -q "add_principal +requires_preauth -nokey alice@LAB.LAN" 2>/dev/null || true
echo $PASSWORD | sudo -S kadmin.local -q "add_principal +requires_preauth -nokey bob@LAB.LAN" 2>/dev/null || true
echo $PASSWORD | sudo -S kadmin.local -q "add_principal +requires_preauth -nokey alice_revoked@LAB.LAN" 2>/dev/null || true

echo $PASSWORD | sudo -S systemctl daemon-reload 2>/dev/null || true
echo $PASSWORD | sudo -S service krb5-kdc restart || echo $PASSWORD | sudo -S /usr/sbin/krb5kdc
echo $PASSWORD | sudo -S service krb5-admin-server restart || true

# Install PKINIT anomaly/rejection detector
echo $PASSWORD | sudo -S tee /usr/local/bin/pkinit_detector.sh <<'EOFDET' >/dev/null
#!/bin/bash
LOG_OUT="/var/log/pkinit_alert.log"
touch "$LOG_OUT" 2>/dev/null || true
chmod 666 "$LOG_OUT" 2>/dev/null || true
TS=$(date -u +"%Y-%m-%dT%H:%M:%SZ")
echo "=== PKINIT KDC Detection Report ($TS) ===" | tee -a "$LOG_OUT"
grep -hE "PREAUTH_FAILED|CLIENT_REVOKED|Client name mismatch|PKINIT|AS_REQ|NEEDED_PREAUTH" /var/log/krb5kdc.log /var/log/auth.log 2>/dev/null | tail -n 25 | tee -a "$LOG_OUT" || true
EOFDET
echo $PASSWORD | sudo -S chmod 755 /usr/local/bin/pkinit_detector.sh
echo "[KDC] MIT Kerberos KDC running with PKINIT enabled."
