#!/usr/bin/env bash
# =============================================================================
# destroy.sh - supprime tout l'environnement du projet 9
#
#   bash infra/destroy.sh          conteneurs + réseaux (images et clés gardées)
#   bash infra/destroy.sh --all    + images p9/* et clés SSH
# =============================================================================
# Git Bash (Windows) : ne pas convertir les chemins /xxx passés à docker
export MSYS_NO_PATHCONV=1
set -uo pipefail

INFRA_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "$INFRA_DIR/.." && pwd)"
BLOCKS="${BLOCKS:-lb ha monitoring}"
cd "$INFRA_DIR"

echo "==> Arrêt des blocs des autres membres"
for b in $BLOCKS; do
    f="../$b/docker-compose.yml"
    [ -f "$f" ] && docker compose -f "$f" down --remove-orphans
done

echo "==> Arrêt des serveurs ajoutés par scale.sh (web4 à web10)"
for n in 4 5 6 7 8 9 10; do
    docker rm -f "web$n" "web$n-exporter" >/dev/null 2>&1 || true
done

echo "==> Arrêt du socle et suppression des réseaux"
docker compose -f docker-compose.yml --profile v1 --profile tools down --remove-orphans

# Un conteneur encore attaché empêcherait la suppression d'un réseau
for n in net_clients net_lb net_web net_sup; do
    if docker network inspect "$n" >/dev/null 2>&1; then
        for c in $(docker network inspect -f '{{range .Containers}}{{.Name}} {{end}}' "$n"); do
            docker rm -f "$c" >/dev/null
        done
        docker network rm "$n" >/dev/null && echo "    réseau $n supprimé"
    fi
done

if [ "${1:-}" = "--all" ]; then
    echo "==> Suppression des images et des clés"
    docker rmi -f p9/web:1.0 p9/client:1.0 p9/fw:1.0 p9/netagent:1.0 >/dev/null 2>&1 || true
    rm -f "$INFRA_DIR"/ssh/id_ed25519 "$INFRA_DIR"/ssh/id_ed25519.pub
fi
echo "==> Environnement supprimé"
