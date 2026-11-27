# Image des serveurs web du projet 9 (bloc A)
#  - page affichant le nom du serveur, /health, /whoami
#  - /nginx_status (stub_status) sur 127.0.0.1:8080 pour l'exporter
#  - /download/big.bin (20 Mo, débit limité) pour le scénario C5
#  - sshd : authentification par clé uniquement (BNF5)
FROM nginx:1.27-alpine

RUN apk add --no-cache openssh-server \
 && adduser -D -s /bin/sh admin \
 && echo "admin:*" | chpasswd -e \
 && mkdir -p /usr/share/nginx/html/download \
 && dd if=/dev/urandom of=/usr/share/nginx/html/download/big.bin bs=1M count=20 2>/dev/null \
 && rm -f /etc/nginx/conf.d/default.conf

COPY sshd_config /etc/ssh/sshd_config
COPY default.conf.template /etc/nginx/templates/default.conf.template
COPY index.html.tpl /usr/share/nginx/index.html.tpl
COPY entrypoint.sh /usr/local/bin/p9-entrypoint.sh
RUN chmod +x /usr/local/bin/p9-entrypoint.sh

ENV SERVER_NAME="" DOWNLOAD_RATE=512k
EXPOSE 80 22
ENTRYPOINT ["/usr/local/bin/p9-entrypoint.sh"]
