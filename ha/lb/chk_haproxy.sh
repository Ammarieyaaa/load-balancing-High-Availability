#!/bin/sh
# Retourne 0 si HAProxy tourne, 1 sinon (utilisé par Keepalived)
pidof haproxy > /dev/null
