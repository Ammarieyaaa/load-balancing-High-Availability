#!/usr/bin/env bash
# Usage : bash perf/campagne.sh <v0|v1> [nb_repetitions]
# Lance C1, C2, C3 en nb_repetitions exemplaires (3 par défaut).
set -euo pipefail

VER=${1:?version v0 ou v1}
REPS=${2:-3}
CPUS=${CPUS:-0.5}        # même limite pour tous les serveurs web
DIR="$(cd "$(dirname "$0")" && pwd)"

echo "== Limite CPU $CPUS sur les serveurs web =="
for w in web1 web2 web3; do
  if docker ps --format '{{.Names}}' | grep -qx "$w"; then
    docker update --cpus "$CPUS" "$w" >/dev/null
    echo "  $w : $CPUS CPU"
  fi
done

for run in $(seq 1 "$REPS"); do
  for scen in C1 C2 C3; do
    bash "$DIR/load.sh" "$scen" "$VER" "$run"
    sleep 15               # retour au calme entre deux mesures
  done
done
echo "== Campagne $VER terminée : $REPS répétitions =="
