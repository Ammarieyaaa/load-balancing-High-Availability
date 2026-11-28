#!/bin/bash
# Affiche quel répartiteur porte actuellement la VIP
for c in lb1 lb2; do
  if docker exec $c ip -4 addr 2>/dev/null | grep -q "10.0.2.10/"; then echo "$c porte la VIP 10.0.2.10"; fi
done
