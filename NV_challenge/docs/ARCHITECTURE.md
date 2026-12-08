# Architecture détaillée

## Réseaux Docker

| Réseau | Subnet | Rôle |
|---|---|---|
| `dmz_net` | 172.32.0.0/24 | Exposé joueur (bastion, dns, web) |
| `telecom_net` | 172.33.0.0/24 | Interne (dns pivot, mqtt, oracle) |

## Conteneurs

| Conteneur | Réseaux | IP(s) | Rôle |
|---|---|---|---|
| `bastion` | dmz | 172.32.0.10 | Entrée joueur (SSH 18122→22) |
| `dns-server` | dmz + telecom | 172.32.0.20 / 172.33.0.20 | Cible pwn — **pivot** dual-homed |
| `web-admin` | dmz | 172.32.0.30 | Panneau admin Flask + Log4j (18180→80) |
| `mqtt-broker` | telecom | 172.33.0.30 | Mosquitto + provisioner |
| `crypto-oracle` | telecom | 172.33.0.40 | Oracle padding (Flask, port 5000) |

## Flux de progression

1. `joueur → bastion` (SSH) : point d'entrée propre.
2. `bastion → dns-server:53/udp` : exploit fmt string + BoF → reverse shell.
3. `dns-shell → mqtt-broker:1883` : souscription, sniff du topic
   `telecom/provisioning` → flag 2 + ciphertext (pas de clé HS256).
4. `dns-shell → crypto-oracle:5000` : POST `/decrypt` en boucle → padding
   oracle → déchiffrement du JWT `role:admin`.
5. `joueur (bastion) → web-admin:18180` : login JWT, accès `/admin/chatbot`,
   payload JNDI détecté par le service Java → datagramme UDP vers `dns-server`,
   preuve OOB, flag 4.

## Pourquoi le pivot est *réel*

- `telecom_net` n'est **pas** routé depuis `dmz_net` (pas de port publish).
- Seul `dns-server` est dual-homed → seule voie d'accès aux services telecom.
- `crypto-oracle` génère le JWT chiffré une fois ; le provisioner lit ce
  ciphertext dans un volume Docker partagé en lecture seule, non monté dans
  le pivot joueur. La clé HS256 n'est pas exposée sur MQTT et est distincte
  du mot de passe MQTT.
- Une fois le shell DNS obtenu, le joueur peut : `pip install paho-mqtt`,
  `curl http://crypto-oracle:5000/decrypt`, etc.
- Le ret2system (et non ret2win) est nécessaire pour avoir un shell interactif
  capable de faire ce pivot via l’exploit ret2system fourni.

## OOB Log4Shell

- `web-admin` peut joindre `dns-server` (même `dmz_net`).
- Le `LogProcessor` Java détecte un schéma JNDI dans le message, sanitise
  `FLAG_EPREUVE4` en label DNS de 63 caractères maximum, puis envoie un
  datagramme UDP brut contenant `<label>.dns-server` sur le port 53.
- Cette épreuve est une simulation pédagogique OOB : elle ne lance pas de
  serveur LDAP et ne charge pas de classe distante.
- Un joueur peut observer le datagramme avec `tcpdump -ni any udp port 53`
  sur `dns-server` ou capturer les octets avec un listener UDP.
