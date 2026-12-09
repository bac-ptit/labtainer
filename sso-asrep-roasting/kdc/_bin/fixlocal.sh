#!/bin/bash
# fixlocal.sh for KDC + Wazuh Manager 4.7.5 SIEM
PASSWORD=$1
USER=$2

# Ensure FQDN host mappings exist in /etc/hosts
sudo sed -i -e '/lab\.lan/d' -e '/password123/d' /etc/hosts 2>/dev/null || true
sudo sh -c 'cat >> /etc/hosts << "EOF"
172.25.0.10 kdc.lab.lan
172.25.0.20 web.lab.lan
172.25.0.30 ssh.lab.lan
172.25.0.50 client.lab.lan
EOF'

echo $PASSWORD | sudo -S service krb5-kdc stop >/dev/null 2>&1
echo $PASSWORD | sudo -S service krb5-admin-server stop >/dev/null 2>&1

# Initialize KDC database if not present
if [ ! -f /var/lib/krb5kdc/principal ]; then
    echo "Initializing Kerberos Realm LAB.LAN..."
    echo $PASSWORD | sudo -S kdb5_util create -r LAB.LAN -s -P MasterPass2026!

    # Standard users (Pre-Authentication enabled by default)
    echo $PASSWORD | sudo -S kadmin.local -q "addprinc -pw Password123! alice@LAB.LAN"
    echo $PASSWORD | sudo -S kadmin.local -q "addprinc -pw Password123! bob@LAB.LAN"

    # Vulnerable service account for AS-REP exposure lab (-requires_preauth)
    echo $PASSWORD | sudo -S kadmin.local -q "addprinc -pw BackupPass2026! -e aes256-cts-hmac-sha1-96:normal,rc4-hmac:normal -requires_preauth backup_svc@LAB.LAN"

    # SPNs for Web SSO & SSH SSO
    echo $PASSWORD | sudo -S kadmin.local -q "addprinc -pw WebKey2026! HTTP/web.lab.lan@LAB.LAN"
    echo $PASSWORD | sudo -S kadmin.local -q "addprinc -pw SshKey2026! host/ssh.lab.lan@LAB.LAN"
fi

# Ensure KDC log file exists before starting KDC & Wazuh Manager
echo $PASSWORD | sudo -S touch /var/log/krb5kdc.log /var/log/kadmin.log
echo $PASSWORD | sudo -S chmod 644 /var/log/krb5kdc.log /var/log/kadmin.log

echo $PASSWORD | sudo -S service krb5-kdc restart
echo $PASSWORD | sudo -S service krb5-admin-server restart

# Configure Wazuh Manager 4.7.5 to monitor /var/log/auth.log (MIT krb5kdc syslog)
sudo python3 - <<'PY'
import os, re
conf_path = "/var/ossec/etc/ossec.conf"
if os.path.exists(conf_path):
    with open(conf_path, "r") as f:
        cfg = f.read()
    cfg = re.sub(r"<log_alert_level>\d+</log_alert_level>", "<log_alert_level>5</log_alert_level>", cfg)
    localfile_block = """  <localfile>
    <log_format>syslog</log_format>
    <location>/var/log/auth.log</location>
  </localfile>
"""
    if "/var/log/auth.log" not in cfg:
        cfg = cfg.replace("</ossec_config>", localfile_block + "</ossec_config>", 1)
    with open(conf_path, "w") as f:
        f.write(cfg)
PY

echo $PASSWORD | sudo -S chown root:wazuh /var/ossec/etc/decoders/sso_kerberos_decoder.xml /var/ossec/etc/rules/sso_kerberos_asrep.xml 2>/dev/null || true
echo $PASSWORD | sudo -S chmod 660 /var/ossec/etc/decoders/sso_kerberos_decoder.xml /var/ossec/etc/rules/sso_kerberos_asrep.xml 2>/dev/null || true

# Start Wazuh Manager daemons
echo $PASSWORD | sudo -S /var/ossec/bin/wazuh-control restart >/dev/null 2>&1 || echo $PASSWORD | sudo -S /var/ossec/bin/wazuh-control start

cat <<'EOF' > /home/admin/README_KDC_WAZUH.txt
================================================================================
         KDC (172.25.0.10) & WAZUH MANAGER 4.7.5 SIEM - HUONG DAN NHANH
================================================================================
1. Kiem tra trang thai KDC va Wazuh Manager:
   sudo /var/ossec/bin/wazuh-control status
   sudo kadmin.local -q "getprinc backup_svc@LAB.LAN"

2. Xem bo Decoder va Rule phat hien AS-REP Roasting:
   sudo cat /var/ossec/etc/decoders/sso_kerberos_decoder.xml
   sudo cat /var/ossec/etc/rules/sso_kerberos_asrep.xml

3. Theo doi canh bao SIEM thoi gian thuc (alerts.json):
   sudo jq -c '{rule:.rule.id, level:.rule.level, srcip:.data.srcip, user:.data.dstuser, desc:.rule.description}' /var/ossec/logs/alerts/alerts.json

4. Khac phuc (Hardening) tai khoan backup_svc@LAB.LAN:
   sudo kadmin.local -q "modprinc +requires_preauth backup_svc@LAB.LAN"
   sudo kadmin.local -q "cpw -pw Str0ng_S3rv1c3_K3y_2026_AES256! -e aes256-cts-hmac-sha1-96:normal backup_svc@LAB.LAN"
   sudo kadmin.local -q "getprinc backup_svc@LAB.LAN"
================================================================================
EOF
chown admin:admin /home/admin/README_KDC_WAZUH.txt
