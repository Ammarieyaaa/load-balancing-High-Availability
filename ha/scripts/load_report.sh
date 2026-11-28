#!/bin/bash
# Bilan de la charge : total, erreurs (code != 200), lentes (> 0,9 s), temps max. À lancer après la fin de la charge.
docker exec client1 sh -c 'cat /tmp/load_*.log' | awk '{n++; if ($1!=200) e++; if ($2>0.9) s++; if ($2>m) m=$2}
  END {printf "requetes=%d  erreurs=%d  lentes(>0.9s)=%d  temps_max=%.2f s\n", n, e, s, m}'
