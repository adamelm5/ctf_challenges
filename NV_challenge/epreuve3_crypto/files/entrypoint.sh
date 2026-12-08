#!/bin/sh
set -eu
python3 - <<'PY'
import os
import secrets
import jwt
from cryptography.hazmat.primitives import padding
from cryptography.hazmat.primitives.ciphers import Cipher, algorithms, modes

key_str = os.environ["JWT_HS256_KEY"]
key = key_str.encode()[:32].ljust(32, b"\0")
iv = secrets.token_bytes(16)
plaintext = jwt.encode(
    {"role": "admin", "sub": "access-controller-01"},
    key_str,
    algorithm="HS256",
).encode()
padder = padding.PKCS7(128).padder()
padded = padder.update(plaintext) + padder.finalize()
encryptor = Cipher(algorithms.AES(key), modes.CBC(iv)).encryptor()
ciphertext = encryptor.update(padded) + encryptor.finalize()
secret_path = "/app/secret/secret.bin"
os.makedirs(os.path.dirname(secret_path), exist_ok=True)
temporary_path = secret_path + ".tmp"
with open(temporary_path, "wb") as f:
    f.write(iv + ciphertext)
os.chmod(temporary_path, 0o600)
os.replace(temporary_path, secret_path)
PY
exec python3 /app/oracle.py
