# BatiRenov CTF — "ret2win-avance"

Chaîne de 4 épreuves progressives autour d'une infrastructure de bâtiment
connecté : **pwn → MitM/crypto → web/Log4Shell**.

## Architecture (résumé)

```
[Joueur] --SSH--> [bastion:172.32.0.10]  (dmz_net)
                     |
                     v
        (dmz_net) [dns-server:172.32.0.20]  <-- dual-homed (pivot)
                     |
                     v
        (telecom_net) [mqtt-broker:172.33.0.30] [crypto-oracle:172.33.0.40]
                     ^
                     |  (le JWT admin obtenu sert sur la web)
        (dmz_net) [web-admin:172.32.0.30] --Log4Shell OOB--> [dns-server]
```

Voir `docs/ARCHITECTURE.md` pour le détail.

## Chaîne des flags

| # | Flag | Où | Débloque |
|---|------|-----|----------|
| 1 | `FLAG_EPREUVE1` | `/flag.txt` sur `dns-server` | Accès shell → pivot vers `telecom_net` |
| 2 | `FLAG_EPREUVE2` | Champ `flag` du topic MQTT `telecom/provisioning` | Ciphertext pour l'épreuve 3 |
| 3 | `FLAG_EPREUVE3` | Réponse oracle après déchiffrement | JWT `role:admin` |
| 4 | `FLAG_EPREUVE4` | Callback DNS OOB | Fin de chaîne |

Voir `docs/FLAGS.md`.

## Démarrage rapide

```bash
cp .env.example .env
# Set JWT_HS256_KEY to a random secret distinct from MQTT_PASSWORD.
docker compose up -d --build
```

Accès joueur :
- **SSH bastion** : `ssh -p 18122 analyste@localhost` (mot de passe : voir `.env`)
- **Web admin** : http://localhost:18180
- **DNS direct** (optionnel) : UDP 15453 → `dns-server:53`

## Structure

- `epreuve1_pwn/`     — DNS server vulnérable (format string + BoF → ret2system)
- `epreuve2_mitm/`    — Broker Mosquitto + provisioner du ciphertext
- `epreuve3_crypto/`  — Oracle de padding AES-CBC (Flask)
- `epreuve4_web_rce/` — Panneau admin Flask + chat façade + Log4j 2.14.1 vulnérable
- `bastion/`          — Machine d'entrée joueur (SSH, propre, sans flags)

## Déploiement plateforme

Le joueur reçoit **soit** un compte SSH sur le bastion **soit** l'IP:port du
web admin **soit les deux**. Le pivot vers `telecom_net` se fait exclusivement
via le shell obtenu sur `dns-server` (épreuve 1).
