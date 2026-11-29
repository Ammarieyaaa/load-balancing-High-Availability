#!/bin/bash
# scale.sh - Usage : ./scale.sh add web4 | ./scale.sh remove web4
# Version integree : lb1 et lb2 (bloc C) lisent le meme fichier ha/haproxy.cfg.
REPO="${REPO:-$HOME/load-balancing-High-Availability-main}"
NETWORK="${NETWORK:-net_web}"
CONFIG="${CONFIG:-$REPO/ha/haproxy.cfg}"
LBS="${LBS:-lb1 lb2}"
BACKEND="${BACKEND:-web_servers}"
LB_CONF_IN_CONTAINER="/usr/local/etc/haproxy/haproxy.cfg"
SSH_KEY="${SSH_KEY:-$REPO/infra/ssh/id_ed25519.pub}"
TARGETS_FILE="${TARGETS_FILE:-./monitoring/targets/web.json}"
IP_PREFIX="10.0.3"
POOL_MIN=24
POOL_MAX=30
BAK="/tmp/scale_haproxy.cfg.bak"
NEW="/tmp/scale_haproxy.cfg.new"

# --- Repartiteurs -----------------------------------------------------------
# Commande sur le socket d'administration (127.0.0.1:9999 DANS le conteneur)
lb_cmd() {  # $1 = conteneur, $2 = commande
  docker exec "$1" bash -c 'exec 3<>/dev/tcp/127.0.0.1/9999; echo "$1" >&3; cat <&3' _ "$2" 2>/dev/null
}

# Premier repartiteur qui repond
lb_first() {
  for lb in $LBS; do
    if [ -n "$(lb_cmd "$lb" "show info")" ]; then echo "$lb"; return; fi
  done
}

# Recharge HAProxy dans chaque repartiteur demarre (HAProxy n'est pas en mode master-worker)
lb_reload() {
  for lb in $LBS; do
    docker ps --format '{{.Names}}' | grep -qx "$lb" || continue
    docker exec "$lb" sh -c 'haproxy -f /usr/local/etc/haproxy/haproxy.cfg -D -sf $(pidof haproxy)' >/dev/null 2>&1 \
      || echo "AVERTISSEMENT : rechargement de $lb en echec"
  done
}

# --- Prometheus -------------------------------------------------------------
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

# --- add --------------------------------------------------------------------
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
  FIRST=$(lb_first)
  if [ -z "$FIRST" ]; then
    echo "ERREUR : aucun repartiteur ($LBS) ne repond"; exit 1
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

  cp "$CONFIG" "$BAK"
  sed "/# END-SERVERS/i\    server $NAME $IP:80 check" "$BAK" > "$NEW"
  cat "$NEW" > "$CONFIG"; rm -f "$NEW"
  if ! docker exec "$FIRST" haproxy -c -f "$LB_CONF_IN_CONTAINER" >/dev/null 2>&1; then
    echo "ERREUR : config invalide, rollback"
    cat "$BAK" > "$CONFIG"
    docker rm -f "$NAME" "$NAME-exporter" >/dev/null 2>&1; exit 1
  fi
  lb_reload
  target_add "$IP"
  echo "OK : $NAME ajoute ($IP)"
}

# --- remove -----------------------------------------------------------------
remove() {
  NAME="$1"
  if ! docker ps --format '{{.Names}}' | grep -qx "$NAME"; then
    echo "ERREUR : $NAME n'existe pas"; exit 1
  fi
  FIRST=$(lb_first)
  if [ -z "$FIRST" ]; then
    echo "ERREUR : aucun repartiteur ($LBS) ne repond"; exit 1
  fi
  UP=$(lb_cmd "$FIRST" "show servers state $BACKEND" | awk -v n="$NAME" 'NR>2 && $4!=n && $6==2 {c++} END{print c+0}')
  if [ "$UP" -lt 2 ]; then
    echo "REFUSE : seulement $UP autre(s) serveur(s) UP (minimum 2)"; exit 1
  fi

  echo "DRAIN de $NAME..."
  for lb in $LBS; do
    lb_cmd "$lb" "set server $BACKEND/$NAME state drain" >/dev/null
  done
  for i in $(seq 1 60); do
    TOTAL=0
    for lb in $LBS; do
      CUR=$(lb_cmd "$lb" "show stat" | awk -F, -v b="$BACKEND" -v n="$NAME" '$1==b && $2==n {print $5}')
      TOTAL=$((TOTAL + ${CUR:-0}))
    done
    [ "$TOTAL" -eq 0 ] && break
    sleep 1
  done

  echo "MAINT de $NAME..."
  for lb in $LBS; do
    lb_cmd "$lb" "set server $BACKEND/$NAME state maint" >/dev/null
  done

  cp "$CONFIG" "$BAK"
  grep -v "server $NAME " "$BAK" > "$NEW"
  cat "$NEW" > "$CONFIG"; rm -f "$NEW"
  if ! docker exec "$FIRST" haproxy -c -f "$LB_CONF_IN_CONTAINER" >/dev/null 2>&1; then
    echo "ERREUR : config invalide, rollback"
    cat "$BAK" > "$CONFIG"; exit 1
  fi
  lb_reload
  target_remove "$(docker inspect -f '{{range .NetworkSettings.Networks}}{{.IPAddress}}{{end}}' "$NAME" 2>/dev/null || true)"
  docker rm -f "$NAME" "$NAME-exporter" >/dev/null 2>&1
  echo "OK : $NAME retire"
}

case "$1" in
  add) add "$2" ;;
  remove) remove "$2" ;;
  *) echo "Usage : $0 add|remove webN"; exit 1 ;;
esac
