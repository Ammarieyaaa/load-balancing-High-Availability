#!/bin/bash
RUN="${1:-1}"
OUT="C5_V1_${RUN}.csv"
N=300
echo "horodatage,code,serveur" > "$OUT"
./scale.sh remove web4 >/dev/null 2>&1
./scale.sh add web4 >/dev/null 2>&1
sleep 6
rm -f slow_${RUN}_*.rc
for i in 1 2 3 4 5 6; do
  ( docker exec client1 curl -s -m 120 -r 0-6291455 -o /dev/null http://10.0.2.10/download/big.bin; echo $? > slow_${RUN}_$i.rc ) &
done
( for i in $(seq 1 $N); do
    R=$(docker exec client1 curl -s -m 2 -w ' %{http_code}' http://10.0.2.10/whoami)
    echo "$(date +%s.%N),${R##* },$(echo ${R% *} | awk '{print $1}')" >> "$OUT"
    sleep 0.1
  done ) &
sleep 2
echo "Sessions web4 avant retrait : $(echo 'show stat' | socat - TCP:127.0.0.1:9999 | awk -F, '$1=="be" && $2=="web4" {print $5}')"
echo "Retrait de web4..."
T0=$(date +%s.%N)
./scale.sh remove web4
T1=$(date +%s.%N)
echo "Duree de vidange : $(echo "$T1 - $T0" | bc) s"
wait
echo "Erreurs requetes normales : $(awk -F, 'NR>1 && $2!=200 {e++} END{print e+0}' "$OUT") / $N"
echo "Connexions lentes en echec : $(cat slow_${RUN}_*.rc | grep -vc '^0$') / 6"
