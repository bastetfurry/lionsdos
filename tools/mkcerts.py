#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-only
"""CERTS.DAT, the roots TLS trusts (netc/x509.c), from utils/roots.txt.

    python3 tools/mkcerts.py utils/roots.txt CERTS.DAT    builds it
    python3 tools/mkcerts.py --update [bundle]            roots.txt anew

--update takes the host's roots (as Mozilla's list, which the distributions
ship: /etc/ssl/certs/ca-certificates.crt) and keeps those with keys we can
check: RSA, P-256, P-384. roots.txt is in the repository, so a build gives
the same CERTS.DAT anywhere; one line per root: the hash of its subject
Name (8 bytes, hex), the key's type, the key (base64), its name.
"""
import base64, datetime, hashlib, struct, sys
from cryptography import x509
from cryptography.hazmat.primitives.asymmetric import ec, rsa
from cryptography.hazmat.primitives import serialization

K_RSA, K_P256, K_P384 = 1, 2, 3
TYPES = {"rsa": K_RSA, "p256": K_P256, "p384": K_P384}


def line(c):
    """A root's line for roots.txt; None if its key is none we check"""
    k = c.public_key()
    if isinstance(k, rsa.RSAPublicKey):
        n = k.public_numbers()
        e = n.e.to_bytes((n.e.bit_length() + 7) // 8, "big")
        data, kind = bytes([len(e)]) + e + n.n.to_bytes((n.n.bit_length() + 7) // 8, "big"), "rsa"
    elif isinstance(k, ec.EllipticCurvePublicKey) and k.curve.name in ("secp256r1", "secp384r1"):
        data = k.public_bytes(serialization.Encoding.X962,
                              serialization.PublicFormat.UncompressedPoint)
        kind = "p256" if k.curve.name == "secp256r1" else "p384"
    else:
        return None
    h = hashlib.sha256(c.subject.public_bytes()).hexdigest()[:16]
    return f"{h} {kind} {base64.b64encode(data).decode()} {c.subject.rfc4514_string()}"


def update(bundle):
    now = datetime.datetime.now(datetime.timezone.utc)
    lines = [l for c in x509.load_pem_x509_certificates(open(bundle, "rb").read())
             if c.not_valid_after_utc >= now and (l := line(c))]
    head = [f"# The roots for TLS: tools/mkcerts.py --update, {now:%Y-%m-%d}, from {bundle}",
            f"# {len(lines)} roots with RSA, P-256 or P-384 keys"]
    open("utils/roots.txt", "w").write("\n".join(head + sorted(lines)) + "\n")
    print(f"utils/roots.txt: {len(lines)} roots")


def build(src, dst):
    roots = [l.split(" ", 3) for l in open(src) if l.strip() and not l.startswith("#")]
    out = bytearray(b"LCA1" + struct.pack("<H", len(roots)))
    for h, kind, key, _ in roots:
        key = base64.b64decode(key)
        out += bytes.fromhex(h) + bytes([TYPES[kind]]) + struct.pack("<H", len(key)) + key
    open(dst, "wb").write(out)


if __name__ == "__main__":
    if sys.argv[1] == "--update":
        update(sys.argv[2] if len(sys.argv) > 2 else "/etc/ssl/certs/ca-certificates.crt")
    else:
        build(sys.argv[1], sys.argv[2])
