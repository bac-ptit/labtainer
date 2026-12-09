#!/bin/bash
# fixlocal.sh for SSH Server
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

# Ensure privilege separation directory exists for OpenSSH
sudo mkdir -p /run/sshd /var/run/sshd
sudo chmod 0755 /run/sshd /var/run/sshd
sudo sh -c 'echo "d /run/sshd 0755 root root" > /etc/tmpfiles.d/sshd.conf'

# Create host keytab using ktutil
echo $PASSWORD | sudo -S ktutil <<EOF
add_entry -password -p host/ssh.lab.lan@LAB.LAN -k 1 -e aes256-cts-hmac-sha1-96
SshKey2026!
add_entry -password -p host/ssh.lab.lan@LAB.LAN -k 1 -e aes128-cts-hmac-sha1-96
SshKey2026!
add_entry -password -p host/ssh.lab.lan@LAB.LAN -k 1 -e rc4-hmac
SshKey2026!
wkt /etc/krb5.keytab
quit
EOF

echo $PASSWORD | sudo -S chmod 644 /etc/krb5.keytab

# Configure sshd to accept any keytab principal
echo $PASSWORD | sudo -S sed -i 's/GSSAPIStrictAcceptorCheck yes/GSSAPIStrictAcceptorCheck no/' /etc/ssh/sshd_config 2>/dev/null

# Ensure user alice exists with Password123!
id alice >/dev/null 2>&1
if [ $? -ne 0 ]; then
    sudo useradd -ms /bin/bash alice
    echo "alice:Password123!" | sudo chpasswd
fi

# Secret data file for student evaluation
sudo sh -c 'echo "SECRET_SSH_KEY" > /home/alice/confidential_project.txt'
sudo chown alice:alice /home/alice/confidential_project.txt

# Ensure rsyslog and SSH services are running
echo $PASSWORD | sudo -S service rsyslog restart >/dev/null 2>&1 || true
echo $PASSWORD | sudo -S /usr/sbin/sshd -t
echo $PASSWORD | sudo -S service ssh restart 2>/dev/null || echo $PASSWORD | sudo -S service xinetd restart
