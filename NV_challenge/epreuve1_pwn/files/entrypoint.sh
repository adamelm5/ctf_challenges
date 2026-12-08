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
