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
echo $PASSWORD | sudo -S kadmin.local -q "cpw -pw AlicePass2026! alice@LAB.LAN" >/dev/null 2>&1 || true

echo $PASSWORD | sudo -S kadmin.local -q "delprinc -force HTTP/web.lab.lan@LAB.LAN" >/dev/null 2>&1 || true
echo $PASSWORD | sudo -S kadmin.local -q "add_principal -pw Summer2026! -e rc4-hmac HTTP/web.lab.lan@LAB.LAN" 2>/dev/null || true
echo $PASSWORD | sudo -S kadmin.local -q "add_principal -pw Summer2026! app_svc@LAB.LAN" 2>/dev/null || true

echo $PASSWORD | sudo -S systemctl daemon-reload 2>/dev/null || true
echo $PASSWORD | sudo -S service krb5-kdc restart || echo $PASSWORD | sudo -S /usr/sbin/krb5kdc
echo $PASSWORD | sudo -S service krb5-admin-server restart || true
echo "[KDC] Kerberos KDC initialized for Kerberoasting lab."
