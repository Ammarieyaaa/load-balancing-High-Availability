#!/bin/bash
# scale.sh - Usage : ./scale.sh add web4
NETWORK="net_web"
CONFIG="$HOME/lb-temp/haproxy.cfg"
LB_CONTAINER="lb1"
LB_CONF_IN_CONTAINER="/usr/local/etc/haproxy/haproxy.cfg"
SSH_KEY="$HOME/load-balancing-High-Availability-main/infra/ssh/id_ed25519.pub"
IP_PREFIX="10.0.3"
POOL_MIN=24
POOL_MAX=30

add() {
  NAME="$1"
  if [[ ! "$NAME" =~ ^web([0-9]+)$ ]]; then
    echo "ERREUR : le nom doit etre de la forme webN"; exit 1
  fi
  N="${BASH_REMATCH[1]}"
  LAST=$((20 + N))
  IP="$IP_PREFIX.$LAST"
  if [ "$LAST" -lt "$POOL_MIN" ] || [ "$LAST" -gt "$POOL_MAX" ]; then
    echo "ERREUR : $IP hors du pool"; exit 1
  fi
  if docker ps -a --format '{{.Names}}' | grep -qx "$NAME"; then
    echo "ERREUR : $NAME existe deja"; exit 1
  fi
  echo "Creation de $NAME sur $IP..."
  docker run -d --name "$NAME" --hostname "$NAME" --network "$NETWORK" --ip "$IP" \
    -e SERVER_NAME="$NAME" -e DOWNLOAD_RATE=512k \
    -v "$SSH_KEY":/run/keys/authorized_keys:ro \
    --health-cmd "wget -q -O /dev/null http://127.0.0.1/health" --health-interval 5s \
    p9/web:1.0 >/dev/null
  docker run -d --name "$NAME-exporter" --network "container:$NAME" \
    nginx/nginx-prometheus-exporter:1.3.0 \
    --nginx.scrape-uri=http://127.0.0.1:8080/nginx_status >/dev/null
  echo "Attente de /health..."
  OK=0
  for i in $(seq 1 10); do
    if docker exec "$NAME" wget -q -O /dev/null http://127.0.0.1/health 2>/dev/null; then OK=1; break; fi
    sleep 1
  done
  if [ "$OK" -ne 1 ]; then
    echo "ERREUR : $NAME ne repond pas, annulation"
    docker rm -f "$NAME" "$NAME-exporter" >/dev/null 2>&1; exit 1
  fi
  cp "$CONFIG" "$CONFIG.bak"
  sed "/# END-SERVERS/i\    server $NAME $IP:80 check inter 2s fall 3 rise 2" "$CONFIG.bak" > "$CONFIG.new"
  cat "$CONFIG.new" > "$CONFIG"; rm "$CONFIG.new"
  if ! docker exec "$LB_CONTAINER" haproxy -c -f "$LB_CONF_IN_CONTAINER" >/dev/null 2>&1; then
    echo "ERREUR : config invalide, rollback"
    cat "$CONFIG.bak" > "$CONFIG"
    docker rm -f "$NAME" "$NAME-exporter" >/dev/null 2>&1; exit 1
  fi
  docker kill -s USR2 "$LB_CONTAINER" >/dev/null
  target_add "$IP"
  echo "OK : $NAME ajoute ($IP)"
}

remove() {
  NAME="$1"
  SOCK="127.0.0.1:9999"
  if ! docker ps --format '{{.Names}}' | grep -qx "$NAME"; then
    echo "ERREUR : $NAME n'existe pas"; exit 1
  fi
  UP=$(echo "show servers state be" | socat - TCP:$SOCK | awk -v n="$NAME" 'NR>2 && $4!=n && $6==2 {c++} END{print c+0}')
  if [ "$UP" -lt 2 ]; then
    echo "REFUSE : seulement $UP autre(s) serveur(s) UP (minimum 2)"; exit 1
  fi
  echo "DRAIN de $NAME..."
  echo "set server be/$NAME state drain" | socat - TCP:$SOCK >/dev/null
  for i in $(seq 1 60); do
    CUR=$(echo "show stat" | socat - TCP:$SOCK | awk -F, -v n="$NAME" '$1=="be" && $2==n {print $5}')
    [ "${CUR:-0}" -eq 0 ] && break
    sleep 1
  done
  echo "MAINT de $NAME..."
  echo "set server be/$NAME state maint" | socat - TCP:$SOCK >/dev/null
  cp "$CONFIG" "$CONFIG.bak"
  grep -v "server $NAME " "$CONFIG.bak" > "$CONFIG.new"
  cat "$CONFIG.new" > "$CONFIG"; rm "$CONFIG.new"
  if ! docker exec "$LB_CONTAINER" haproxy -c -f "$LB_CONF_IN_CONTAINER" >/dev/null 2>&1; then
    echo "ERREUR : config invalide, rollback"
    cat "$CONFIG.bak" > "$CONFIG"; exit 1
  fi
  docker kill -s USR2 "$LB_CONTAINER" >/dev/null
  target_remove "$(docker inspect -f '{{range .NetworkSettings.Networks}}{{.IPAddress}}{{end}}' "$NAME" 2>/dev/null || true)"
  docker rm -f "$NAME" "$NAME-exporter" >/dev/null 2>&1
  echo "OK : $NAME retire"
}


TARGETS_FILE="./monitoring/targets/web.json"

target_add() {
  [ -f "$TARGETS_FILE" ] || return 0
  jq --arg t "$1:9113" '.[0].targets += [$t] | .[0].targets |= unique' "$TARGETS_FILE" > "$TARGETS_FILE.new" \
    && cat "$TARGETS_FILE.new" > "$TARGETS_FILE"; rm -f "$TARGETS_FILE.new"
}

target_remove() {
  [ -f "$TARGETS_FILE" ] || return 0
  jq --arg t "$1:9113" '.[0].targets -= [$t]' "$TARGETS_FILE" > "$TARGETS_FILE.new" \
    && cat "$TARGETS_FILE.new" > "$TARGETS_FILE"; rm -f "$TARGETS_FILE.new"
}

case "$1" in
  add) add "$2" ;;
  remove) remove "$2" ;;
  *) echo "Usage : $0 add|remove webN"; exit 1 ;;
esac
