#!/bin/bash
# Latence (requêtes réussies seulement) : moyenne, p95, max.
# Usage : ./latency.sh ../results/P3_V1_1.csv
awk -F, 'NR>1 && $3==0 {print $4}' "$1" | sort -n | awk '{a[NR]=$1; s+=$1} END {
  if (NR==0) {print "aucune requete reussie"; exit}
  i=int(NR*0.95); if (i<NR*0.95) i++; if (i<1) i=1
  printf "latence : moyenne %.0f ms, p95 %d ms, max %d ms (%d requetes OK)\n", s/NR, a[i], a[NR], NR }'
