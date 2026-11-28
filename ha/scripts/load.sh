#!/bin/bash
# Charge sur la VIP depuis client1 (arrière-plan) ; code HTTP et temps de chaque requête dans /tmp/load_*.log (dans client1).
# Usage : ./load.sh [nb_workers] [duree_en_secondes]     ex: ./load.sh 10 70
N=${1:-10}
DUR=${2:-60}
docker exec -d client1 sh -c "rm -f /tmp/load_*.log; end=\$((\$(date +%s)+$DUR)); for i in \$(seq 1 $N); do (while [ \$(date +%s) -lt \$end ]; do curl -s -o /dev/null -m 2 -w '%{http_code} %{time_total}\n' http://10.0.2.10/whoami >> /tmp/load_\$i.log; done) & done; wait"
echo "$(date +%T.%N) -> charge lancee : $N workers pendant $DUR s"
