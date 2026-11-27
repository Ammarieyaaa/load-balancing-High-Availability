#!/bin/sh
# =============================================================================
# Règles de filtrage entre zones (bloc A, sécurité réseau)
# Usage : rules.sh v0|v1        (dans le conteneur fw)
#         docker exec fw /fw/rules.sh v1
#
# Politique : tout est refusé entre zones sauf les flux listés ci-dessous.
#   Zones : clients 10.0.1.0/24 | lb 10.0.2.0/24 | web 10.0.3.0/24 | sup 10.0.4.0/24
# =============================================================================
set -e
MODE="${1:-${MODE:-v0}}"
ALLOW_IPERF="${ALLOW_IPERF:-1}"

CLIENTS=10.0.1.0/24
LB=10.0.2.0/24
WEB=10.0.3.0/24
VIP=10.0.2.10
WEB1=10.0.3.21
PROMETHEUS=10.0.4.31
ADMIN=10.0.4.40

ipt() { iptables "$@"; }

# Remise à zéro (le script est idempotent)
ipt -F; ipt -X; ipt -Z
ipt -P INPUT DROP
ipt -P OUTPUT ACCEPT
ipt -P FORWARD DROP

# Le pare-feu lui-même : uniquement les réponses et le ping
ipt -A INPUT -i lo -j ACCEPT
ipt -A INPUT -m conntrack --ctstate ESTABLISHED,RELATED -j ACCEPT
ipt -A INPUT -p icmp --icmp-type echo-request -j ACCEPT

# Flux déjà autorisés : on laisse passer les réponses
ipt -A FORWARD -m conntrack --ctstate ESTABLISHED,RELATED -j ACCEPT
ipt -A FORWARD -m conntrack --ctstate INVALID -j DROP
# Ping entre zones (diagnostic)
ipt -A FORWARD -p icmp --icmp-type echo-request -j ACCEPT

# --- Accès des clients au service ------------------------------------------
if [ "$MODE" = "v0" ]; then
    # V0 : accès direct à Web1 (architecture de référence, SPOF)
    ipt -A FORWARD -s $CLIENTS -d $WEB1 -p tcp --dport 80 -j ACCEPT
else
    # V1 : les clients ne voient QUE la VIP. Les serveurs web ne sont plus
    # joignables directement : tout passe par le répartiteur.
    ipt -A FORWARD -s $CLIENTS -d $VIP -p tcp --dport 80 -j ACCEPT
fi

# iperf3 (campagne C3) : clients -> serveurs web, port 5201
if [ "$ALLOW_IPERF" = "1" ]; then
    ipt -A FORWARD -s $CLIENTS -d $WEB -p tcp --dport 5201 -j ACCEPT
fi

# --- Supervision : Prometheus seulement --------------------------------------
ipt -A FORWARD -s $PROMETHEUS -d $LB  -p tcp --dport 8404 -j ACCEPT   # stats HAProxy
ipt -A FORWARD -s $PROMETHEUS -d $WEB -p tcp --dport 9113 -j ACCEPT   # exporters Nginx

# --- Administration : SSH par clé, depuis le poste admin uniquement ---------
ipt -A FORWARD -s $ADMIN -d $LB  -p tcp --dport 22 -j ACCEPT
ipt -A FORWARD -s $ADMIN -d $WEB -p tcp --dport 22 -j ACCEPT

# Tout le reste est refusé (compteur visible avec : iptables -L FORWARD -v -n)
ipt -A FORWARD -j DROP

echo "[fw] règles appliquées, mode=$MODE, iperf=$ALLOW_IPERF"
