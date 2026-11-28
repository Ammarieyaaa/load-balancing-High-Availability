#!/bin/sh
set -e
# Interface réseau qui porte l'IP de ce conteneur dans net_lb (eth0, eth1...)
IFACE=$(ip -o -4 addr show | awk -v ip="$MY_IP" '$4 ~ "^"ip"/" {print $2}')
export IFACE
echo "[entrypoint] interface VRRP = $IFACE, etat initial = $STATE, priorite = $PRIORITY"

# 1) HAProxy (arrière-plan), après vérification de la configuration
haproxy -c -f /usr/local/etc/haproxy/haproxy.cfg
haproxy -f /usr/local/etc/haproxy/haproxy.cfg -D

# 2) Keepalived (premier plan : s'il s'arrête, le conteneur s'arrête)
envsubst '${STATE} ${PRIORITY} ${IFACE} ${MY_IP} ${PEER_IP} ${AUTH_PASS}' \
  < /etc/keepalived/keepalived.conf.tpl > /etc/keepalived/keepalived.conf
exec keepalived -n -l -D -f /etc/keepalived/keepalived.conf
