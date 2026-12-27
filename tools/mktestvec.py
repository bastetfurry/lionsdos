#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-only
"""netc/testvec.h: what netc/test.c checks the cryptography against, made
by Python's hashlib and the cryptography package (another implementation,
OpenSSL's). The keys come from a fixed seed, so the file only changes when
this script does.

    python3 tools/mktestvec.py netc/testvec.h
"""
import hashlib, hmac, random, sys
from cryptography.hazmat.primitives import hashes
from cryptography.hazmat.primitives.asymmetric import ec, padding, rsa, x25519
from cryptography.hazmat.primitives.asymmetric.utils import decode_dss_signature
from cryptography.hazmat.primitives.ciphers.aead import ChaCha20Poly1305
from cryptography.hazmat.primitives.kdf.hkdf import HKDF
from cryptography.hazmat.primitives import serialization

rng = random.Random(1979)


def rand(n):
    return bytes(rng.getrandbits(8) for _ in range(n))


out = ["/* SPDX-License-Identifier: GPL-3.0-only */",
       "/* Made by tools/mktestvec.py: do not edit */"]


def arr(name, data):
    rows = [", ".join("0x%02x" % b for b in data[i:i + 16]) for i in range(0, len(data), 16)]
    body = ",\n    ".join(rows) if rows else "0"
    out.append(f"static const uint8_t {name}[] = {{\n    {body}\n}};")
    out.append(f"#define {name}_len {len(data)}u")


# hashes, over the empty text, "abc", two blocks' worth and 1000 bytes
msgs = [b"", b"abc", b"abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq" * 3, rand(1000)]
for i, m in enumerate(msgs):
    arr(f"msg{i}", m)
    for h in ("sha256", "sha384", "sha512"):
        arr(f"{h}_{i}", hashlib.new(h, m).digest())
# HMAC with a short key and one longer than a block; HKDF as TLS uses it
for h in ("sha256", "sha384"):
    arr(f"hmac_{h}_short", hmac.new(b"Jefe", b"what do ya want for nothing?", h).digest())
    key = bytes(range(200))
    arr(f"hmac_{h}_long", hmac.new(key, msgs[3], h).digest())
ikm, salt, info = rand(22), rand(13), rand(10)
arr("hkdf_ikm", ikm)
arr("hkdf_salt", salt)
arr("hkdf_info", info)
prk = hmac.new(salt, ikm, "sha256").digest()
okm = HKDF(hashes.SHA256(), 42, salt, info).derive(ikm)
arr("hkdf_prk", prk)
arr("hkdf_okm", okm)
# the AEAD, 300 bytes with 12 of additional data
key, nonce, aad, pt = rand(32), rand(12), rand(12), rand(300)
arr("aead_key", key)
arr("aead_nonce", nonce)
arr("aead_aad", aad)
arr("aead_pt", pt)
arr("aead_ct", ChaCha20Poly1305(key).encrypt(nonce, pt, aad))
# X25519: both sides
a, b = rand(32), rand(32)
ka = x25519.X25519PrivateKey.from_private_bytes(a)
kb = x25519.X25519PrivateKey.from_private_bytes(b)
raw = serialization.Encoding.Raw, serialization.PublicFormat.Raw
arr("x_a", a)
arr("x_b", b)
arr("x_apub", ka.public_key().public_bytes(*raw))
arr("x_bpub", kb.public_key().public_bytes(*raw))
arr("x_shared", ka.exchange(kb.public_key()))
# ECDSA: P-256 with SHA-256, P-384 with SHA-384 and with SHA-256
pt_ = serialization.Encoding.X962, serialization.PublicFormat.UncompressedPoint
for name, curve, size, h in (("p256", ec.SECP256R1(), 32, hashes.SHA256()),
                             ("p384", ec.SECP384R1(), 48, hashes.SHA384()),
                             ("p384s", ec.SECP384R1(), 48, hashes.SHA256())):
    k = ec.derive_private_key(int.from_bytes(rand(size), "big") % (2 ** (8 * size - 8)), curve)
    m = rand(100)
    sig = k.sign(m, ec.ECDSA(h))
    r, s = decode_dss_signature(sig)
    d = hashlib.new(h.name, m).digest()
    arr(f"ec_{name}_key", k.public_key().public_bytes(*pt_))
    arr(f"ec_{name}_hash", d)
    arr(f"ec_{name}_der", sig)
    arr(f"ec_{name}_r", r.to_bytes(size, "big"))
    arr(f"ec_{name}_s", s.to_bytes(size, "big"))
# RSA 2048 (v1.5 and PSS), 4096 (v1.5, SHA-384); keys made from the seed
# (Fermat's test is enough for test keys)
def prime(bits):
    while True:
        p = rng.getrandbits(bits) | (3 << (bits - 2)) | 1
        if all(pow(a, p - 1, p) == 1 for a in (2, 3, 5, 7, 11, 13, 17, 19, 23, 29, 31, 37)):
            return p


for name, bits, h, pss in (("rsa2048", 2048, hashes.SHA256(), False),
                           ("pss2048", 2048, hashes.SHA256(), True),
                           ("rsa4096", 4096, hashes.SHA384(), False)):
    e = 65537
    while True:
        p, q = prime(bits // 2), prime(bits // 2)
        phi = (p - 1) * (q - 1)
        if p != q and phi % e:
            break
    n = p * q
    d = pow(e, -1, phi)
    priv = rsa.RSAPrivateNumbers(p, q, d, d % (p - 1), d % (q - 1), pow(q, -1, p),
                                 rsa.RSAPublicNumbers(e, n)).private_key()
    m = rand(100)
    pad = padding.PSS(padding.MGF1(h), h.digest_size) if pss else padding.PKCS1v15()
    sig = priv.sign(m, pad, h)
    arr(f"{name}_n", n.to_bytes(bits // 8, "big"))
    arr(f"{name}_e", e.to_bytes(3, "big"))
    arr(f"{name}_hash", hashlib.new(h.name, m).digest())
    arr(f"{name}_sig", sig)

open(sys.argv[1], "w").write("\n".join(out) + "\n")
