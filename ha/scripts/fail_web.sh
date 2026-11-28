#!/bin/bash
# Panne P1/P3 : arrête un serveur web. Usage : ./fail_web.sh [web2]
S=${1:-web2}
echo "$(date +%T.%N) -> arret de $S"
docker stop "$S"
