#!/bin/bash
PASSWORD=$1
USER=$2

echo $PASSWORD | sudo -S sh -c 'grep -q "kdc.lab.lan" /etc/hosts || echo "172.25.0.10 kdc.lab.lan kdc" >> /etc/hosts'
echo $PASSWORD | sudo -S sh -c 'grep -q "web.lab.lan" /etc/hosts || echo "172.25.0.20 web.lab.lan web" >> /etc/hosts'
echo $PASSWORD | sudo -S sh -c 'grep -q "db.lab.lan" /etc/hosts || echo "172.25.0.30 db.lab.lan db" >> /etc/hosts'
echo $PASSWORD | sudo -S sh -c 'grep -q "client.lab.lan" /etc/hosts || echo "172.25.0.50 client.lab.lan client" >> /etc/hosts'

echo $PASSWORD | sudo -S rm -f /etc/apache2/http.keytab
echo $PASSWORD | sudo -S ktutil <<EOFKT
add_entry -password -p HTTP/web.lab.lan@LAB.LAN -k 1 -e aes256-cts-hmac-sha1-96
WebKey2026!
add_entry -password -p HTTP/web.lab.lan@LAB.LAN -k 1 -e aes128-cts-hmac-sha1-96
WebKey2026!
add_entry -password -p HTTP/web.lab.lan@LAB.LAN -k 1 -e rc4-hmac
WebKey2026!
wkt /etc/apache2/http.keytab
quit
EOFKT

echo $PASSWORD | sudo -S ln -sf /etc/apache2/http.keytab /etc/krb5.keytab
echo $PASSWORD | sudo -S chown root:www-data /etc/apache2/http.keytab
echo $PASSWORD | sudo -S chmod 640 /etc/apache2/http.keytab

echo $PASSWORD | sudo -S mkdir -p /run/apache2/clientcache /var/lib/apache2/clientcache
echo $PASSWORD | sudo -S chown -R www-data:www-data /run/apache2/clientcache /var/lib/apache2/clientcache
echo $PASSWORD | sudo -S chmod 755 /var/lib/apache2/clientcache

echo $PASSWORD | sudo -S tee /etc/apache2/sites-available/portal.conf <<'EOFCONF' >/dev/null
<VirtualHost *:80>
    ServerName web.lab.lan
    DocumentRoot /var/www/html

    <Directory "/var/www/html/portal">
        AuthType GSSAPI
        AuthName "Enterprise Multi-tier SSO Portal"
        GssapiCredStore keytab:/etc/apache2/http.keytab
        GssapiBasicAuth Off
        GssapiLocalName On
        GssapiDelegCcacheDir /var/lib/apache2/clientcache
        Require valid-user
    </Directory>
</VirtualHost>
EOFCONF

echo $PASSWORD | sudo -S mkdir -p /var/www/html/portal
echo $PASSWORD | sudo -S tee /var/www/html/portal/query_salary.php <<'EOFPHP' >/dev/null
<?php
header('Content-Type: application/json');

$user = isset($_SERVER['REMOTE_USER']) ? $_SERVER['REMOTE_USER'] : 'anonymous';
$deleg_ccache = isset($_SERVER['KRB5CCNAME']) ? $_SERVER['KRB5CCNAME'] : '';

if (!$deleg_ccache) {
    http_response_code(403);
    echo json_encode(array(
        "status" => 403,
        "error" => "No delegated Kerberos credential cache (KRB5CCNAME) received from client.",
        "authenticated_user" => $user
    ), JSON_PRETTY_PRINT);
    exit;
}

$db_url = "http://db.lab.lan:8080/api/salary?user=" . urlencode($user);
$cmd = "KRB5CCNAME=" . escapeshellarg($deleg_ccache) . " curl -s --negotiate -u : " . escapeshellarg($db_url);
$db_json = shell_exec($cmd);

if ($db_json) {
    echo $db_json;
} else {
    http_response_code(502);
    echo json_encode(array("status" => 502, "error" => "Backend DB query failed"), JSON_PRETTY_PRINT);
}
?>
EOFPHP

echo $PASSWORD | sudo -S a2enmod auth_gssapi headers php7.4 2>/dev/null || true
echo $PASSWORD | sudo -S a2dissite 000-default.conf >/dev/null 2>&1 || true
echo $PASSWORD | sudo -S a2ensite portal.conf >/dev/null 2>&1 || true
echo $PASSWORD | sudo -S service apache2 restart

echo $PASSWORD | sudo -S tee /usr/local/bin/delegation_web_detector.sh <<'EOFWD' >/dev/null
#!/bin/bash
LOG="/var/log/delegation_web_alert.log"
touch "$LOG" 2>/dev/null || true
chmod 666 "$LOG" 2>/dev/null || true
TS=$(date -u +"%Y-%m-%dT%H:%M:%SZ")
echo "=== Web Delegated Ccache Audit ($TS) ===" | tee -a "$LOG"
for cc in /var/lib/apache2/clientcache/*; do
    [ -e "$cc" ] || continue
    if klist -f -c "$cc" 2>/dev/null | grep -q "krbtgt/LAB.LAN@LAB.LAN"; then
        PRINC=$(klist -c "$cc" 2>/dev/null | awk '/Default principal:/ {print $3}')
        echo "$TS [ALERT][UNCONSTRAINED-TGT] Full forwardable TGT stored on Web: file=$cc principal=$PRINC" | tee -a "$LOG"
    fi
done
EOFWD
echo $PASSWORD | sudo -S chmod 755 /usr/local/bin/delegation_web_detector.sh
