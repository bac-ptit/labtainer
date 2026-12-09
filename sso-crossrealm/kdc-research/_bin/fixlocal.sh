#!/bin/bash
PASSWORD=$1
USER=$2

echo $PASSWORD | sudo -S sh -c 'echo "172.25.0.10 kdc-student.lab kdc-student" >> /etc/hosts'
echo $PASSWORD | sudo -S sh -c 'echo "172.25.0.20 kdc-research.lab kdc-research" >> /etc/hosts'
echo $PASSWORD | sudo -S sh -c 'echo "172.25.0.30 app.research.lab app" >> /etc/hosts'
echo $PASSWORD | sudo -S sh -c 'echo "172.25.0.50 client.lab client" >> /etc/hosts'

# Init KDC database
if [ ! -f /var/lib/krb5kdc/principal ]; then
    echo $PASSWORD | sudo -S kdb5_util create -s -P MasterKeyResearch2026!
fi

# Add Service Principals for App
echo $PASSWORD | sudo -S kadmin.local -q "add_principal -pw AppKey2026! HTTP/app.research.lab@RESEARCH.LAB" 2>/dev/null || true
echo $PASSWORD | sudo -S kadmin.local -q "add_principal -pw AppKey2026! host/app.research.lab@RESEARCH.LAB" 2>/dev/null || true

# Add Inter-realm Trust Principal: krbtgt/RESEARCH.LAB@STUDENT.LAB with matching shared password and AES-256
echo $PASSWORD | sudo -S kadmin.local -q "add_principal -e aes256-cts-hmac-sha1-96:normal -pw CrossRealmSecret2026! krbtgt/RESEARCH.LAB@STUDENT.LAB" 2>/dev/null || true

echo $PASSWORD | sudo -S service krb5-kdc restart || echo $PASSWORD | sudo -S /usr/sbin/krb5kdc
echo $PASSWORD | sudo -S service krb5-admin-server restart || true
echo "[KDC-RESEARCH] Destination Realm RESEARCH.LAB initialized with Cross-Realm Trust."
echo $PASSWORD | sudo -S touch /var/log/krb5kdc.log /var/log/kadmin.log
echo $PASSWORD | sudo -S chmod 640 /var/log/krb5kdc.log /var/log/kadmin.log
echo $PASSWORD | sudo -S systemctl daemon-reload 2>/dev/null || true
echo $PASSWORD | sudo -S service krb5-kdc restart || true
echo $PASSWORD | sudo -S tee /usr/local/bin/crossrealm_detector.sh <<'EOFDET' >/dev/null
#!/bin/bash
LOG_OUT="/var/log/crossrealm_alert.log"
touch "$LOG_OUT" 2>/dev/null || true
chmod 666 "$LOG_OUT" 2>/dev/null || true
TS=$(date -u +"%Y-%m-%dT%H:%M:%SZ")
echo "=== Cross-Realm KDC Detection ($TS) ===" | tee -a "$LOG_OUT"
grep -E "UNKNOWN_SERVER|EVIL\.LAB|krbtgt/RESEARCH\.LAB|TGS_REQ|AS_REQ" /var/log/krb5kdc.log 2>/dev/null | tail -n 20 | tee -a "$LOG_OUT" || true
EOFDET
echo $PASSWORD | sudo -S chmod 755 /usr/local/bin/crossrealm_detector.sh
