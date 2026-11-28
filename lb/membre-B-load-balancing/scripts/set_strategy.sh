#!/bin/bash
# Usage : ./set_strategy.sh {roundrobin|leastconn|source|weighted} [conteneur]
#   conteneur : haproxy (défaut), lb1, lb2, ...
# Variables optionnelles :
#   STRATEGIES_DIR : dossier des fichiers de stratégie (défaut : haproxy/strategies)
#   ACTIVE_CONFIG  : chemin du haproxy.cfg actif sur l'hôte (détecté automatiquement sinon)

PROJECT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
STRATEGY="$1"
CONTAINER="${2:-haproxy}"
STRATEGIES_DIR="${STRATEGIES_DIR:-$PROJECT_DIR/haproxy/strategies}"

# Choix de la stratégie
case "$STRATEGY" in
    roundrobin|leastconn|source|weighted) ;;
    *)
        echo "Usage : ./set_strategy.sh {roundrobin|leastconn|source|weighted} [conteneur]"
        exit 1
        ;;
esac

CONFIG="$STRATEGIES_DIR/$STRATEGY.cfg"

# Vérifier que le fichier de stratégie existe
if [ ! -f "$CONFIG" ]; then
    echo "Erreur : fichier de configuration introuvable : $CONFIG"
    exit 1
fi

# Vérifier que le conteneur tourne
if [ "$(docker inspect -f '{{.State.Running}}' "$CONTAINER" 2>/dev/null)" != "true" ]; then
    echo "Erreur : le conteneur '$CONTAINER' n'existe pas ou n'est pas démarré."
    exit 1
fi

# Trouver le haproxy.cfg actif sur l'hôte (fichier monté, sinon dossier monté)
if [ -z "$ACTIVE_CONFIG" ]; then
    ACTIVE_CONFIG="$(docker inspect -f '{{range .Mounts}}{{if eq .Destination "/usr/local/etc/haproxy/haproxy.cfg"}}{{.Source}}{{end}}{{end}}' "$CONTAINER")"
fi
if [ -z "$ACTIVE_CONFIG" ]; then
    DIR_SRC="$(docker inspect -f '{{range .Mounts}}{{if eq .Destination "/usr/local/etc/haproxy"}}{{.Source}}{{end}}{{end}}' "$CONTAINER")"
    [ -n "$DIR_SRC" ] && ACTIVE_CONFIG="$DIR_SRC/haproxy.cfg"
fi
if [ -z "$ACTIVE_CONFIG" ] || [ ! -f "$ACTIVE_CONFIG" ]; then
    echo "Erreur : haproxy.cfg actif introuvable pour '$CONTAINER'."
    echo "Définir ACTIVE_CONFIG=/chemin/vers/haproxy.cfg et relancer."
    exit 1
fi

echo "Conteneur : $CONTAINER"
echo "Config active : $ACTIVE_CONFIG"
echo "Vérification de la configuration..."

# Copier temporairement le fichier dans le conteneur
docker cp "$CONFIG" "$CONTAINER":/tmp/haproxy-check.cfg || exit 1

# Vérifier la syntaxe HAProxy (le conteneur fournit STATS_PASS)
if ! docker exec "$CONTAINER" haproxy -c -f /tmp/haproxy-check.cfg; then
    echo "Erreur : configuration invalide. Configuration active conservée."
    docker exec "$CONTAINER" rm -f /tmp/haproxy-check.cfg
    exit 1
fi
docker exec "$CONTAINER" rm -f /tmp/haproxy-check.cfg

# Sauvegarde puis activation de la configuration choisie
cp "$ACTIVE_CONFIG" "$ACTIVE_CONFIG.bak" || exit 1
cat "$CONFIG" > "$ACTIVE_CONFIG" || exit 1

# Redémarrer HAProxy
docker restart "$CONTAINER" > /dev/null
sleep 2

# Contrôle après redémarrage : retour arrière si le conteneur ne tourne pas
if [ "$(docker inspect -f '{{.State.Running}}' "$CONTAINER")" != "true" ]; then
    echo "Erreur : $CONTAINER ne redémarre pas. Retour à l'ancienne configuration."
    cat "$ACTIVE_CONFIG.bak" > "$ACTIVE_CONFIG"
    docker restart "$CONTAINER" > /dev/null
    exit 1
fi

echo "Stratégie activée sur $CONTAINER : $STRATEGY"
docker exec "$CONTAINER" grep -m1 "balance" /usr/local/etc/haproxy/haproxy.cfg
