#!/bin/sh
# Démarrage d'un serveur web : page d'accueil, clés SSH, sshd puis nginx.
set -e

: "${SERVER_NAME:=$(hostname)}"
: "${DOWNLOAD_RATE:=512k}"
export SERVER_NAME DOWNLOAD_RATE

# Page d'accueil avec le nom et l'adresse du serveur
IP=$(hostname -i 2>/dev/null | awk '{print $1}')
sed -e "s/__NAME__/${SERVER_NAME}/g" -e "s/__IP__/${IP}/g" \
    /usr/share/nginx/index.html.tpl > /usr/share/nginx/html/index.html

# Clé publique de l'administrateur (montée en lecture seule par Docker).
# On la recopie pour imposer propriétaire et droits (StrictModes de sshd).
if [ -f /run/keys/authorized_keys ]; then
    install -d -m 700 -o admin -g admin /home/admin/.ssh
    install -m 600 -o admin -g admin /run/keys/authorized_keys /home/admin/.ssh/authorized_keys
fi

# Clés d'hôte propres à chaque conteneur, générées au premier démarrage
ssh-keygen -A >/dev/null
/usr/sbin/sshd

# Entrypoint officiel nginx : traite /etc/nginx/templates puis lance nginx
exec /docker-entrypoint.sh nginx -g 'daemon off;'
