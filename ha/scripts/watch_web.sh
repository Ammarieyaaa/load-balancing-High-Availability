#!/bin/bash
# État d'un serveur web vu par HAProxy (stats lues DANS lb1, ou lb2 si lb1 est arrêté). Affiche chaque changement avec l'heure.
# Usage : ./watch_web.sh [web2]      (Ctrl+C pour arrêter)
S=${1:-web2}
BACKEND=${BACKEND:-web_servers}
# mot de passe de /stats : variable STATS_PASS, lue dans ha/.env si absente de l'environnement
[ -z "$STATS_PASS" ] && [ -f "$(dirname "$0")/../.env" ] && . "$(dirname "$0")/../.env"
AUTH=${STATS_AUTH:-admin:${STATS_PASS}}
prev=""
echo "Surveillance de $S (Ctrl+C pour arreter)"
while true; do
  st=""
  for lb in lb1 lb2; do
    out=$(docker exec $lb curl -s -m 1 -u "$AUTH" "http://127.0.0.1:8404/stats;csv" 2>/dev/null)
    if [ -n "$out" ]; then
      st=$(echo "$out" | awk -F, -v b="$BACKEND" -v s="$S" '$1==b && $2==s {print $18}')
      break
    fi
  done
  if [ "$st" != "$prev" ]; then echo "$(date +%T.%N) $S : ${st:-?}"; prev="$st"; fi
  sleep 0.2
done
