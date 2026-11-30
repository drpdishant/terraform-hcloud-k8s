#!/usr/bin/env bash
# ==============================================================================
# fetch-init-token.sh - Authenticate omnictl via Dex OIDC & extract join config
# ==============================================================================
set -euo pipefail

: "${OMNI_IP:?OMNI_IP is required}"
: "${OMNI_ADMIN_EMAIL:?OMNI_ADMIN_EMAIL is required}"
: "${OMNI_ADMIN_PASSWORD:?OMNI_ADMIN_PASSWORD is required}"
: "${OUT_DIR:?OUT_DIR is required}"

OMNI_CONNECT_IP="${OMNI_LB_IP:-$OMNI_IP}"
export OMNI_CONNECT_IP
OMNI_VERSION="${OMNI_VERSION:-v1.13.3}"
mkdir -p "${OUT_DIR}"

# Locate or cache omnictl binary
OMNICTL_BIN=$(command -v omnictl || true)
if [ -z "$OMNICTL_BIN" ]; then
  CACHE_BIN="${OUT_DIR}/../omnictl"
  if [ ! -x "$CACHE_BIN" ]; then
    echo "Downloading omnictl ${OMNI_VERSION}..."
    curl -sfL "https://github.com/siderolabs/omni/releases/download/${OMNI_VERSION}/omnictl-linux-amd64" -o "$CACHE_BIN"
    chmod +x "$CACHE_BIN"
  fi
  OMNICTL_BIN="$CACHE_BIN"
fi
export OMNICTL_BIN

CURL_RESOLVE=()
if [ "$OMNI_IP" != "$OMNI_CONNECT_IP" ]; then
  CURL_RESOLVE=(--resolve "${OMNI_IP}:443:${OMNI_CONNECT_IP}" --resolve "${OMNI_IP}:8443:${OMNI_CONNECT_IP}")
fi

echo "Waiting for Sidero Omni (${OMNI_IP}:443 via ${OMNI_CONNECT_IP}) and Dex (${OMNI_IP}:8443) to be ready..."
for i in $(seq 1 72); do
  if curl -sk "${CURL_RESOLVE[@]}" -o /dev/null --max-time 3 "https://${OMNI_IP}:443" && \
     curl -sk "${CURL_RESOLVE[@]}" -o /dev/null --max-time 3 "https://${OMNI_IP}:8443/.well-known/openid-configuration"; then
    break
  fi
  if [ "$i" -eq 72 ]; then
    echo "ERROR: Timed out waiting for Omni/Dex endpoints on ${OMNI_IP}" >&2
    exit 1
  fi
  sleep 5
done

python3 - <<'PYEOF'
import base64
import hashlib
import http.cookiejar
import json
import os
import re
import secrets
import socket
import ssl
import subprocess
import sys
import time
import urllib.parse
import urllib.request

omni_ip = os.environ["OMNI_IP"]
omni_connect_ip = os.environ.get("OMNI_CONNECT_IP", omni_ip)
email = os.environ["OMNI_ADMIN_EMAIL"]
password = os.environ["OMNI_ADMIN_PASSWORD"]
out_dir = os.environ["OUT_DIR"]
omnictl = os.environ["OMNICTL_BIN"]

if omni_ip != omni_connect_ip:
    _orig_getaddrinfo = socket.getaddrinfo
    def _custom_getaddrinfo(host, port, family=0, type=0, proto=0, flags=0):
        if host == omni_ip:
            host = omni_connect_ip
        return _orig_getaddrinfo(host, port, family, type, proto, flags)
    socket.getaddrinfo = _custom_getaddrinfo

ctx = ssl.create_default_context()
ctx.check_hostname = False
ctx.verify_mode = ssl.CERT_NONE

class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        return None

cj = http.cookiejar.CookieJar()
opener = urllib.request.build_opener(
    urllib.request.HTTPCookieProcessor(cj),
    urllib.request.HTTPSHandler(context=ctx),
)
no_redir_opener = urllib.request.build_opener(
    urllib.request.HTTPCookieProcessor(cj),
    urllib.request.HTTPSHandler(context=ctx),
    NoRedirect(),
)

# 1. Fetch Omni server TLS certificate
pem_cert = ssl.get_server_certificate((omni_connect_ip, 443))
ca_path = os.path.join(out_dir, "omni-ca.crt")
with open(ca_path, "w") as f:
    f.write(pem_cert)

# 2. Discover Dex OIDC endpoints and get id_token via Authorization Code + PKCE
oidc_cfg = json.loads(
    opener.open(f"https://{omni_ip}:8443/.well-known/openid-configuration", timeout=15)
    .read()
    .decode("utf-8")
)
auth_endpoint = oidc_cfg["authorization_endpoint"]
token_endpoint = oidc_cfg["token_endpoint"]

state = secrets.token_urlsafe(16)
code_verifier = secrets.token_urlsafe(32)
code_challenge = base64.urlsafe_b64encode(
    hashlib.sha256(code_verifier.encode("ascii")).digest()
).rstrip(b"=").decode("ascii")
redirect_uri = f"https://{omni_ip}/oidc/consume"

auth_params = urllib.parse.urlencode({
    "client_id": "omni",
    "redirect_uri": redirect_uri,
    "response_type": "code",
    "scope": "openid profile email",
    "state": state,
    "code_challenge": code_challenge,
    "code_challenge_method": "S256",
})
resp = opener.open(f"{auth_endpoint}?{auth_params}", timeout=15)
current_url = resp.geturl()
html = resp.read().decode("utf-8", errors="replace")

if "action=" not in html and "/auth/local" in html:
    m = re.search(r'href="([^"]*?/auth/local[^"]*)"', html)
    if m:
        local_url = urllib.parse.urljoin(current_url, m.group(1).replace("&amp;", "&"))
        r = opener.open(local_url, timeout=15)
        current_url = r.geturl()
        html = r.read().decode("utf-8", errors="replace")

m_action = re.search(r'<form[^>]+action="([^"]+)"', html)
if not m_action:
    print(f"ERROR: Could not find Dex login form at {current_url}", file=sys.stderr)
    sys.exit(1)

action_url = urllib.parse.urljoin(current_url, m_action.group(1).replace("&amp;", "&"))
form_data = urllib.parse.urlencode({"login": email, "password": password}).encode("utf-8")

code = ""
next_url = action_url
next_data = form_data
for _ in range(5):
    req = urllib.request.Request(
        next_url,
        data=next_data,
        method="POST" if next_data is not None else "GET",
    )
    if next_data is not None:
        req.add_header("Content-Type", "application/x-www-form-urlencoded")
    try:
        r = no_redir_opener.open(req, timeout=15)
        body = r.read().decode("utf-8", errors="replace")
        if "Invalid Email Address and password" in body or "login error" in body.lower():
            print("ERROR: Dex rejected admin credentials", file=sys.stderr)
            sys.exit(1)
        break
    except urllib.error.HTTPError as e:
        if e.code in (301, 302, 303, 307, 308):
            loc = e.headers.get("Location", "")
            loc_abs = urllib.parse.urljoin(next_url, loc)
            qs = urllib.parse.parse_qs(urllib.parse.urlparse(loc_abs).query)
            if "code" in qs:
                code = qs["code"][0]
                break
            next_url = loc_abs
            next_data = None
        else:
            raise

if not code:
    print("ERROR: Failed to obtain OIDC authorization code from Dex", file=sys.stderr)
    sys.exit(1)

tok_data = urllib.parse.urlencode({
    "grant_type": "authorization_code",
    "code": code,
    "redirect_uri": redirect_uri,
    "client_id": "omni",
    "client_secret": "omni-dex-secret",
    "code_verifier": code_verifier,
}).encode("utf-8")
tok_req = urllib.request.Request(token_endpoint, data=tok_data, method="POST")
tok_req.add_header("Content-Type", "application/x-www-form-urlencoded")
tok_resp = json.loads(opener.open(tok_req, timeout=15).read().decode("utf-8"))
id_token = tok_resp.get("id_token", "")
if not id_token:
    print(f"ERROR: Dex token response missing id_token: {tok_resp}", file=sys.stderr)
    sys.exit(1)

# 3. Create isolated omniconfig and trigger CLI login flow
omniconfig_path = os.path.join(out_dir, "omniconfig.yaml")
keys_dir = os.path.join(out_dir, "keys")
os.makedirs(keys_dir, exist_ok=True)
if os.path.exists(omniconfig_path):
    os.remove(omniconfig_path)

omniconfig_yaml = (
    f"context: default\n"
    f"contexts:\n"
    f"  default:\n"
    f"    url: https://{omni_connect_ip}:443\n"
    f"    auth:\n"
    f"      siderov1:\n"
    f"        identity: {email}\n"
)
with open(omniconfig_path, "w") as f:
    f.write(omniconfig_yaml)

proc = subprocess.Popen(
    [
        omnictl,
        "--omniconfig", omniconfig_path,
        "--siderov1-keys-dir", keys_dir,
        "--insecure-skip-tls-verify",
        "get", "jointokens", "-o", "json",
    ],
    stdout=subprocess.PIPE,
    stderr=subprocess.STDOUT,
    text=True,
)

# Read combined output until omnictl prints the login URL with public-key-id
pub_key_id = ""
collected_lines = []
deadline = time.time() + 30
while time.time() < deadline:
    line = proc.stdout.readline()
    if not line:
        if proc.poll() is not None:
            break
        time.sleep(0.1)
        continue
    collected_lines.append(line)
    m_pk = re.search(r"public-key-id=([^\s&]+)", line)
    if m_pk:
        pub_key_id = urllib.parse.unquote(m_pk.group(1))
        break

if not pub_key_id:
    rest, _ = proc.communicate(timeout=5)
    print(f"ERROR: omnictl did not emit public-key-id. output={''.join(collected_lines)}{rest}", file=sys.stderr)
    sys.exit(1)

# 4. Confirm the omnictl public key in Omni using the OIDC id_token
confirm_req = urllib.request.Request(
    f"https://{omni_ip}/api/auth.AuthService/ConfirmPublicKey",
    data=json.dumps({"public_key_id": pub_key_id}).encode("utf-8"),
    method="POST",
)
confirm_req.add_header("Content-Type", "application/json")
confirm_req.add_header("Authorization", f"Bearer {id_token}")
opener.open(confirm_req, timeout=15).read()

# 5. Wait for omnictl get jointokens to return the default join token
stdout, _ = proc.communicate(timeout=30)
if proc.returncode != 0:
    print(f"ERROR: omnictl failed ({proc.returncode}): {stdout}", file=sys.stderr)
    sys.exit(1)

# Extract join token from omnictl JSON output (skip non-JSON prompt lines)
token = ""
for raw_line in stdout.splitlines():
    raw_line = raw_line.strip()
    if not raw_line.startswith("{"):
        continue
    obj = json.loads(raw_line)
    meta = obj.get("metadata", {})
    tok_id = meta.get("id", "")
    if tok_id:
        token = tok_id
        break

if not token:
    print(f"ERROR: No join token found in omnictl output: {stdout}", file=sys.stderr)
    sys.exit(1)

with open(os.path.join(out_dir, "omni-init-token.txt"), "w") as f:
    f.write(token)

full_yaml = (
    f"apiVersion: v1alpha1\n"
    f"kind: SideroLinkConfig\n"
    f"apiUrl: https://{omni_ip}:8090/?jointoken={token}\n"
    f"---\n"
    f"apiVersion: v1alpha1\n"
    f"kind: EventSinkConfig\n"
    f"endpoint: '[fdae:41e4:649b:9303::1]:8091'\n"
    f"---\n"
    f"apiVersion: v1alpha1\n"
    f"kind: KmsgLogConfig\n"
    f"name: omni-kmsg\n"
    f"url: tcp://[fdae:41e4:649b:9303::1]:8092\n"
    f"---\n"
    f"apiVersion: v1alpha1\n"
    f"kind: TrustedRootsConfig\n"
    f"name: omni-ca\n"
    f"certificates: |\n"
    + "\n".join("  " + line for line in pem_cert.strip().splitlines())
    + "\n"
)
with open(os.path.join(out_dir, "omni-join-config.yaml"), "w") as f:
    f.write(full_yaml)

print(f"Extracted Omni init-token ({len(token)} chars) and wrote {out_dir}/omni-join-config.yaml")
PYEOF
