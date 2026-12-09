#!/bin/bash
PASSWORD=$1
USER=$2

echo $PASSWORD | sudo -S sh -c 'grep -q "kdc.lab.lan" /etc/hosts || echo "172.25.0.10 kdc.lab.lan kdc" >> /etc/hosts'
echo $PASSWORD | sudo -S sh -c 'grep -q "web.lab.lan" /etc/hosts || echo "172.25.0.20 web.lab.lan web" >> /etc/hosts'
echo $PASSWORD | sudo -S sh -c 'grep -q "client.lab.lan" /etc/hosts || echo "172.25.0.50 client.lab.lan client" >> /etc/hosts'

echo $PASSWORD | sudo -S rm -f /etc/apache2/http.keytab
echo $PASSWORD | sudo -S ktutil <<'EOFKT'
add_entry -password -p HTTP/web.lab.lan@LAB.LAN -k 1 -e aes256-cts-hmac-sha1-96
AppKey2026!
wkt /etc/apache2/http.keytab
quit
EOFKT

echo $PASSWORD | sudo -S ln -sf /etc/apache2/http.keytab /etc/krb5.keytab
echo $PASSWORD | sudo -S chown root:www-data /etc/apache2/http.keytab
echo $PASSWORD | sudo -S chmod 640 /etc/apache2/http.keytab

echo $PASSWORD | sudo -S tee /etc/apache2/sites-available/replayskew-app.conf <<'EOFCONF' >/dev/null
<VirtualHost *:80>
    ServerName web.lab.lan
    DocumentRoot /var/www/html

    <Directory "/var/www/html/portal">
        AuthType GSSAPI
        AuthName "Time-Synchronized SPNEGO Portal"
        GssapiCredStore keytab:/etc/apache2/http.keytab
        GssapiBasicAuth Off
        GssapiLocalName On
        Require valid-user
    </Directory>
</VirtualHost>
EOFCONF

echo $PASSWORD | sudo -S a2ensite replayskew-app.conf >/dev/null 2>&1
echo $PASSWORD | sudo -S a2dissite 000-default.conf >/dev/null 2>&1

# Install rcache-ctl helper to toggle KRB5RCACHETYPE=none vs dfl
echo $PASSWORD | sudo -S tee /usr/local/sbin/rcache-ctl <<'EOFCTL' >/dev/null
#!/bin/bash
ENVVARS="/etc/apache2/envvars"
case "${1:-}" in
    disable)
        sed -i '/KRB5RCACHETYPE/d;/KRB5RCACHEDIR/d' "$ENVVARS"
        echo "export KRB5RCACHETYPE=none" >> "$ENVVARS"
        service apache2 restart >/dev/null 2>&1
        echo "[rcache-ctl] Replay Cache DISABLED (KRB5RCACHETYPE=none) - Vulnerable Mode."
        ;;
    enable)
        sed -i '/KRB5RCACHETYPE/d;/KRB5RCACHEDIR/d' "$ENVVARS"
        echo "export KRB5RCACHETYPE=dfl" >> "$ENVVARS"
        echo "export KRB5RCACHEDIR=/var/tmp" >> "$ENVVARS"
        chmod 1777 /var/tmp
        rm -f /var/tmp/HTTP* 2>/dev/null || true
        service apache2 restart >/dev/null 2>&1
        echo "[rcache-ctl] Replay Cache ENABLED (KRB5RCACHETYPE=dfl, KRB5RCACHEDIR=/var/tmp)."
        ;;
    status)
        grep -E "KRB5RCACHETYPE|KRB5RCACHEDIR" "$ENVVARS" || echo "(default)"
        ls -la /var/tmp/ 2>/dev/null | grep -E "HTTP|rc|www-data" || echo "(no rcache file in /var/tmp)"
        systemctl is-active apache2
        ;;
    *)
        echo "usage: $0 {disable|enable|status}"
        exit 1
        ;;
esac
EOFCTL
echo $PASSWORD | sudo -S chmod 755 /usr/local/sbin/rcache-ctl

# Install Web replay detector
echo $PASSWORD | sudo -S tee /usr/local/bin/replay_detector.sh <<'EOFDET' >/dev/null
#!/bin/bash
LOG_OUT="/var/log/replay_alert.log"
touch "$LOG_OUT" 2>/dev/null || true
chmod 666 "$LOG_OUT" 2>/dev/null || true
TS=$(date -u +"%Y-%m-%dT%H:%M:%SZ")
echo "=== Web Replay Cache & GSSAPI Detection ($TS) ===" | tee -a "$LOG_OUT"
grep -E "Request is a replay|GSS ERROR" /var/log/apache2/error.log 2>/dev/null | tail -n 10 | tee -a "$LOG_OUT" || true
EOFDET
echo $PASSWORD | sudo -S chmod 755 /usr/local/bin/replay_detector.sh

# Start in vulnerable state (replay cache disabled) so student can observe & remediate
echo $PASSWORD | sudo -S /usr/local/sbin/rcache-ctl disable
