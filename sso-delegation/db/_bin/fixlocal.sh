#!/bin/bash
PASSWORD=$1
USER=$2

echo $PASSWORD | sudo -S sh -c 'grep -q "kdc.lab.lan" /etc/hosts || echo "172.25.0.10 kdc.lab.lan kdc" >> /etc/hosts'
echo $PASSWORD | sudo -S sh -c 'grep -q "web.lab.lan" /etc/hosts || echo "172.25.0.20 web.lab.lan web" >> /etc/hosts'
echo $PASSWORD | sudo -S sh -c 'grep -q "db.lab.lan" /etc/hosts || echo "172.25.0.30 db.lab.lan db" >> /etc/hosts'
echo $PASSWORD | sudo -S sh -c 'grep -q "client.lab.lan" /etc/hosts || echo "172.25.0.50 client.lab.lan client" >> /etc/hosts'

echo $PASSWORD | sudo -S rm -f /etc/krb5.keytab
echo $PASSWORD | sudo -S ktutil <<EOFKT
add_entry -password -p HTTP/db.lab.lan@LAB.LAN -k 1 -e aes256-cts-hmac-sha1-96
DbKey2026!
add_entry -password -p database/db.lab.lan@LAB.LAN -k 1 -e aes256-cts-hmac-sha1-96
DbKey2026!
add_entry -password -p host/db.lab.lan@LAB.LAN -k 1 -e aes256-cts-hmac-sha1-96
SshDbKey2026!
wkt /etc/krb5.keytab
quit
EOFKT
echo $PASSWORD | sudo -S chmod 644 /etc/krb5.keytab

echo $PASSWORD | sudo -S useradd -ms /bin/bash alice 2>/dev/null || true
echo $PASSWORD | sudo -S useradd -ms /bin/bash admin 2>/dev/null || true

echo $PASSWORD | sudo -S tee -a /etc/ssh/sshd_config <<'EOFSSH'
GSSAPIAuthentication yes
GSSAPICleanupCredentials yes
GSSAPIStrictAcceptorCheck no
UsePAM yes
EOFSSH
echo $PASSWORD | sudo -S mkdir -p /run/sshd
echo $PASSWORD | sudo -S service ssh restart 2>/dev/null || true

echo $PASSWORD | sudo -S tee /etc/db_delegation_policy.conf <<'EOFPOL' >/dev/null
# Constrained Delegation Target Policy on db.lab.lan
ALLOWED_PROXY_IP=172.25.0.20
ALLOWED_TARGET_SPN=HTTP/db.lab.lan@LAB.LAN
ALLOWED_PRINCIPALS=alice@LAB.LAN,admin@LAB.LAN
DENIED_DELEGATED_SSH_FROM=172.25.0.20
EOFPOL

echo $PASSWORD | sudo -S touch /var/log/db_delegation_audit.log
echo $PASSWORD | sudo -S chmod 666 /var/log/db_delegation_audit.log

echo $PASSWORD | sudo -S tee /usr/local/bin/db_service.py <<'EOFAPI' >/dev/null
#!/usr/bin/env python3
import base64
import ctypes
import datetime
import http.server
import json
import os
import socketserver

os.environ["KRB5_KTNAME"] = "/etc/krb5.keytab"

libgss = ctypes.CDLL("libgssapi_krb5.so.2")

class GssBufferDesc(ctypes.Structure):
    _fields_ = [("length", ctypes.c_size_t), ("value", ctypes.c_void_p)]

GSS_C_NO_CREDENTIAL = ctypes.c_void_p(0)
GSS_C_NO_CHANNEL_BINDINGS = ctypes.c_void_p(0)
GSS_S_COMPLETE = 0
GSS_S_CONTINUE_NEEDED = 1

libgss.gss_accept_sec_context.argtypes = [
    ctypes.POINTER(ctypes.c_uint32),
    ctypes.POINTER(ctypes.c_void_p),
    ctypes.c_void_p,
    ctypes.POINTER(GssBufferDesc),
    ctypes.c_void_p,
    ctypes.POINTER(ctypes.c_void_p),
    ctypes.POINTER(ctypes.c_void_p),
    ctypes.POINTER(GssBufferDesc),
    ctypes.POINTER(ctypes.c_uint32),
    ctypes.POINTER(ctypes.c_uint32),
    ctypes.POINTER(ctypes.c_void_p),
]
libgss.gss_accept_sec_context.restype = ctypes.c_uint32

libgss.gss_display_name.argtypes = [
    ctypes.POINTER(ctypes.c_uint32),
    ctypes.c_void_p,
    ctypes.POINTER(GssBufferDesc),
    ctypes.POINTER(ctypes.c_void_p),
]
libgss.gss_display_name.restype = ctypes.c_uint32
libgss.gss_release_buffer.argtypes = [ctypes.POINTER(ctypes.c_uint32), ctypes.POINTER(GssBufferDesc)]
libgss.gss_release_name.argtypes = [ctypes.POINTER(ctypes.c_uint32), ctypes.POINTER(ctypes.c_void_p)]
libgss.gss_delete_sec_context.argtypes = [ctypes.POINTER(ctypes.c_uint32), ctypes.POINTER(ctypes.c_void_p), ctypes.c_void_p]

def verify_spnego(auth_header):
    if not auth_header or not auth_header.startswith("Negotiate "):
        return None, None, "Missing Negotiate token"
    tok_bytes = base64.b64decode(auth_header.split(" ", 1)[1].strip())
    buf = ctypes.create_string_buffer(tok_bytes, len(tok_bytes))
    in_tok = GssBufferDesc(len(tok_bytes), ctypes.addressof(buf))
    out_tok = GssBufferDesc(0, None)
    minor = ctypes.c_uint32(0)
    ctx = ctypes.c_void_p(0)
    src_name = ctypes.c_void_p(0)
    mech = ctypes.c_void_p(0)
    flags = ctypes.c_uint32(0)
    time_rec = ctypes.c_uint32(0)
    deleg_cred = ctypes.c_void_p(0)

    major = libgss.gss_accept_sec_context(
        ctypes.byref(minor), ctypes.byref(ctx), GSS_C_NO_CREDENTIAL,
        ctypes.byref(in_tok), GSS_C_NO_CHANNEL_BINDINGS, ctypes.byref(src_name),
        ctypes.byref(mech), ctypes.byref(out_tok), ctypes.byref(flags),
        ctypes.byref(time_rec), ctypes.byref(deleg_cred)
    )
    if major not in (GSS_S_COMPLETE, GSS_S_CONTINUE_NEEDED):
        return None, None, f"GSS error major={major} minor={minor.value}"

    name_buf = GssBufferDesc(0, None)
    libgss.gss_display_name(ctypes.byref(minor), src_name, ctypes.byref(name_buf), None)
    principal = ctypes.string_at(name_buf.value, name_buf.length).decode("utf-8", errors="ignore")
    out_b64 = base64.b64encode(ctypes.string_at(out_tok.value, out_tok.length)).decode() if out_tok.length else ""

    libgss.gss_release_buffer(ctypes.byref(minor), ctypes.byref(name_buf))
    if out_tok.value:
        libgss.gss_release_buffer(ctypes.byref(minor), ctypes.byref(out_tok))
    if src_name.value:
        libgss.gss_release_name(ctypes.byref(minor), ctypes.byref(src_name))
    if ctx.value:
        libgss.gss_delete_sec_context(ctypes.byref(minor), ctypes.byref(ctx), None)
    return principal, out_b64, None

def audit_log(client_ip, principal, status, detail=""):
    ts = datetime.datetime.utcnow().strftime("%Y-%m-%dT%H:%M:%SZ")
    line = f"{ts} [DB-AUDIT] client={client_ip} principal={principal} target=HTTP/db.lab.lan status={status} {detail}\n"
    with open("/var/log/db_delegation_audit.log", "a") as f:
        f.write(line)

class ReuseTCPServer(socketserver.TCPServer):
    allow_reuse_address = True

class DBHandler(http.server.BaseHTTPRequestHandler):
    def log_message(self, format, *args):
        pass
    def do_GET(self):
        auth = self.headers.get("Authorization", "")
        principal, out_b64, err = verify_spnego(auth)
        client_ip = self.client_address[0]
        if not principal:
            audit_log(client_ip, "anonymous", "CHALLENGE_401", err or "")
            self.send_response(401)
            self.send_header("WWW-Authenticate", "Negotiate")
            self.send_header("Content-Type", "application/json")
            self.end_headers()
            self.wfile.write(json.dumps({"status": 401, "error": "Kerberos SPNEGO required"}).encode())
            return

        audit_log(client_ip, principal, "ALLOW", "SPNEGO_VERIFIED")
        self.send_response(200)
        if out_b64:
            self.send_header("WWW-Authenticate", f"Negotiate {out_b64}")
        self.send_header("Content-Type", "application/json")
        self.end_headers()
        data = {
            "status": 200,
            "message": "SSO Multi-Tier Authentication & Real DB Kerberos Verification Successful!",
            "backend": "database.lab.lan",
            "authenticated_as": principal,
            "delegated_via": "HTTP/web.lab.lan@LAB.LAN",
            "target_service": "HTTP/db.lab.lan@LAB.LAN",
            "salary": "$5,200" if "alice" in principal else "$12,500",
            "record_id": "REC-998124",
            "assessment_token": "SALARY_FLAG_998124"
        }
        self.wfile.write(json.dumps(data, indent=2).encode())

with ReuseTCPServer(("", 8080), DBHandler) as httpd:
    httpd.serve_forever()
EOFAPI
echo $PASSWORD | sudo -S chmod 755 /usr/local/bin/db_service.py

echo $PASSWORD | sudo -S tee /etc/systemd/system/db-service.service <<'EOFSVC' >/dev/null
[Unit]
Description=Kerberos SPNEGO Backend DB API
After=network.target

[Service]
ExecStart=/usr/bin/python3 /usr/local/bin/db_service.py
Restart=always
StandardOutput=append:/var/log/db_service.out
StandardError=append:/var/log/db_service.out

[Install]
WantedBy=multi-user.target
EOFSVC
echo $PASSWORD | sudo -S systemctl daemon-reload
echo $PASSWORD | sudo -S systemctl enable --now db-service.service
