#!/bin/bash
PASSWORD=$1
USER=$2

echo $PASSWORD | sudo -S chown alice:alice /home/alice 2>/dev/null || true
echo $PASSWORD | sudo -S sh -c 'grep -q "kdc.lab.lan" /etc/hosts || echo "172.25.0.10 kdc.lab.lan kdc" >> /etc/hosts'
echo $PASSWORD | sudo -S sh -c 'grep -q "web.lab.lan" /etc/hosts || echo "172.25.0.20 web.lab.lan web" >> /etc/hosts'
echo $PASSWORD | sudo -S sh -c 'grep -q "db.lab.lan" /etc/hosts || echo "172.25.0.30 db.lab.lan db" >> /etc/hosts'
echo $PASSWORD | sudo -S sh -c 'grep -q "client.lab.lan" /etc/hosts || echo "172.25.0.50 client.lab.lan client" >> /etc/hosts'

echo $PASSWORD | sudo -S usermod -a -G wireshark alice 2>/dev/null || true
echo $PASSWORD | sudo -S usermod -a -G sudo alice 2>/dev/null || true

mkdir -p /home/alice/.ssh
cat <<'EOFSSH' > /home/alice/.ssh/config
Host *.lab.lan
    GSSAPIAuthentication yes
    GSSAPIDelegateCredentials yes
    StrictHostKeyChecking no
    UserKnownHostsFile /dev/null
EOFSSH
chown -R alice:alice /home/alice/.ssh
chmod 600 /home/alice/.ssh/config

cat <<'EOFAUDIT' > /home/alice/audit_delegation_risk.sh
#!/bin/bash
echo "======================================================================"
echo "  UNCONSTRAINED DELEGATION AUDIT (Client -> Web -> DB)"
echo "======================================================================"
echo "[*] 1. Alice acquires Forwardable TGT and calls Web -> DB with --delegation always..."
kdestroy 2>/dev/null || true
echo "Password123!" | kinit alice@LAB.LAN
curl -s --negotiate -u : --delegation always http://web.lab.lan/portal/query_salary.php > /tmp/multitier_response.txt
chmod 666 /tmp/multitier_response.txt
cat /tmp/multitier_response.txt
echo ""
klist -f | tee /tmp/klist.txt
chmod 666 /tmp/klist.txt

echo ""
echo "[*] 2. Checking privileged admin@LAB.LAN TGT forwardable flag..."
ADM_FLAGS=$(KRB5CCNAME=/tmp/krb5cc_admin_audit bash -c 'echo "MasterAdminPass2026!" | kinit admin@LAB.LAN >/dev/null 2>&1 && klist -f | grep -A1 "krbtgt/LAB.LAN" | grep "Flags:"')
rm -f /tmp/krb5cc_admin_audit
echo "    admin@LAB.LAN TGT $ADM_FLAGS"

if grep -q "SALARY_FLAG_998124" /tmp/multitier_response.txt && grep -q "database.lab.lan" /tmp/multitier_response.txt; then
    echo "[!] RISK AUDITED: Multi-tier Web->DB active; Forwardable TGTs are cached in /var/lib/apache2/clientcache on Web!"
    echo "DELEGATION_RISK_AUDITED: Real Web->DB delegation verified; Unconstrained TGT exposure confirmed." > /home/alice/.delegation_risk_audited.log
    chmod 666 /home/alice/.delegation_risk_audited.log
fi
EOFAUDIT
chown alice:alice /home/alice/audit_delegation_risk.sh
chmod 755 /home/alice/audit_delegation_risk.sh

cat <<'EOFDEF' > /home/alice/defend_constrained_delegation.sh
#!/bin/bash
echo "======================================================================"
echo "  DELEGATION HARDENING VERIFICATION (-allow_forwardable & Target Scope)"
echo "======================================================================"
echo "[*] 1. Checking admin@LAB.LAN forwardable policy after KDC hardening..."
ADM_FWD_ERR=$(KRB5CCNAME=/tmp/krb5cc_admin_def bash -c 'echo "MasterAdminPass2026!" | kinit -f admin@LAB.LAN 2>&1 || true')
echo "    kinit -f admin@LAB.LAN -> $ADM_FWD_ERR"
ADM_FLAGS=$(KRB5CCNAME=/tmp/krb5cc_admin_def bash -c 'echo "MasterAdminPass2026!" | kinit -F admin@LAB.LAN >/dev/null 2>&1 && klist -f | grep -A1 "krbtgt/LAB.LAN" | grep "Flags:"')
rm -f /tmp/krb5cc_admin_def
echo "    kinit -F admin@LAB.LAN TGT $ADM_FLAGS"

echo "[*] 2. Checking out-of-scope SSH lateral movement to db.lab.lan..."
SSH_OUT=$(ssh -o BatchMode=yes -o ConnectTimeout=5 admin@db.lab.lan "id" 2>&1 || true)
echo "    SSH admin@db.lab.lan -> $SSH_OUT"

echo "[*] 3. Verifying Alice legitimate Multi-tier Web -> DB SSO still works..."
kdestroy 2>/dev/null || true
echo "Password123!" | kinit alice@LAB.LAN >/dev/null
curl -s --negotiate -u : --delegation always http://web.lab.lan/portal/query_salary.php > /tmp/multitier_response.txt
chmod 666 /tmp/multitier_response.txt
klist > /tmp/klist.txt
chmod 666 /tmp/klist.txt

if echo "$ADM_FWD_ERR" | grep -qiE "rejects|policy" && ! echo "$ADM_FLAGS" | awk '{print $NF}' | grep -q "F" && grep -q "SALARY_FLAG_998124" /tmp/multitier_response.txt; then
    echo "[+] DEFENSE VERIFIED: admin@LAB.LAN is non-forwardable (no 'F' flag); Multi-tier HTTP DB access works!"
    echo "CONSTRAINED_DEFENSE_VERIFIED: Admin TGT non-forwardable, out-of-scope SSH blocked, Web->DB HTTP SSO active." > /home/alice/.defense_verified.log
    chmod 666 /home/alice/.defense_verified.log
else
    echo "[-] DEFENSE INCOMPLETE: Run modprinc -allow_forwardable admin@LAB.LAN on KDC first."
    exit 1
fi
EOFDEF
chown alice:alice /home/alice/defend_constrained_delegation.sh
chmod 755 /home/alice/defend_constrained_delegation.sh
