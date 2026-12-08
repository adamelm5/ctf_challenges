#!/usr/bin/env python3
"""
Solution de référence — Épreuve 2.

Depuis le shell sur dns-server :
    python3 sniff.py
(ou plus simple :)
    mosquitto_sub -h mqtt-broker -u analyste -P "$(cat /home/analyste/.mqtt_pass)" \
                  -t 'telecom/#' -v
"""
import os, json, subprocess

MQTT_PASS = open("/home/analyste/.mqtt_pass").read().strip()

def main():
    proc = subprocess.Popen(
        ["mosquitto_sub", "-h", "mqtt-broker", "-u", "analyste",
         "-P", MQTT_PASS, "-t", "telecom/provisioning", "-v"],
        stdout=subprocess.PIPE, text=True,
    )
    for line in proc.stdout:
        # format: "telecom/provisioning {json}"
        try:
            _, payload = line.strip().split(" ", 1)
            data = json.loads(payload)
        except Exception:
            continue
        print("[+] ciphertext =", data["ciphertext"])
        print("[+] flag =", data["flag"])
        break

if __name__ == "__main__":
    main()
