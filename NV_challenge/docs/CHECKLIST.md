# Checklist d'implémentation

## Épreuve 1 — pwn
- [x] Refactor `vuln_dns_server.c` : supprimer `get_flag`, garder `system@plt`
- [x] Vérifier les offsets canary / PIE / pop rdi sur le binaire Docker après build
- [x] Obtenir une session reverse shell interactive via `solution/exploit.py`
- [x] Placer `/flag.txt` + `/home/analyste/.mqtt_pass`

## Épreuve 2 — mitm
- [x] Mosquitto avec auth `analyste:<MQTT_PASSWORD>` + `allow_anonymous false`
- [x] Provisioner publie le ciphertext issu de l'oracle + le flag 2, sans clé HS256
- [x] Topic unique : `telecom/provisioning`
- [x] Vérifier sniff depuis `dns-shell` (paho-mqtt ou mosquitto_sub)

## Épreuve 3 — crypto
- [x] Oracle Flask : `/decrypt` (POST b64) → 200 si padding OK, 400 sinon
- [x] `secret.bin` = ciphertext AES-CBC créé une fois par crypto-oracle
- [x] Vérifier `solution/padbuster.py` récupère le JWT complet

## Épreuve 4 — web_rce
- [x] Flask `/login` (vérif JWT HS256 avec clé épreuve 2)
- [x] `/admin/chatbot` (POST message) → log via Java Log4j 2.14.1
- [x] `LogProcessor` utilise Log4j vuln (JNDI lookup activé)
- [x] Callback UDP simulé vers dns-server (label = FLAG_EPREUVE4)
- [x] `solution/log4shell.py` envoie le payload JNDI simulé

## Infra
- [x] `docker compose up -d --build`
- [x] `telecom_net` injoignable depuis `bastion`
- [x] `dns-server` dual-homed OK
- [x] Ports exposés : 18122 (bastion), 18180 (web), 15453 (dns)
