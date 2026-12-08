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
