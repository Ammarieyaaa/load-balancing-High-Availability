#!/bin/bash
# Calcule les coupures (temps de basculement) et les requêtes perdues à partir d'un CSV.
# Usage : ./analyze.sh ../results/P2_V1_1.csv
awk -F, 'NR>1 {
  total++
  if ($3==1) { if(!inerr){start=prev_ok; inerr=1; cnt=0}; cnt++; nerr++ }
  else {
    if (inerr) { printf "Coupure %d : %.2f s, %d requetes perdues\n", ++k, $1-start, cnt; inerr=0 }
    prev_ok=$1
  }
}
END {
  if (inerr) print "ATTENTION : coupure non terminee a la fin de la mesure"
  printf "Total : %d requetes, %d erreurs, disponibilite %.2f %%\n", total, nerr, (total-nerr)*100/total
  print "Critere BNF2 : chaque coupure doit etre <= 5 s"
}' "$1"
