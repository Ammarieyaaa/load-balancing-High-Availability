#!/bin/bash
# Usage : ./test_C4.sh NUMERO_RUN   (ex : ./test_C4.sh 1)
RUN="${1:-1}"
OUT="C4_V1_${RUN}.csv"
echo "horodatage,code,serveur" > "$OUT"
./scale.sh remove web4 >/dev/null 2>&1
( for i in $(seq 1 300); do
    R=$(docker exec client1 curl -s -m 2 -w ' %{http_code}' http://10.0.2.10/whoami)
    echo "$(date +%s.%N),${R##* },$(echo ${R% *} | awk '{print $1}')" >> "$OUT"
    sleep 0.1
  done ) &
sleep 5
echo "Ajout de web4..."
echo "T_ADD $(date +%s.%N)" >> "$OUT.t"; ./scale.sh add web4; echo "T_FIN $(date +%s.%N)" >> "$OUT.t"
wait
OK=$(grep -c ',200,' "$OUT")
echo "Requetes OK : $OK / 300"
echo "Serveurs vus :"; cut -d, -f3 "$OUT" | sort | uniq -c
