#!/bin/bash
# Instala (o actualiza) el puente con Codex. En el servidor, desde la carpeta con ia.py y planaby-ia.service:
#   sudo bash instalar-ia.sh
# Usa una copia del Codex que ya tiene quien lanza sudo y un usuario propio, sin acceso a nada más.
set -euo pipefail
cd "$(dirname "$0")"
[ "$(id -u)" = 0 ] || { echo "Lánzalo con sudo."; exit 1; }

home=$(getent passwd "${SUDO_USER:?Lánzalo con sudo desde tu usuario}" | cut -d: -f6)
codex=$(readlink -e "$home/.local/bin/codex" || true)
# Se copia su carpeta entera y la puede leer cualquiera del servidor: solo si es la de Codex y nada más.
if [ "$(dirname "$(dirname "$(dirname "$codex")")")" != "$(readlink -e "$home/.codex/packages/standalone/releases")" ]; then
    echo "No encuentro el Codex del instalador de OpenAI (es: ${codex:-nada}). Instálalo así y vuelve a lanzarme."; exit 1
fi

id planaby-ia >/dev/null 2>&1 || useradd --system --home-dir /var/lib/planaby-ia --shell /usr/sbin/nologin planaby-ia
install -d -m 755 /opt/planaby-ia
install -d -m 700 -o planaby-ia -g planaby-ia /var/lib/planaby-ia /var/lib/planaby-ia/codex
rm -rf /opt/planaby-ia/codex.nuevo
cp -r "$(dirname "$(dirname "$codex")")" /opt/planaby-ia/codex.nuevo
chown -R root:root /opt/planaby-ia/codex.nuevo
chmod -R go-w,a+rX /opt/planaby-ia/codex.nuevo
rm -rf /opt/planaby-ia/codex
mv /opt/planaby-ia/codex.nuevo /opt/planaby-ia/codex
install -m 644 ia.py /opt/planaby-ia/ia.py
install -m 644 planaby-ia.service /etc/systemd/system/planaby-ia.service

install -d -m 750 -o root -g planaby-ia /etc/planaby-ia
if [ ! -s /etc/planaby-ia/clave ]; then
    (umask 077; python3 -c 'import secrets; print(secrets.token_urlsafe(32))' > /etc/planaby-ia/clave)
    chown root:planaby-ia /etc/planaby-ia/clave
    chmod 640 /etc/planaby-ia/clave
fi

entrar=(runuser -u planaby-ia -- env HOME=/var/lib/planaby-ia CODEX_HOME=/var/lib/planaby-ia/codex /opt/planaby-ia/codex/bin/codex)
cd /
"${entrar[@]}" login status >/dev/null 2>&1 || "${entrar[@]}" login --device-auth

systemctl daemon-reload
systemctl enable planaby-ia.service
systemctl restart planaby-ia.service
sleep 1
systemctl is-active planaby-ia.service
echo
echo "Falta sacarlo a tu Tailscale (nunca a internet):"
echo "  sudo tailscale serve --bg --https=9446 http://127.0.0.1:4517"
echo "La clave para Planaby › Ajustes › Tu asistente › Añadir otro servicio:"
echo "  sudo cat /etc/planaby-ia/clave"
