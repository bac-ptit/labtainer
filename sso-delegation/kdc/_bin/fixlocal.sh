#!/bin/bash
PASSWORD=$1
USER=$2

echo $PASSWORD | sudo -S sh -c 'grep -q "kdc.lab.lan" /etc/hosts || echo "172.25.0.10 kdc.lab.lan kdc" >> /etc/hosts'
echo $PASSWORD | sudo -S sh -c 'grep -q "web.lab.lan" /etc/hosts || echo "172.25.0.20 web.lab.lan web" >> /etc/hosts'
echo $PASSWORD | sudo -S sh -c 'grep -q "db.lab.lan" /etc/hosts || echo "172.25.0.30 db.lab.lan db" >> /etc/hosts'
echo $PASSWORD | sudo -S sh -c 'grep -q "client.lab.lan" /etc/hosts || echo "172.25.0.50 client.lab.lan client" >> /etc/hosts'

echo $PASSWORD | sudo -S touch /var/log/krb5kdc.log /var/log/kadmin.log
echo $PASSWORD | sudo -S chmod 640 /var/log/krb5kdc.log /var/log/kadmin.log

echo $PASSWORD | sudo -S service krb5-kdc stop >/dev/null 2>&1
echo $PASSWORD | sudo -S service krb5-admin-server stop >/dev/null 2>&1

if [ ! -f /var/lib/krb5kdc/principal ]; then
    echo "Initializing Kerberos Realm LAB.LAN for Multi-tier Delegation..."
    echo $PASSWORD | sudo -S kdb5_util create -r LAB.LAN -s -P MasterPass2026!
    echo $PASSWORD | sudo -S kadmin.local -q "addprinc -pw Password123! alice@LAB.LAN"
    echo $PASSWORD | sudo -S kadmin.local -q "addprinc -pw Password123! bob@LAB.LAN"
    echo $PASSWORD | sudo -S kadmin.local -q "addprinc -pw MasterAdminPass2026! admin@LAB.LAN"
    echo $PASSWORD | sudo -S kadmin.local -q "addprinc -pw WebKey2026! HTTP/web.lab.lan@LAB.LAN"
    echo $PASSWORD | sudo -S kadmin.local -q "addprinc -pw DbKey2026! HTTP/db.lab.lan@LAB.LAN"
    echo $PASSWORD | sudo -S kadmin.local -q "addprinc -pw DbKey2026! database/db.lab.lan@LAB.LAN"
    echo $PASSWORD | sudo -S kadmin.local -q "addprinc -pw SshDbKey2026! host/db.lab.lan@LAB.LAN"
fi

echo $PASSWORD | sudo -S systemctl daemon-reload 2>/dev/null || true
echo $PASSWORD | sudo -S service krb5-kdc restart
echo $PASSWORD | sudo -S service krb5-admin-server restart

echo $PASSWORD | sudo -S tee /usr/local/bin/delegation_detector.sh <<'EOFDET' >/dev/null
#!/bin/bash
LOG_OUT="/var/log/delegation_alert.log"
touch "$LOG_OUT" 2>/dev/null || true
chmod 666 "$LOG_OUT" 2>/dev/null || true
TS=$(date -u +"%Y-%m-%dT%H:%M:%SZ")
echo "=== KDC Delegation Audit ($TS) ===" | tee -a "$LOG_OUT"
grep -hE "TGS_REQ.*172\.25\.0\.20.*host/db\.lab\.lan|host/db\.lab\.lan|HTTP/db\.lab\.lan|FORWARDABLE|admin@LAB\.LAN" /var/log/krb5kdc.log /var/log/auth.log 2>/dev/null | tail -n 25 | tee -a "$LOG_OUT" || true
EOFDET
echo $PASSWORD | sudo -S chmod 755 /usr/local/bin/delegation_detector.sh
