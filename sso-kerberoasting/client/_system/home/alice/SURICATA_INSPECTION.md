# Suricata inspection of Kerberoasting

This lab runs Suricata 8 inside the client container. Kerberos is plaintext
ASN.1 on TCP/88, so the `krb5` parser can read the message type and the ticket
encryption type without any TLS interception.

## Run the demo

```bash
cd ~
./suricata_kerberoast.sh
```

The script has two phases:

1. **IDS (passive).** Suricata captures on `eth0` and alerts on the RC4-HMAC
   TGS-REP (`ticket_encryption: 23`) that Kerberoasting needs.
2. **IPS (inline).** The same ruleset runs through `iptables` NFQUEUE, and the
   `drop` rule removes the TGS-REP before it reaches the client.

Evidence is written to `~/.suricata_kerberoast.log`.

## Manual control

```bash
sudo suricata-ctl ids       # alert only
sudo suricata-ctl ips       # inline drop on port 88
sudo suricata-ctl status    # process, NFQUEUE rules, alerts
sudo suricata-ctl clear     # clear fast.log / eve.json
sudo suricata-ctl stop      # restore normal Kerberos
```

## Files

- `/etc/suricata/suricata.yaml` - minimal config, krb5 parser enabled
- `/etc/suricata/rules/kerberos.rules` - the three Kerberos rules
- `/var/log/suricata/fast.log` - one-line alerts
- `/var/log/suricata/eve.json` - structured events (`event_type: krb5`)

## How to read the result

- `[wDrop]` in `fast.log` means the rule matched while Suricata was in IDS
  mode. It is only a warning: nothing was dropped.
- `[Drop]` means the rule matched in IPS mode and the packet was discarded.
- The kernel still returns a valid TGT; only the RC4 service ticket is
  dropped, so the user can log in but cannot obtain a crackable service hash.

## Why the HTTP principal is RC4-only

Kerberoasting extracts the service ticket, which is encrypted with the service
account key. If the account also has AES keys, the KDC prefers AES and the
ticket is not crackable with RC4 tooling. The lab therefore creates
`HTTP/web.lab.lan` with a single `rc4-hmac` key and a matching RC4-only keytab.
Ubuntu's krb5 security update disables RC4 by default, so `allow_rc4 = true`
is set in the KDC and client configuration.
