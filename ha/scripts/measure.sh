#!/bin/bash
# Envoie une requête toutes les ~0,1 s sur la VIP (depuis client1) et enregistre le résultat en CSV.
# Usage : ./measure.sh ../results/P2_V1_1.csv     (Ctrl+C pour arrêter)
OUT=${1:-../results/test.csv}
VIP=10.0.2.10
mkdir -p "$(dirname "$OUT")"
echo "horodatage,requete,erreur,latence_ms,serveur" > "$OUT"
n=0
echo "Mesure en cours sur http://$VIP/ -> $OUT (Ctrl+C pour arrêter)"
while true; do
  n=$((n+1))
  ts=$(date +%s.%N)
  res=$(docker exec client1 curl -s -m 0.4 -w ' %{http_code} %{time_total}' "http://$VIP/whoami" 2>/dev/null | tr -d '\n')
  echo "$res" | awk -v ts="$ts" -v n="$n" '{
      if (NF<2) { code="000"; t=0; srv="-" } else { code=$(NF-1); t=$NF; srv=(NF>=3)?$1:"-" }
      err=(code=="200")?0:1
      printf "%s,%d,%d,%.0f,%s\n", ts, n, err, t*1000, srv }' >> "$OUT"
  sleep 0.1
done
