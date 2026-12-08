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
