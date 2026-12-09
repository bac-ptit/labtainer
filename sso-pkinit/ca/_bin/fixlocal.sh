#!/bin/bash
PASSWORD=$1
USER=$2

echo $PASSWORD | sudo -S sh -c 'echo "172.25.0.10 ca.lab.lan ca" >> /etc/hosts'
echo $PASSWORD | sudo -S sh -c 'echo "172.25.0.20 kdc.lab.lan kdc" >> /etc/hosts'
echo $PASSWORD | sudo -S sh -c 'echo "172.25.0.30 app.lab.lan app" >> /etc/hosts'
echo $PASSWORD | sudo -S sh -c 'echo "172.25.0.50 client.lab.lan client" >> /etc/hosts'

echo "[CA] OpenSSL Enterprise CA Initialized."
