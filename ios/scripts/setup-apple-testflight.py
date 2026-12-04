#!/usr/bin/env python3
"""
Zero-Xcode Apple Developer & Private TestFlight Provisioning Script for Thingsbook iOS.
Uses only built-in macOS `/usr/bin/openssl`, Python 3 stdlib, and `gh` CLI.

Once Apple activates your Developer Program membership (petvas@mac.com):
1. Create an App Store Connect API Key (Admin / App Manager) at:
   https://appstoreconnect.apple.com/access/integrations/api
2. Create a private App entry in App Store Connect (Apps -> + -> New App, Bundle ID: com.thingsbook.ios)
3. Run:
   python3 ios/scripts/setup-apple-testflight.py \
     --team-id YOUR_TEAM_ID \
     --issuer-id YOUR_ISSUER_ID \
     --key-id YOUR_KEY_ID \
     --p8-file ~/Downloads/AuthKey_XXXXXX.p8
"""

import argparse
import base64
import json
import os
import secrets
import subprocess
import sys
import tempfile
import time
import urllib.error
import urllib.request
from pathlib import Path

BUNDLE_ID = "com.thingsbook.ios"
BUNDLE_NAME = "Thingsbook iOS"
PROFILE_NAME = "Thingsbook iOS AppStore"
OPENSSL_BIN = "/usr/bin/openssl"


def b64url(data: bytes) -> str:
    return base64.urlsafe_b64encode(data).rstrip(b"=").decode("ascii")


def der_ecdsa_to_raw_rs(der: bytes, coord_len: int = 32) -> bytes:
    """Converts ASN.1 DER ECDSA signature into raw 64-byte (R || S) for JWT ES256."""
    idx = 0
    if der[idx] != 0x30:
        raise ValueError("Invalid ASN.1 SEQUENCE in ECDSA signature")
    idx += 1
    if der[idx] & 0x80:
        len_bytes = der[idx] & 0x7F
        idx += 1 + len_bytes
    else:
        idx += 1

    def read_int() -> bytes:
        nonlocal idx
        if der[idx] != 0x02:
            raise ValueError("Expected ASN.1 INTEGER in ECDSA signature")
        idx += 1
        length = der[idx]
        idx += 1
        raw = der[idx : idx + length]
        idx += length
        raw = raw.lstrip(b"\x00")
        if len(raw) > coord_len:
            raise ValueError("ECDSA coordinate exceeds P-256 size")
        return raw.rjust(coord_len, b"\x00")

    r = read_int()
    s = read_int()
    return r + s


def make_asc_jwt(key_id: str, issuer_id: str, p8_path: Path) -> str:
    now = int(time.time())
    header = {"alg": "ES256", "kid": key_id, "typ": "JWT"}
    payload = {
        "iss": issuer_id,
        "iat": now - 30,
        "exp": now + 900,
        "aud": "appstoreconnect-v1",
    }
    signing_input = f"{b64url(json.dumps(header, separators=(',', ':')).encode())}.{b64url(json.dumps(payload, separators=(',', ':')).encode())}"
    proc = subprocess.run(
        [OPENSSL_BIN, "dgst", "-sha256", "-sign", str(p8_path)],
        input=signing_input.encode("ascii"),
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        check=True,
    )
    raw_sig = der_ecdsa_to_raw_rs(proc.stdout)
    return f"{signing_input}.{b64url(raw_sig)}"


def asc_request(method: str, path: str, token: str, body: dict = None) -> dict:
    url = f"https://api.appstoreconnect.apple.com{path}"
    data = json.dumps(body).encode("utf-8") if body is not None else None
    req = urllib.request.Request(
        url,
        data=data,
        method=method,
        headers={
            "Authorization": f"Bearer {token}",
            "Content-Type": "application/json",
            "Accept": "application/json",
        },
    )
    try:
        with urllib.request.urlopen(req, timeout=30) as resp:
            raw = resp.read()
            return json.loads(raw.decode("utf-8")) if raw else {}
    except urllib.error.HTTPError as e:
        err_body = e.read().decode("utf-8", errors="replace")
        raise RuntimeError(f"App Store Connect API {method} {path} failed ({e.code}): {err_body}") from e


def ensure_bundle_id(token: str) -> str:
    res = asc_request("GET", f"/v1/bundleIds?filter[identifier]={BUNDLE_ID}", token)
    for item in res.get("data", []):
        if item.get("attributes", {}).get("identifier") == BUNDLE_ID:
            print(f"✅ Found existing Bundle ID '{BUNDLE_ID}' (id={item['id']})")
            return item["id"]

    print(f"➕ Registering Bundle ID '{BUNDLE_ID}' on Apple Developer portal...")
    created = asc_request(
        "POST",
        "/v1/bundleIds",
        token,
        {
            "data": {
                "type": "bundleIds",
                "attributes": {
                    "identifier": BUNDLE_ID,
                    "name": BUNDLE_NAME,
                    "platform": "IOS",
                },
            }
        },
    )
    bid = created["data"]["id"]
    print(f"✅ Registered Bundle ID '{BUNDLE_ID}' (id={bid})")
    return bid


def create_distribution_cert_and_p12(token: str, tmp: Path) -> tuple[str, bytes, str]:
    key_path = tmp / "dist.key"
    csr_path = tmp / "dist.csr"
    cer_der_path = tmp / "dist.cer"
    cer_pem_path = tmp / "dist.pem"
    p12_path = tmp / "dist.p12"
    p12_password = secrets.token_urlsafe(18)

    subprocess.run(
        [
            OPENSSL_BIN,
            "req",
            "-new",
            "-newkey",
            "rsa:2048",
            "-nodes",
            "-keyout",
            str(key_path),
            "-out",
            str(csr_path),
            "-subj",
            "/CN=Thingsbook iOS Distribution/O=Thingsbook/C=DE",
        ],
        check=True,
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
    )
    csr_pem = csr_path.read_text(encoding="utf-8")
    csr_b64 = "".join(
        line.strip() for line in csr_pem.splitlines() if not line.startswith("-----")
    )

    print("🔐 Requesting Apple Distribution certificate via App Store Connect API...")
    cert_res = asc_request(
        "POST",
        "/v1/certificates",
        token,
        {
            "data": {
                "type": "certificates",
                "attributes": {
                    "certificateType": "DISTRIBUTION",
                    "csrContent": csr_b64,
                },
            }
        },
    )
    cert_id = cert_res["data"]["id"]
    cert_der = base64.b64decode(cert_res["data"]["attributes"]["certificateContent"])
    cer_der_path.write_bytes(cert_der)

    subprocess.run(
        [OPENSSL_BIN, "x509", "-inform", "DER", "-in", str(cer_der_path), "-out", str(cer_pem_path)],
        check=True,
    )
    subprocess.run(
        [
            OPENSSL_BIN,
            "pkcs12",
            "-export",
            "-inkey",
            str(key_path),
            "-in",
            str(cer_pem_path),
            "-out",
            str(p12_path),
            "-passout",
            f"pass:{p12_password}",
        ],
        check=True,
    )
    print(f"✅ Created Apple Distribution certificate (id={cert_id}) and PKCS#12 bundle")
    return cert_id, p12_path.read_bytes(), p12_password


def create_appstore_profile(token: str, bundle_resource_id: str, cert_id: str) -> tuple[bytes, str]:
    existing = asc_request(f"GET", f"/v1/profiles?filter[name]={PROFILE_NAME.replace(' ', '%20')}", token)
    for prof in existing.get("data", []):
        if prof.get("attributes", {}).get("name") == PROFILE_NAME:
            asc_request("DELETE", f"/v1/profiles/{prof['id']}", token)

    print(f"📄 Creating App Store Provisioning Profile '{PROFILE_NAME}'...")
    prof_res = asc_request(
        "POST",
        "/v1/profiles",
        token,
        {
            "data": {
                "type": "profiles",
                "attributes": {
                    "name": PROFILE_NAME,
                    "profileType": "IOS_APP_STORE",
                },
                "relationships": {
                    "bundleId": {"data": {"type": "bundleIds", "id": bundle_resource_id}},
                    "certificates": {"data": [{"type": "certificates", "id": cert_id}]},
                },
            }
        },
    )
    attrs = prof_res["data"]["attributes"]
    profile_bytes = base64.b64decode(attrs["profileContent"])
    uuid = attrs["uuid"]
    print(f"✅ Created Provisioning Profile (UUID={uuid})")
    return profile_bytes, uuid


def set_gh_secret(name: str, value: str) -> None:
    subprocess.run(
        ["gh", "secret", "set", name],
        input=value.encode("utf-8"),
        check=True,
    )


def main() -> int:
    parser = argparse.ArgumentParser(description="Configure GitHub Actions Private TestFlight signing for Thingsbook iOS")
    parser.add_argument("--team-id", help="10-character Apple Developer Team ID")
    parser.add_argument("--issuer-id", help="App Store Connect API Issuer ID (UUID)")
    parser.add_argument("--key-id", help="App Store Connect API Key ID (e.g. 2X9R4HXF34)")
    parser.add_argument("--p8-file", help="Path to downloaded AuthKey_XXXXXX.p8 file")
    parser.add_argument("--register-only", action="store_true", help="Only register Bundle ID com.thingsbook.ios and exit")
    args = parser.parse_args()

    team_id = (args.team_id or input("Apple Team ID (10 chars, from developer.apple.com/account): ")).strip()
    issuer_id = (args.issuer_id or input("App Store Connect Issuer ID (UUID): ")).strip()
    key_id = (args.key_id or input("App Store Connect Key ID: ")).strip()
    p8_raw = (args.p8_file or input("Path to AuthKey_XXXXXX.p8 file: ")).strip()
    p8_path = Path(os.path.expanduser(p8_raw)).resolve()

    if not p8_path.is_file():
        print(f"❌ .p8 file not found at {p8_path}", file=sys.stderr)
        return 1

    token = make_asc_jwt(key_id=key_id, issuer_id=issuer_id, p8_path=p8_path)
    bundle_res_id = ensure_bundle_id(token)

    if args.register_only:
        print("\n👉 Now create the private App record in https://appstoreconnect.apple.com/apps")
        print(f"   (Platform: iOS, Bundle ID: {BUNDLE_ID}, Name: Thingsbook Private, SKU: thingsbook-ios)")
        return 0

    with tempfile.TemporaryDirectory() as tmpdir:
        cert_id, p12_bytes, p12_pwd = create_distribution_cert_and_p12(token, Path(tmpdir))
        profile_bytes, profile_uuid = create_appstore_profile(token, bundle_res_id, cert_id)

    print("☁️ Uploading encrypted signing secrets to GitHub Actions...")
    set_gh_secret("APPLE_TEAM_ID", team_id)
    set_gh_secret("ASC_ISSUER_ID", issuer_id)
    set_gh_secret("ASC_KEY_ID", key_id)
    set_gh_secret("ASC_API_KEY_P8", p8_path.read_text(encoding="utf-8"))
    set_gh_secret("IOS_DIST_CERT_P12_B64", base64.b64encode(p12_bytes).decode("ascii"))
    set_gh_secret("IOS_DIST_CERT_PASSWORD", p12_pwd)
    set_gh_secret("IOS_PROVISIONING_PROFILE_B64", base64.b64encode(profile_bytes).decode("ascii"))
    set_gh_secret("IOS_PROVISIONING_PROFILE_UUID", profile_uuid)

    print("\n🎉 All GitHub Actions TestFlight secrets are configured!")
    print("Trigger your first TestFlight upload anytime with:")
    print("  gh workflow run publish-testflight.yml")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
