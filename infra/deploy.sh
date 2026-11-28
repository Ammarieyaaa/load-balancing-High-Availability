#!/usr/bin/env bash
# =============================================================================
# deploy.sh - déploiement reproductible du projet 9 (BNF6)
#
#   bash infra/deploy.sh v0     architecture de référence : Web1 seul, accès direct
#   bash infra/deploy.sh v1     socle V1 (Web1-3, Client1-2) + blocs lb/ ha/ monitoring/
#
# Options :
#   --no-build     ne reconstruit pas les images
#   --save         exporte les images dans infra/images/ (chargement à l'avance)
#
# Le script est idempotent : on peut le relancer, ou passer de v0 à v1.
# =============================================================================
# Git Bash (Windows) : ne pas convertir les chemins /xxx passés à docker
export MSYS_NO_PATHCONV=1
set -euo pipefail

INFRA_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "$INFRA_DIR/.." && pwd)"
cd "$INFRA_DIR"

VERSION="${1:-}"
shift || true
BUILD=1
SAVE=0
for arg in "$@"; do
    case "$arg" in
        --no-build) BUILD=0 ;;
        --save)     SAVE=1 ;;
        *) echo "Option inconnue : $arg"; exit 1 ;;
    esac
done

# Blocs des autres membres, lancés en V1 s'ils contiennent un docker-compose.yml
BLOCKS="${BLOCKS:-lb ha monitoring}"

say()  { printf '\n\033[1;34m==> %s\033[0m\n' "$*"; }
ok()   { printf '    \033[32mOK\033[0m %s\n' "$*"; }
fail() { printf '    \033[31mERREUR\033[0m %s\n' "$*"; exit 1; }

case "$VERSION" in
    v0|v1) ;;
    *) echo "Usage : bash infra/deploy.sh v0|v1 [--no-build] [--save]"; exit 1 ;;
esac

# Chemins relatifs : fonctionne sous Linux comme sous Git Bash (Windows)
COMPOSE=(docker compose -f docker-compose.yml)

# --- 1. Prérequis -----------------------------------------------------------
say "1/6 Vérification des prérequis"
command -v docker >/dev/null || fail "docker introuvable (voir README, Prérequis)"
docker info >/dev/null 2>&1   || fail "le démon Docker ne répond pas (Docker Desktop est-il lancé ?)"
docker compose version >/dev/null 2>&1 || fail "docker compose v2 introuvable"
ok "Docker $(docker version --format '{{.Server.Version}}'), $(docker compose version --short)"

# Docker Engine installé directement sous Linux/WSL (pas Docker Desktop) :
# avec bridge-nf-call-iptables=1, la VIP ne répond pas aux clients
# (observé par le bloc C). Voir README, Dépannage. On prévient sans rien changer.
BRNF=/proc/sys/net/bridge/bridge-nf-call-iptables
if [ -r "$BRNF" ] && [ "$(cat "$BRNF")" = 1 ] \
   && [ "$(docker info --format '{{.OperatingSystem}}')" != "Docker Desktop" ]; then
    printf '    \033[33mATTENTION\033[0m Docker Engine natif avec bridge-nf-call-iptables=1 :\n'
    printf '              si la VIP ne répond pas, lancer : sudo sysctl -w net.bridge.bridge-nf-call-iptables=0\n'
fi

# --- 2. Images ----------------------------------------------------------------
say "2/6 Images (p9/web, p9/client, p9/fw, p9/netagent)"
if [ "$BUILD" = 1 ]; then
    # Une seule construction par image, l'une après l'autre : plusieurs services
    # partagent la même image (web1-3 -> p9/web, client1-2/admin/keygen ->
    # p9/client). Les construire en parallèle peut échouer avec
    # « image p9/web:1.0 already exists » (signalé sur Docker 29).
    for svc in web1 client1 fw netagent; do
        "${COMPOSE[@]}" build "$svc"
    done
    docker pull -q nginx/nginx-prometheus-exporter:1.3.0 >/dev/null
fi
ok "images prêtes"
if [ "$SAVE" = 1 ]; then
    mkdir -p "$INFRA_DIR/images"
    docker save -o images/p9-images.tar \
        p9/web:1.0 p9/client:1.0 p9/fw:1.0 p9/netagent:1.0 \
        nginx/nginx-prometheus-exporter:1.3.0
    ok "images exportées dans infra/images/p9-images.tar (docker load -i ...)"
fi

# --- 3. Clés SSH ---------------------------------------------------------------
say "3/6 Clés SSH de l'administrateur (BNF5)"
"${COMPOSE[@]}" --profile tools run --rm keygen
[ -f "$INFRA_DIR/ssh/id_ed25519.pub" ] || fail "clé non générée"
ok "infra/ssh/id_ed25519(.pub) (exclues de Git)"

# --- 4. Socle ------------------------------------------------------------------
say "4/6 Réseaux et conteneurs du socle ($VERSION)"
if [ "$VERSION" = v0 ]; then
    # On retire les conteneurs propres à V1 s'ils existent (retour à V0)
    docker rm -f web2 web3 web2-exporter web3-exporter client2 >/dev/null 2>&1 || true
fi
MODE="$VERSION" "${COMPOSE[@]}" --profile "$VERSION" up -d --remove-orphans
docker exec fw /fw/rules.sh "$VERSION" >/dev/null
ok "pare-feu en mode $VERSION"

# --- 5. Blocs des autres membres (V1) ----------------------------------------
say "5/6 Blocs lb / ha / monitoring"
if [ "$VERSION" = v1 ]; then
    for b in $BLOCKS; do
        f="../$b/docker-compose.yml"
        if [ -f "$f" ]; then
            # Un bloc qui fournit un .env.example a besoin de son .env (mots de passe)
            if [ -f "../$b/.env.example" ] && [ ! -f "../$b/.env" ]; then
                fail "$b/.env manquant : cp $b/.env.example $b/.env puis renseigner les mots de passe"
            fi
            docker compose -f "$f" up -d
            ok "$b/ lancé"
        else
            echo "    -- $b/docker-compose.yml absent, ignoré"
        fi
    done
else
    echo "    -- non utilisés en V0"
fi

# --- 6. Attente de l'état sain -------------------------------------------------
say "6/6 Attente des contrôles de santé"
WEBS="web1"; [ "$VERSION" = v1 ] && WEBS="web1 web2 web3"
for w in $WEBS; do
    for i in $(seq 1 30); do
        s=$(docker inspect -f '{{.State.Health.Status}}' "$w" 2>/dev/null || echo absent)
        [ "$s" = healthy ] && break
        sleep 1
    done
    [ "$s" = healthy ] && ok "$w healthy" || fail "$w : état $s"
done

say "Déploiement $VERSION terminé"
if [ "$VERSION" = v0 ]; then
    echo "    Test : docker exec client1 curl -s http://10.0.3.21/whoami"
else
    echo "    Test : docker exec client1 curl -s http://10.0.2.10/whoami   (VIP, nécessite lb/ et ha/)"
fi
echo "    Vérification complète : bash infra/scripts/test_infra.sh $VERSION"
