#!/bin/bash

# Dossier du projet
PROJECT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"

# Choix de la strategie
case "$1" in
    roundrobin)
        CONFIG="$PROJECT_DIR/haproxy/strategies/roundrobin.cfg"
        ;;
    leastconn)
        CONFIG="$PROJECT_DIR/haproxy/strategies/leastconn.cfg"
        ;;
    source)
        CONFIG="$PROJECT_DIR/haproxy/strategies/source.cfg"
        ;;
    weighted)
        CONFIG="$PROJECT_DIR/haproxy/strategies/weighted.cfg"
        ;;
    *)
        echo "Usage : ./set_strategy.sh {roundrobin|leastconn|source|weighted}"
        exit 1
        ;;
esac

ACTIVE_CONFIG="$PROJECT_DIR/haproxy/haproxy.cfg"

# Verifier que le fichier existe
if [ ! -f "$CONFIG" ]; then
    echo "Erreur : fichier de configuration introuvable."
    exit 1
fi

echo "Verification de la configuration..."

# Copier temporairement le fichier dans le conteneur
docker cp "$CONFIG" haproxy:/tmp/haproxy-check.cfg || exit 1

# Verifier la syntaxe HAProxy
if ! docker exec haproxy haproxy -c -f /tmp/haproxy-check.cfg; then
    echo "Erreur : configuration invalide. Configuration active conservee."
    exit 1
fi

# Activer la configuration choisie
cp "$CONFIG" "$ACTIVE_CONFIG"

# Redemarrer HAProxy
docker restart haproxy

echo "Strategie activee : $1"
