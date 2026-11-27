#!/usr/bin/env bash
# =============================================================================
# test_infra.sh - vérification automatique du socle (bloc A)
#   bash infra/scripts/test_infra.sh v0
#   bash infra/scripts/test_infra.sh v1
# Écrit aussi un résumé CSV dans infra/results/test_infra_<version>.csv
# =============================================================================
# Git Bash (Windows) : ne pas convertir les chemins /xxx passés à docker
export MSYS_NO_PATHCONV=1
set -uo pipefail
VERSION="${1:-v1}"
INFRA_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
RESULTS="$INFRA_DIR/results"; mkdir -p "$RESULTS"
CSV="$RESULTS/test_infra_${VERSION}.csv"
echo "horodatage,test,resultat,detail" > "$CSV"

PASS=0; FAILS=0
check() {   # check "description" attendu obtenu
    local d="$1" exp="$2" got="$3" r
    if [ "$got" = "$exp" ]; then r=OK; PASS=$((PASS+1)); printf '  \033[32m[OK]\033[0m    %s\n' "$d"
    else r=ECHEC; FAILS=$((FAILS+1)); printf '  \033[31m[ECHEC]\033[0m %s (attendu "%s", obtenu "%s")\n' "$d" "$exp" "$got"; fi
    echo "$(date -Iseconds),\"$d\",$r,\"$got\"" >> "$CSV"
}
http()  { docker exec "$1" curl -s -m 3 -o /dev/null -w '%{http_code}' "$2" 2>/dev/null; true; }
body()  { docker exec "$1" curl -s -m 3 "$2" 2>/dev/null | tr -d '\r\n'; }
probe() { # conteneur jetable placé dans un réseau donné
    local net="$1"; shift
    docker run --rm --network "$net" p9/client:1.0 "$@" 2>/dev/null
}

WEBS="web1"; [ "$VERSION" = v1 ] && WEBS="web1 web2 web3"

echo "== Réseaux et adressage"
for n in "net_clients 10.0.1.0/24" "net_lb 10.0.2.0/24" "net_web 10.0.3.0/24" "net_sup 10.0.4.0/24"; do
    set -- $n
    check "réseau $1 = $2" "$2" "$(docker network inspect -f '{{(index .IPAM.Config 0).Subnet}}' "$1" 2>/dev/null)"
done
i=1; for w in $WEBS; do
    check "$w a l'adresse 10.0.3.2$i" "10.0.3.2$i" "$(docker inspect -f '{{(index .NetworkSettings.Networks "net_web").IPAddress}}' "$w" 2>/dev/null)"
    i=$((i+1))
done

echo "== Service web (depuis la zone net_web, position du répartiteur)"
i=1; for w in $WEBS; do
    ip="10.0.3.2$i"
    check "$w GET /health = 200"      200 "$(probe net_web curl -s -m 3 -o /dev/null -w '%{http_code}' http://$ip/health)"
    check "$w GET /whoami = $w"       "$w" "$(probe net_web curl -s -m 3 http://$ip/whoami | tr -d '\r\n')"
    check "$w en-tête X-Server"       "$w" "$(probe net_web curl -s -m 3 -I http://$ip/ | awk -F': ' 'tolower($1)=="x-server"{print $2}' | tr -d '\r\n')"
    check "$w fichier C5 = 20971520 o" 20971520 "$(probe net_web curl -s -m 3 -I http://$ip/download/big.bin | awk -F': ' 'tolower($1)=="content-length"{print $2}' | tr -d '\r\n')"
    check "$w exporter :9113 nginx_up 1" "nginx_up 1" "$(docker run --rm --network container:$w p9/client:1.0 curl -s -m 3 http://127.0.0.1:9113/metrics 2>/dev/null | grep -m1 '^nginx_up ')"
    check "$w /nginx_status refusé depuis le réseau" 000 "$(probe net_web curl -s -m 2 -o /dev/null -w '%{http_code}' http://$ip:8080/nginx_status || true)"
    i=$((i+1))
done

echo "== Routage via le pare-feu (netagent)"
check "client1 : route 10.0.2.0/24 via 10.0.1.254" "via 10.0.1.254" "$(docker exec client1 ip route show 10.0.2.0/24 | grep -o 'via [0-9.]*')"
check "web1 : route 10.0.4.0/24 via 10.0.3.254"    "via 10.0.3.254" "$(docker run --rm --network container:web1 p9/client:1.0 ip route show 10.0.4.0/24 | grep -o 'via [0-9.]*')"

echo "== Filtrage entre zones (mode $VERSION)"
if [ "$VERSION" = v0 ]; then
    check "client1 -> web1:80 autorisé (accès direct V0)" 200 "$(http client1 http://10.0.3.21/health)"
    check "client1 -> web1 /whoami"                       web1 "$(body client1 http://10.0.3.21/whoami)"
else
    check "client1 -> web1:80 BLOQUÉ (tout passe par la VIP)" 000 "$(http client1 http://10.0.3.21/health)"
    check "client2 -> web2:80 BLOQUÉ"                          000 "$(http client2 http://10.0.3.22/health)"
    if docker ps --format '{{.Names}}' | grep -qx lb1; then
        check "client1 -> VIP 10.0.2.10 /health = 200" 200 "$(http client1 http://10.0.2.10/health)"
    else
        echo "  (lb1 absent : test de la VIP ignoré)"
    fi
fi
check "client1 -> web1:22 (SSH) BLOQUÉ" 1 "$(docker exec client1 bash -c 'timeout 2 bash -c "</dev/tcp/10.0.3.21/22" 2>/dev/null && echo 0 || echo 1')"

echo "== SSH par clé (BNF5)"
check "admin -> web1 par clé"                 web1 "$(docker exec admin ssh -o BatchMode=yes -o ConnectTimeout=3 admin@10.0.3.21 hostname 2>/dev/null | tr -d '\r\n')"
check "connexion par mot de passe refusée"    refuse "$(docker exec admin ssh -o BatchMode=yes -o ConnectTimeout=3 -o PubkeyAuthentication=no admin@10.0.3.21 true >/dev/null 2>&1 && echo accepte || echo refuse)"
check "connexion root refusée"                refuse "$(docker exec admin ssh -o BatchMode=yes -o ConnectTimeout=3 root@10.0.3.21 true >/dev/null 2>&1 && echo accepte || echo refuse)"

echo
echo "Résultat : $PASS OK, $FAILS échec(s)  ->  $CSV"
[ "$FAILS" = 0 ]
