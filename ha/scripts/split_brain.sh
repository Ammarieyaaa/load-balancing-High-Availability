#!/bin/bash
# Simule la coupure du lien LB1 <-> LB2 en bloquant le protocole VRRP (112) des deux côtés.
#   ./split_brain.sh start   -> coupe
#   ./split_brain.sh stop    -> rétablit
case "$1" in
  start) for c in lb1 lb2; do docker exec $c iptables -A INPUT -p 112 -j DROP; done
         echo "Lien coupe. Verifier avec ./vip.sh : les deux LB doivent porter la VIP" ;;
  stop)  for c in lb1 lb2; do docker exec $c iptables -D INPUT -p 112 -j DROP; done
         echo "Lien retabli." ;;
  *) echo "usage: $0 start|stop" ;;
esac
