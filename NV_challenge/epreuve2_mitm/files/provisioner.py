#!/usr/bin/env python3
"""
Provisioner — publie périodiquement sur telecom/provisioning :
  - le ciphertext AES-CBC produit par crypto-oracle
  - le flag de l'épreuve 2
"""
import os
import time
import json
import base64
import paho.mqtt.client as mqtt

SECRET_PATH = "/oracle-secret/secret.bin"

def get_ciphertext():
    for _ in range(30):
        try:
            with open(SECRET_PATH, "rb") as secret:
                return base64.b64encode(secret.read()).decode()
        except FileNotFoundError:
            time.sleep(1)
    raise RuntimeError("crypto-oracle did not create its provisioning ciphertext")

def main():
    c = mqtt.Client()
    c.username_pw_set("analyste", os.environ["MQTT_PASSWORD"])
    for _ in range(30):
        try:
            c.connect("127.0.0.1", 1883, 60)
            break
        except ConnectionRefusedError:
            time.sleep(1)
    else:
        raise RuntimeError("Mosquitto broker did not become ready")
    c.loop_start()
    while True:
        ciphertext = get_ciphertext()
        payload = {
            "device": "access-controller-01",
            "ciphertext": ciphertext,
            "nonce_hint": "see crypto-oracle",
            "flag": os.environ["FLAG_EPREUVE2"],
        }
        c.publish("telecom/provisioning", json.dumps(payload), retain=True)
        # --- Bruit ---
        c.publish("telecom/keepalive", "ping")
        c.publish("telecom/devices/sensor-%d/status" % (int(time.time()) % 5), "ok")
        time.sleep(20)

if __name__ == "__main__":
    main()
