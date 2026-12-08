#!/usr/bin/env python3
"""Attaque padding oracle CBC classique, bloc par bloc, octet par octet."""
import base64
import sys

import requests

ORACLE = "http://crypto-oracle:5000/decrypt"
BLOCK = 16


def oracle_ok(iv: bytes, ct_block: bytes) -> bool:
    payload = base64.b64encode(iv + ct_block).decode()
    response = requests.post(ORACLE, json={"ciphertext": payload}, timeout=2)
    return response.status_code == 200


def decrypt_block(prev_block: bytes, target_block: bytes) -> bytes:
    intermediate = bytearray(BLOCK)
    for pad_value in range(1, BLOCK + 1):
        position = BLOCK - pad_value
        found = False
        for guess in range(256):
            crafted = bytearray(BLOCK)
            for i in range(position + 1, BLOCK):
                crafted[i] = intermediate[i] ^ pad_value
            crafted[position] = guess

            if oracle_ok(bytes(crafted), target_block):
                if pad_value == 1:
                    crafted2 = bytearray(crafted)
                    crafted2[position - 1] ^= 1
                    if not oracle_ok(bytes(crafted2), target_block):
                        continue
                intermediate[position] = guess ^ pad_value
                found = True
                break
        if not found:
            raise RuntimeError(f"Echec a la position {position}")
    return bytes(intermediate[i] ^ prev_block[i] for i in range(BLOCK))


def attack(ciphertext_b64: str) -> bytes:
    raw = base64.b64decode(ciphertext_b64)
    iv, ct = raw[:BLOCK], raw[BLOCK:]
    blocks = [ct[i:i + BLOCK] for i in range(0, len(ct), BLOCK)]
    previous = iv
    cleartext = b""
    for block in blocks:
        cleartext += decrypt_block(previous, block)
        previous = block

    padding = cleartext[-1]
    if padding < 1 or padding > BLOCK:
        raise RuntimeError("PKCS#7 invalide")
    if cleartext[-padding:] != bytes([padding]) * padding:
        raise RuntimeError("PKCS#7 invalide")
    return cleartext[:-padding]


if __name__ == "__main__":
    if len(sys.argv) != 2:
        raise SystemExit("Usage: padbuster.py <ciphertext_b64>")
    print(attack(sys.argv[1]).decode(errors="replace"))
