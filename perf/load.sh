#!/usr/bin/env bash
# Usage : bash perf/load.sh <C1|C2|C3> <v0|v1> <run>
# QUICK=1 : version courte (5 s par palier) pour tester, fichier test_*.csv
set -euo pipefail

SCEN=${1:?scénario C1, C2 ou C3}
VER=${2:?version v0 ou v1}
RUN=${3:?numéro de répétition}

case "$VER" in
  v0) URL="http://10.0.3.21/" ;;   # Web1 seul, accès direct
  v1) URL="http://10.0.2.10/" ;;   # VIP des répartiteurs
  *)  echo "version inconnue : $VER"; exit 1 ;;
esac

DIR="$(cd "$(dirname "$0")" && pwd)"
OUT="$DIR/results"; mkdir -p "$OUT"
CLIENT=client1

D1=60; D2=30; D3=20            # durées par défaut (s)
PREFIX=""
if [ -n "${QUICK:-}" ]; then D1=5; D2=5; D3=5; PREFIX="test_"; fi
FILE="$OUT/${PREFIX}${SCEN}_${VER}_${RUN}.csv"

docker cp "$DIR/report.lua" "$CLIENT:/tmp/report.lua" >/dev/null
echo "horodatage,requetes,erreurs,latence,p95,rps,connexions" > "$FILE"

# palier <connexions> <durée> <threads>
palier() {
  local line
  line=$(docker exec "$CLIENT" wrk -t"$3" -c"$1" -d"${2}s" -s /tmp/report.lua "$URL" \
         | grep '^RESULT,' | cut -d, -f2-)
  line=$(echo "$line" | awk -F, -v d="$2" '{printf "%s,%s,%s,%s,%.1f",$1,$2,$3,$4,$1/d}')
  echo "$(date -Iseconds),${line},$1" >> "$FILE"
  echo "  $1 connexions -> $line"
}

echo "== $SCEN sur $VER ($URL), run $RUN =="
case "$SCEN" in
  C1) palier 10 "$D1" 2 ;;
  C2) palier 300 "$D2" 4 ;;
  C3) for c in 5 10 25 50 100 200 400 800; do palier "$c" "$D3" 4; sleep 5; done ;;
  *)  echo "scénario inconnu : $SCEN"; exit 1 ;;
esac
echo "Résultats : $FILE"
