#!/bin/sh
# =============================================================================
# netagent : routes statiques inter-zones
# -----------------------------------------------------------------------------
# Docker ne sait pas donner de routes statiques à un conteneur. Sans elles,
# un conteneur ne peut joindre que sa propre zone. Pour chaque conteneur
# attaché à au moins une zone 10.0.X.0/24, on ajoute une route vers chaque
# AUTRE zone via le pare-feu (10.0.<zone attachée>.254).
#
# Appliqué au démarrage puis à chaque événement "start" ou "connect" :
# un conteneur redémarré (panne P1-P4) ou ajouté (scale.sh add web4)
# récupère ses routes immédiatement. Un scan toutes les 15 s sert de filet.
# =============================================================================
ZONES="10.0.1 10.0.2 10.0.3 10.0.4"
FW_HOST=254

log() { echo "[netagent] $(date '+%H:%M:%S') $*"; }

apply() {
    c="$1"
    name=$(docker inspect -f '{{.Name}}' "$c" 2>/dev/null | sed 's#^/##')
    [ -z "$name" ] && return 0
    [ "$name" = "fw" ] && return 0
    # Les exporters partagent la pile réseau de leur serveur : rien à faire
    mode=$(docker inspect -f '{{.HostConfig.NetworkMode}}' "$c")
    case "$mode" in container:*|host|none) return 0 ;; esac

    pid=$(docker inspect -f '{{.State.Pid}}' "$c")
    [ -z "$pid" ] || [ "$pid" = "0" ] && return 0
    ips=$(docker inspect -f '{{range .NetworkSettings.Networks}}{{.IPAddress}} {{end}}' "$c")

    attached=""
    for ip in $ips; do
        p=$(echo "$ip" | cut -d. -f1-3)
        case " $ZONES " in *" $p "*) attached="$attached $p" ;; esac
    done
    [ -z "$attached" ] && return 0

    gwzone=$(echo $attached | awk '{print $1}')
    gw="$gwzone.$FW_HOST"
    for z in $ZONES; do
        case " $attached " in *" $z "*) continue ;; esac
        # Route déjà en place : rien à faire (pas de bruit dans les logs)
        nsenter -t "$pid" -n ip route show "$z.0/24" 2>/dev/null | grep -q "via $gw" && continue
        if nsenter -t "$pid" -n ip route replace "$z.0/24" via "$gw" 2>/dev/null; then
            log "$name : $z.0/24 via $gw"
        else
            log "$name : échec route $z.0/24 via $gw"
        fi
    done
}

# Un exporter partage la pile réseau de son serveur (network_mode container:).
# Si le serveur redémarre, sa pile réseau est recréée et l'exporter reste
# attaché à l'ancienne, devenue vide : on le relance pour qu'il la rejoigne.
restart_dependents() {
    id=$(docker inspect -f '{{.Id}}' "$1" 2>/dev/null) || return 0
    name=$(docker inspect -f '{{.Name}}' "$1" | sed 's#^/##')
    for d in $(docker ps -aq); do
        m=$(docker inspect -f '{{.HostConfig.NetworkMode}}' "$d" 2>/dev/null)
        if [ "$m" = "container:$id" ] || [ "$m" = "container:$name" ]; then
            dn=$(docker inspect -f '{{.Name}}' "$d" | sed 's#^/##')
            docker restart "$d" >/dev/null 2>&1 && log "$dn relancé (pile réseau de $name recréée)"
        fi
    done
}

scan() { for c in $(docker ps -q); do apply "$c"; done; }

log "démarrage"

# 1) Abonnement aux événements AVANT le premier scan : un conteneur démarré
#    entre les deux ne peut pas être oublié.
docker events \
    --filter type=container --filter event=start \
    --filter type=network --filter event=connect \
    --format '{{.Type}} {{.Actor.ID}} {{index .Actor.Attributes "container"}}' |
while read -r type id cont; do
    if [ "$type" = "network" ]; then apply "$cont"; else apply "$id"; restart_dependents "$id"; fi
done &

# 2) Conteneurs déjà en marche, puis filet de sécurité toutes les 15 s
sleep 1
while true; do scan; sleep 15; done
