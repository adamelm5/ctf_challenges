# Chaîne des flags

| # | Épreuve | Emplacement | Ce qu'il débloque |
|---|---------|-------------|-------------------|
| 1 | pwn | `/flag.txt` (dns-server) | Shell + pivot telecom |
| 2 | mitm | champ `flag` du topic `telecom/provisioning` | Ciphertext pour l'épreuve 3 |
| 3 | crypto | réponse `{"plaintext": "<FLAG>"}` de `/decrypt` après attaque | JWT `role:admin` sur web |
| 4 | web_rce | requête DNS OOB vers listener joueur (hostname = flag) | Fin |

## Artefact inter-épreuves (pas un flag)

- `/home/analyste/.mqtt_pass` (dns-server) : mot de passe du compte MQTT
  `analyste` — nécessaire pour souscrire à `telecom/provisioning` (épreuve 2).

## Format

`ENSEIRB{...}` pour les 4 flags. `MQTT_PASSWORD` peut être un flag-like mais
n'est pas scoré (c'est un credential, pas une preuve).
