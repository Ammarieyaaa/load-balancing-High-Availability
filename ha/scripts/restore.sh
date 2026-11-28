#!/bin/bash
# Remet tout en marche (P4 : retour des serveurs, et retour de LB1)
for c in lb1 lb2 web1 web2 web3; do
  if [ "$(docker inspect -f '{{.State.Running}}' $c 2>/dev/null)" != "true" ]; then
    echo "$(date +%T.%N) -> demarrage de $c"
    docker start $c
  fi
done
# Si LB1 tourne mais HAProxy a ete tue, on le relance
docker exec lb1 sh -c 'pidof haproxy >/dev/null || haproxy -f /usr/local/etc/haproxy/haproxy.cfg -D' 2>/dev/null
echo "restauration terminee"
