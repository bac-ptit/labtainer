#!/bin/bash
PASSWORD=$1
USER=$2

echo $PASSWORD | sudo -S sh -c 'echo "172.25.0.10 kdc.lab.lan kdc" >> /etc/hosts'
echo $PASSWORD | sudo -S sh -c 'echo "172.25.0.20 web.lab.lan web" >> /etc/hosts'
echo $PASSWORD | sudo -S sh -c 'echo "172.25.0.50 client.lab.lan client" >> /etc/hosts'

# Generate service keytab with kvno 1
echo $PASSWORD | sudo -S ktutil <<'EOFKT'
add_entry -password -p HTTP/web.lab.lan@LAB.LAN -k 1 -e aes256-cts-hmac-sha1-96
ServiceSecret2026!
wkt /etc/apache2/http.keytab
wkt /var/backups/web_service.keytab
quit
EOFKT

echo $PASSWORD | sudo -S ln -sf /etc/apache2/http.keytab /etc/krb5.keytab
echo $PASSWORD | sudo -S chown root:www-data /etc/apache2/http.keytab
echo $PASSWORD | sudo -S chmod 644 /etc/apache2/http.keytab

# Simulate leaked backup keytab (world-readable)
echo $PASSWORD | sudo -S chmod 666 /var/backups/web_service.keytab

# Configure Apache
echo $PASSWORD | sudo -S tee /etc/apache2/sites-available/silverticket-app.conf <<'EOFCONF'
<VirtualHost *:80>
    ServerName web.lab.lan
    DocumentRoot /var/www/html

    <Directory "/var/www/html/secure">
        AuthType GSSAPI
        AuthName "Enterprise Protected Intranet"
        GssapiCredStore keytab:/etc/apache2/http.keytab
        GssapiBasicAuth Off
        GssapiLocalName On
        Require valid-user
    </Directory>
</VirtualHost>
EOFCONF

echo $PASSWORD | sudo -S a2ensite silverticket-app.conf >/dev/null 2>&1
echo $PASSWORD | sudo -S a2dissite 000-default.conf >/dev/null 2>&1
echo $PASSWORD | sudo -S service apache2 restart

echo "[WEB] Apache HTTP SPNEGO running with admin console."

# Install Keytab & Apache GSSAPI Anomaly Detector
echo $PASSWORD | sudo -S tee /usr/local/bin/keytab_audit_detector.sh <<'EOFDET' >/dev/null
#!/bin/bash
LOG_OUT="/var/log/keytab_audit_alert.log"
sudo touch "$LOG_OUT" 2>/dev/null || touch "$LOG_OUT"
sudo chmod 666 "$LOG_OUT" 2>/dev/null || chmod 666 "$LOG_OUT" 2>/dev/null || true
TS=$(date -u +"%Y-%m-%dT%H:%M:%SZ")
echo "=== Keytab & GSSAPI Audit ($TS) ===" | tee -a "$LOG_OUT"
for kt in /etc/apache2/http.keytab /var/backups/web_service.keytab; do
    if [ -e "$kt" ]; then
        MODE=$(stat -c "%a" "$kt")
        OWNER=$(stat -c "%U:%G" "$kt")
        if [ "$MODE" = "644" ] || [ "$MODE" = "666" ] || [ "$MODE" = "777" ]; then
            echo "$TS [ALERT][KEYTAB-PERM] Over-permissive keytab: $kt mode=$MODE owner=$OWNER" | tee -a "$LOG_OUT"
        else
            echo "$TS [OK][KEYTAB-PERM] Hardened keytab: $kt mode=$MODE owner=$OWNER" | tee -a "$LOG_OUT"
        fi
    fi
done
grep -E "GSS ERROR|not found in keytab|wrong principal" /var/log/apache2/error.log 2>/dev/null | tail -n 10 | tee -a "$LOG_OUT" || true
EOFDET
echo $PASSWORD | sudo -S chmod 755 /usr/local/bin/keytab_audit_detector.sh
