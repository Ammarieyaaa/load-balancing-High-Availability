#!/bin/bash
# Panne P2.
#   ./fail_lb.sh            -> docker stop lb1 (Keepalived met ~10 s à s'arrêter réellement)
#   ./fail_lb.sh kill       -> docker kill lb1 (panne immédiate, comme un plantage)
#   ./fail_lb.sh haproxy    -> tue seulement HAProxy sur LB1 (machine allumée)
echo "$(date +%T.%N) -> panne de LB1 (${1:-stop})"
case "$1" in
  haproxy) docker exec lb1 pkill haproxy ;;
  kill)    docker kill lb1 ;;
  *)       docker stop lb1 ;;
esac
