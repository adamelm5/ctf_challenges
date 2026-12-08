#!/usr/bin/env python3
"""
Oracle de padding AES-CBC.

"""
import os, base64, jwt
from flask import Flask, request, jsonify
from cryptography.hazmat.primitives.ciphers import Cipher, algorithms, modes

app = Flask(__name__)
SECRET_PATH = "/app/secret/secret.bin"
KEY_STR = os.environ["JWT_HS256_KEY"]
KEY = KEY_STR.encode()[:32].ljust(32, b"\0")
FLAG = os.environ.get("FLAG_EPREUVE3", "ENSEIRB{missing}")

def unpad(data: bytes) -> bytes:
    if not data:
        raise ValueError("empty")
    n = data[-1]
    if n < 1 or n > 16 or data[-n:] != bytes([n]) * n:
        raise ValueError("padding")
    return data[:-n]

@app.route("/")
def index():
    return jsonify(doc="POST /decrypt {'ciphertext': '<b64(IV||CT)>'}")

@app.route("/decrypt", methods=["POST"])
def decrypt():
    try:
        raw = base64.b64decode(request.json["ciphertext"])
    except Exception:
        return jsonify(error="bad request"), 400
    iv, ct = raw[:16], raw[16:]
    try:
        dec = Cipher(algorithms.AES(KEY), modes.CBC(iv)).decryptor()
        pt = unpad(dec.update(ct) + dec.finalize())
    except Exception:
        return jsonify(error="padding"), 400
    resp = {"plaintext": base64.b64encode(pt).decode()}
    try:
        claims = jwt.decode(pt, KEY_STR, algorithms=["HS256"])
        if claims.get("role") == "admin":
            resp["flag"] = FLAG
    except Exception:
        pass
    return jsonify(resp)

if __name__ == "__main__":
    app.run(host="0.0.0.0", port=5000)
