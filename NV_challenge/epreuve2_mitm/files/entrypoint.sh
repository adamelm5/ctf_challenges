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
