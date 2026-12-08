# Épreuve 3 — Padding oracle AES-CBC

## Contexte

Le service `crypto-oracle:5000` (réseau `telecom_net`) expose :

- `GET /` → doc
- `POST /decrypt` body `{"ciphertext": "<b64>"}` →
  - `200 {"plaintext": "<b64>"}` si padding valide
  - `400 {"error": "padding"}` sinon

Le ciphertext publié à l'épreuve 2 est un **JWT admin** chiffré en AES-CBC.
Le service crypto-oracle le génère une seule fois au démarrage et le place
dans un volume Docker partagé en lecture seule avec le provisioner. Ce volume
n'est pas monté dans le pivot joueur. La clé HS256 est distincte du mot de
passe MQTT et n'est jamais publiée ; le JWT déchiffré peut être vérifié par
le web sans connaître cette clé.

## Objectif

Depuis le shell `dns-server` (réseau `telecom_net`) :

1. Récupérer le ciphertext (épreuve 2).
2. Lancer l'attaque **padding oracle** (cf. `solution/padbuster.py`).
3. Reconstruire le JWT admin en clair.
4. Ce JWT est l'entrée de l'épreuve 4 (login sur `web-admin`).

## Aide

- 16 octets par bloc, PKCS#7, IV connu ? (à vérifier via `/` ou le provisioning).
- Le flag de l'épreuve est renvoyé par `/decrypt` quand vous déchiffrez le
  **bon** ciphertext (celui du provisioning).
- `python3 solution/padbuster.py <ciphertext_b64>` depuis le shell DNS.

## Compétences

- Compréhension AES-CBC + PKCS#7
- Oracle de padding (Bleichenbacher-like)
- Scripting réseau depuis un pivot
