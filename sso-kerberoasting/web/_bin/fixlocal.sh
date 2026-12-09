#!/bin/bash
PASSWORD=$1
USER=$2

echo $PASSWORD | sudo -S sh -c 'grep -q "kdc.lab.lan" /etc/hosts || echo "172.25.0.10 kdc.lab.lan kdc" >> /etc/hosts'
echo $PASSWORD | sudo -S sh -c 'grep -q "web.lab.lan" /etc/hosts || echo "172.25.0.20 web.lab.lan web" >> /etc/hosts'
echo $PASSWORD | sudo -S sh -c 'grep -q "client.lab.lan" /etc/hosts || echo "172.25.0.50 client.lab.lan client" >> /etc/hosts'

# Generate keytab for HTTP/web.lab.lan with a single RC4-HMAC key.
# The KDC principal is RC4-only, so the service ticket is etype 23 and the
# keytab must not contain an AES entry (Apache would otherwise negotiate AES
# and fail to decrypt the RC4 service ticket).
echo $PASSWORD | sudo -S rm -f /etc/apache2/http.keytab
echo $PASSWORD | sudo -S ktutil <<'EOFKT'
add_entry -password -p HTTP/web.lab.lan@LAB.LAN -k 1 -e rc4-hmac
Summer2026!
wkt /etc/apache2/http.keytab
quit
EOFKT

echo $PASSWORD | sudo -S ln -sf /etc/apache2/http.keytab /etc/krb5.keytab
echo $PASSWORD | sudo -S chown root:www-data /etc/apache2/http.keytab
echo $PASSWORD | sudo -S chmod 644 /etc/apache2/http.keytab

# Configure Apache
echo $PASSWORD | sudo -S tee /etc/apache2/sites-available/kerberoast-app.conf <<'EOFCONF'
<VirtualHost *:80>
    ServerName web.lab.lan
    DocumentRoot /var/www/html

    <Directory "/var/www/html/secure">
        AuthType GSSAPI
        AuthName "Enterprise Kerberos SPNEGO Portal"
        GssapiCredStore keytab:/etc/apache2/http.keytab
        GssapiBasicAuth Off
        GssapiLocalName On
        Require valid-user
    </Directory>
</VirtualHost>
EOFCONF

echo $PASSWORD | sudo -S a2ensite kerberoast-app.conf >/dev/null 2>&1
echo $PASSWORD | sudo -S a2dissite 000-default.conf >/dev/null 2>&1
echo $PASSWORD | sudo -S service apache2 restart

echo "[WEB] Apache HTTP SPNEGO portal running."
