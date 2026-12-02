# README : Bloc D, Scaling manuel (`scale.sh`)
 
**Projet 9 : Équilibrage de charge et haute disponibilité des services réseau**
 
Responsable : membre D : maram saidani. Ce document explique, étape par étape, comment créer l'environnement de test, utiliser `scale.sh` et exécuter les tests C4 et C5.
 
## 1. Contenu du dossier `scale/`
 
| Fichier | Rôle |
| --- | --- |
| `scale.sh` | Ajoute (`add`) ou retire (`remove`) un serveur web à chaud |
| `test_C4.sh` | Scénario C4 : ajout de web4 sous charge (300 requêtes) |
| `test_C5.sh` | Scénario C5 : retrait de web4 sous charge, avec 6 connexions lentes |
| `docker-compose.yml`, `haproxy.cfg`, `nginx-health.conf` | Environnement de test de D (HAProxy + 2 Nginx) |
| `monitoring/targets/web.json` | Fichier de cibles Prometheus modifié par `scale.sh` |
| `resultats/` | CSV bruts (`C4_V1_n.csv`, `C5_V1_n.csv`) et journaux des runs |
 
## 2. Prérequis
 
| Élément | Détail |
| --- | --- |
| Système | Windows 10/11 avec PowerShell |
| VirtualBox | Version 7.x installée |
| Vagrant | Installé (vagrantup.com), Windows redémarré ensuite |
| Mémoire | 4 Go alloués à la VM recommandés (2 Go minimum, juste suffisant) |
| Réseau | Connexion Internet au premier lancement (images Docker, paquets) |
 
## 3. Étape 1 : créer la machine virtuelle
 
Dans PowerShell, on crée le dossier et le fichier `Vagrantfile` :
 
```powershell
mkdir C:\projetD
cd C:\projetD
notepad Vagrantfile
dir
```
 
Notepad demande de créer le fichier : on répond **Oui**. On colle le contenu ci-dessous, on enregistre, puis on vérifie avec `dir` que le fichier s'appelle `Vagrantfile` et non `Vagrantfile.txt` (sinon : `ren Vagrantfile.txt Vagrantfile`).
 
```ruby
Vagrant.configure("2") do |config|
  config.vm.box = "ubuntu/jammy64"
  config.vm.provider "virtualbox" do |vb|
    vb.memory = 4096
    vb.cpus = 2
  end
  config.vm.provision "shell", inline: <<-SHELL
    apt-get update
    apt-get install -y git curl jq socat docker.io docker-compose-v2 unzip bc
    usermod -aG docker vagrant
  SHELL
end
```
 
On lance la VM et on entre dedans (le premier démarrage télécharge Ubuntu et installe Docker, git, curl, jq, socat, unzip et bc ; on compte 10 minutes ou plus selon la connexion) :
 
```powershell
vagrant up
vagrant ssh
```
 
On vérifie Docker dans la VM :
 
```bash
docker run --rm hello-world
```
 
| Action (PowerShell, dossier `C:\projetD`) | Commande |
| --- | --- |
| Entrer dans la VM | `vagrant ssh` |
| Sortir de la VM | `exit` |
| Éteindre la VM | `vagrant halt` |
| Rallumer la VM | `vagrant up` |
| Supprimer la VM (efface tout ce qu'elle contient) | `vagrant destroy` : à ne taper qu'en dernier recours |
 
## 4. Étape 2 : l'environnement de test du bloc D
 
Cet environnement jetable (un HAProxy et deux Nginx) permet de développer et de mesurer `scale.sh` sans dépendre des autres blocs. On crée le dossier de travail puis les trois fichiers :
 
```bash
mkdir -p ~/scale-test
cd ~/scale-test
 
cat > nginx-health.conf <<'EOF'
server {
    listen 80;
    location /health { return 200 "OK\n"; }
    location / { return 200 "Serveur: $hostname\n"; }
}
EOF
 
cat > haproxy.cfg <<'EOF'
global
    stats socket ipv4@0.0.0.0:9999 level admin
 
defaults
    mode http
    timeout connect 3s
    timeout client 30s
    timeout server 30s
    option httpchk GET /health
 
frontend fe
    bind *:80
    default_backend be
 
backend be
    balance roundrobin
    # BEGIN-SERVERS
    server web1 10.0.3.21:80 check inter 2s fall 3 rise 2
    server web2 10.0.3.22:80 check inter 2s fall 3 rise 2
    # END-SERVERS
EOF
 
cat > docker-compose.yml <<'EOF'
services:
  lb:
    image: haproxy:2.8
    container_name: lb_test
    volumes:
      - ./haproxy.cfg:/usr/local/etc/haproxy/haproxy.cfg
    ports:
      - "8080:80"
      - "9999:9999"
    networks:
      net_web:
        ipv4_address: 10.0.3.11
  web1:
    image: nginx:alpine
    container_name: web1
    volumes:
      - ./nginx-health.conf:/etc/nginx/conf.d/default.conf:ro
    networks:
      net_web:
        ipv4_address: 10.0.3.21
  web2:
    image: nginx:alpine
    container_name: web2
    volumes:
      - ./nginx-health.conf:/etc/nginx/conf.d/default.conf:ro
    networks:
      net_web:
        ipv4_address: 10.0.3.22
 
networks:
  net_web:
    name: net_web_test
    ipam:
      config:
        - subnet: 10.0.3.0/24
EOF
```
 
On lance l'environnement :
 
```bash
docker compose up -d
docker ps
```
 
**Résultat attendu :** trois conteneurs `lb_test`, `web1`, `web2` en état `Up`.
 
On teste la répartition et le socket d'administration :
 
```bash
for i in 1 2 3 4; do curl -s localhost:8080; done
echo "show servers state" | socat - TCP:localhost:9999
echo "set server be/web1 state drain" | socat - TCP:localhost:9999
for i in 1 2 3 4; do curl -s localhost:8080; done
echo "set server be/web1 state ready" | socat - TCP:localhost:9999
for i in 1 2 3 4; do curl -s localhost:8080; done
```
 
| Commande | Résultat attendu |
| --- | --- |
| boucle `curl` (1re) | Deux identifiants de serveurs qui alternent |
| `show servers state` | Une ligne web1 et une ligne web2 |
| `set server be/web1 state drain` puis boucle | Les 4 réponses viennent du même serveur (web2) |
| `set server be/web1 state ready` puis boucle | L'alternance entre les deux serveurs revient |
 
## 5. Étape 3 : créer `scale.sh`
 
Dans `~/scale-test`, on crée d'abord le fichier de cibles Prometheus :
 
```bash
mkdir -p monitoring/targets
 
cat > monitoring/targets/web.json <<'EOF'
[
  {"targets": ["10.0.3.21:9113", "10.0.3.22:9113"], "labels": {"job": "nginx"}}
]
EOF
 
jq . monitoring/targets/web.json
```
 
> **Important :** on colle le script en 5 petits blocs, un à la fois. Un seul gros collage est parfois tronqué par le terminal et produit un fichier cassé. Après le dernier bloc, on vérifie la syntaxe avec la commande de la fin.
 
**Bloc 1 : variables et début de `add` (crée le fichier) :**
 
```bash
cat > scale.sh <<'EOF'
#!/bin/bash
# scale.sh - Usage : ./scale.sh add web4  |  ./scale.sh remove web4
NETWORK="net_web_test"
CONFIG="./haproxy.cfg"
LB_CONTAINER="lb_test"
LB_CONF_IN_CONTAINER="/usr/local/etc/haproxy/haproxy.cfg"
NGINX_CONF="$(pwd)/nginx-health.conf"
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
EOF
```
 
**Bloc 2 : vérifications, création du conteneur, contrôle de `/health` :**
 
```bash
cat >> scale.sh <<'EOF'
  if [ "$LAST" -lt "$POOL_MIN" ] || [ "$LAST" -gt "$POOL_MAX" ]; then
    echo "ERREUR : $IP hors du pool"; exit 1
  fi
  if docker ps -a --format '{{.Names}}' | grep -qx "$NAME"; then
    echo "ERREUR : $NAME existe deja"; exit 1
  fi
  echo "Creation de $NAME sur $IP..."
  docker run -d --name "$NAME" --network "$NETWORK" --ip "$IP" \
    -v "$NGINX_CONF":/etc/nginx/conf.d/default.conf:ro nginx:alpine >/dev/null
  echo "Attente de /health..."
  OK=0
  for i in $(seq 1 10); do
    if curl -sf "http://$IP/health" >/dev/null 2>&1; then OK=1; break; fi
    sleep 1
  done
  if [ "$OK" -ne 1 ]; then
    echo "ERREUR : $NAME ne repond pas, annulation"
    docker rm -f "$NAME" >/dev/null; exit 1
  fi
EOF
```
 
**Bloc 3 : modification de la configuration, validation, rollback, rechargement :**
 
```bash
cat >> scale.sh <<'EOF'
  cp "$CONFIG" "$CONFIG.bak"
  sed "/# END-SERVERS/i\    server $NAME $IP:80 check inter 2s fall 3 rise 2" "$CONFIG.bak" > "$CONFIG.new"
  cat "$CONFIG.new" > "$CONFIG"; rm "$CONFIG.new"
  if ! docker exec "$LB_CONTAINER" haproxy -c -f "$LB_CONF_IN_CONTAINER" >/dev/null 2>&1; then
    echo "ERREUR : config invalide, rollback"
    cat "$CONFIG.bak" > "$CONFIG"
    docker rm -f "$NAME" >/dev/null; exit 1
  fi
  docker kill -s USR2 "$LB_CONTAINER" >/dev/null
  target_add "$IP"
  echo "OK : $NAME ajoute ($IP)"
}
EOF
```
 
**Bloc 4 : fonction `remove` :**
 
```bash
cat >> scale.sh <<'EOF'
 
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
  docker rm -f "$NAME" >/dev/null
  echo "OK : $NAME retire"
}
EOF
```
 
**Bloc 5 : cibles Prometheus et point d'entrée :**
 
```bash
cat >> scale.sh <<'EOF'
 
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
EOF
 
chmod +x scale.sh
```
 
Vérification de la syntaxe :
 
```bash
bash -n scale.sh && echo "FICHIER OK"
```
 
**Résultat attendu :** `FICHIER OK`.
 
## 6. Utilisation de `scale.sh`
 
Syntaxe : `./scale.sh add webN` ou `./scale.sh remove webN`, avec N entre 4 et 10 (adresses `10.0.3.24` à `10.0.3.30`). Exemple complet :
 
```bash
./scale.sh add web4
sleep 6
for i in 1 2 3 4 5 6; do curl -s localhost:8080; done
./scale.sh remove web4
```
 
### Ce que fait `add`
 
- Vérifie le nom (`webN`), l'adresse (dans le pool `.24` à `.30`) et que le nom n'existe pas.
- Crée le conteneur Nginx sur l'adresse calculée et attend que `/health` réponde (10 essais).
- Sauvegarde `haproxy.cfg`, insère la ligne `server` avant `# END-SERVERS`, valide avec `haproxy -c` et restaure la sauvegarde si la configuration est invalide.
- Recharge HAProxy en douceur (signal `USR2`) et ajoute la cible `adresse:9113` dans `web.json`.
### Ce que fait `remove`
 
- Refuse si moins de 2 autres serveurs sont UP.
- Passe le serveur en DRAIN, puis attend 0 session (60 s au maximum, lecture de `show stat`).
- Passe en MAINT, retire la ligne `server`, valide, recharge, retire la cible Prometheus et supprime le conteneur.
### Messages d'erreur
 
Les cas « conteneur qui ne répond pas » (annulation et suppression) et « configuration invalide » (rollback) sont aussi présents dans le code.
 
## 7. Étape 4 : les tests C4 et C5
 
**C4** prouve que l'ajout d'un serveur ne coupe aucune requête. **C5** prouve que le retrait attend la fin des connexions en cours. Chaque scénario est exécuté 3 fois et écrit un CSV (`horodatage,code,serveur`).
 
### Créer `test_C4.sh`
 
```bash
cat > test_C4.sh <<'EOF'
#!/bin/bash
# Usage : ./test_C4.sh NUMERO_RUN   (ex : ./test_C4.sh 1)
RUN="${1:-1}"
OUT="C4_V1_${RUN}.csv"
echo "horodatage,code,serveur" > "$OUT"
./scale.sh remove web4 >/dev/null 2>&1
( for i in $(seq 1 300); do
    R=$(curl -s -m 2 -w ' %{http_code}' localhost:8080)
    echo "$(date +%s.%N),${R##* },$(echo ${R% *} | awk '{print $2}')" >> "$OUT"
    sleep 0.1
  done ) &
sleep 5
echo "Ajout de web4..."
echo "T_ADD $(date +%s.%N)" >> "$OUT.t"; ./scale.sh add web4; echo "T_FIN $(date +%s.%N)" >> "$OUT.t"
wait
OK=$(grep -c ',200,' "$OUT")
echo "Requetes OK : $OK / 300"
echo "Serveurs vus :"; cut -d, -f3 "$OUT" | sort | uniq -c
EOF
 
chmod +x test_C4.sh
bash -n test_C4.sh && echo "FICHIER OK"
```
 
### Créer `test_C5.sh` (en 2 blocs)
 
```bash
cat > test_C5.sh <<'EOF'
#!/bin/bash
# Usage : ./test_C5.sh NUMERO_RUN
RUN="${1:-1}"
OUT="C5_V1_${RUN}.csv"
N=300
echo "horodatage,code,serveur" > "$OUT"
./scale.sh remove web4 >/dev/null 2>&1
./scale.sh add web4 >/dev/null 2>&1
sleep 6
rm -f slow_${RUN}_*.rc
for i in 1 2 3 4 5 6; do
  ( (sleep 25; echo x) | curl -s -m 40 -T - http://localhost:8080/ >/dev/null; echo $? > slow_${RUN}_$i.rc ) &
done
( for i in $(seq 1 $N); do
    R=$(curl -s -m 2 -w ' %{http_code}' localhost:8080)
    echo "$(date +%s.%N),${R##* },$(echo ${R% *} | awk '{print $2}')" >> "$OUT"
    sleep 0.1
  done ) &
sleep 2
EOF
```
 
```bash
cat >> test_C5.sh <<'EOF'
echo "Sessions web4 avant retrait : $(echo 'show stat' | socat - TCP:127.0.0.1:9999 | awk -F, '$1=="be" && $2=="web4" {print $5}')"
echo "Retrait de web4..."
T0=$(date +%s.%N)
./scale.sh remove web4
T1=$(date +%s.%N)
echo "Duree de vidange : $(echo "$T1 - $T0" | bc) s"
wait
echo "Erreurs requetes normales : $(awk -F, 'NR>1 && $2!=200 {e++} END{print e+0}' "$OUT") / $N"
echo "Connexions lentes en echec : $(cat slow_${RUN}_*.rc | grep -vc '^0$') / 6"
EOF
 
chmod +x test_C5.sh
bash -n test_C5.sh && echo "FICHIER OK"
grep -c "slow_" test_C5.sh
```
 
**Résultat attendu :** `FICHIER OK`.
 
### Lancer un run (toujours en arrière-plan)
 
```bash
rm -f C4_V1_*.csv C4_V1_*.csv.t c4_run*.log
./test_C4.sh 1 > c4_run1.log 2>&1 &
```
 
Le prompt revient tout de suite. On attend environ 60 secondes **sans rien taper**, puis on lit le résultat :
 
```bash
cat c4_run1.log
cat C4_V1_1.csv.t
```
 
**Résultat attendu :** `Requetes OK : 300 / 300`, 3 serveurs dans la liste, et deux lignes `T_ADD` et `T_FIN`. On lance ensuite le run 2 (`./test_C4.sh 2 > c4_run2.log 2>&1 &`), puis le run 3, **un par un**.
 
Pour C5, même principe (environ 45 secondes par run) :
 
```bash
rm -f C5_V1_*.csv c5_run*.log slow_*.rc
./test_C5.sh 1 > c5_run1.log 2>&1 &
cat c5_run1.log
```
 
**Résultat attendu :** Sessions web4 avant retrait supérieur ou égal à 1, une durée de vidange d'environ 20 à 30 s, `Erreurs requetes normales : 0 / 300` et `Connexions lentes en echec : 0 / 6`. On relance les runs 2 et 3 de la même façon (sans le `rm`).
 
### Calculer les résultats
 
```bash
grep "Requetes OK" c4_run*.log
 
for r in 1 2 3; do
  f=C4_V1_$r.csv
  W4=$(cut -d, -f3 $f | sort | uniq -c | sort -n | awk 'NR==2{print $2}')
  TADD=$(awk '/T_ADD/{print $2}' $f.t)
  TFIN=$(awk '/T_FIN/{print $2}' $f.t)
  PREM=$(awk -F, -v w="$W4" '$3==w {print $1; exit}' $f)
  echo "run $r : add=$(echo "$TFIN - $TADD" | bc) s, delai integration=$(echo "$PREM - $TADD" | bc) s"
done
 
cat c5_run1.log c5_run2.log c5_run3.log
 
grep "Duree de vidange" c5_run*.log | awk '{v=$(NF-1); s+=v; q+=v*v; n++} END{m=s/n; printf "moyenne=%.2f s ecart-type=%.2f s\n", m, sqrt((q-n*m*m)/(n-1))}'
```
 
Le délai d'intégration est le temps entre `T_ADD` (début de `add`) et la première réponse de web4. Sa résolution est d'environ 0,1 s, car une requête part toutes les 0,1 s.
 
## 8. Résultats obtenus
 
### C4 : ajout de web4 sous charge
 
| Run | Erreurs | Durée de `add` | Délai d'intégration |
| --- | --- | --- | --- |
| 1 | 0 / 300 | 1,66 s | 2,06 s |
| 2 | 0 / 300 | 1,73 s | 2,04 s |
| 3 | 0 / 300 | 1,68 s | 2,02 s |
| **Moyenne ± écart-type** | 0 | 1,69 ± 0,03 s | 2,04 ± 0,02 s |
 
### C5 : retrait de web4 sous charge
 
| Run | Sessions de web4 avant retrait | Erreurs | Connexions lentes coupées | Durée de vidange |
| --- | --- | --- | --- | --- |
| 1 | 1 | 0 / 300 | 0 / 6 | 23,86 s |
| 2 | 1 | 0 / 300 | 0 / 6 | 31,96 s |
| 3 | 2 | 0 / 300 | 0 / 6 | 23,85 s |
| **Moyenne ± écart-type** | | 0 | 0 | 26,56 ± 4,68 s |
 
## 9. Démonstration pour la vidéo
 
La vidéo d'installation prévoit `scale.sh add web4` puis `remove web4`.
 
### Fenêtre B : la charge (à laisser tourner pendant toute la démo)
 
```bash
while true; do R=$(curl -s -m 2 -w ' HTTP %{http_code}' localhost:8080 | tr '\n' ' '); echo "$(date +%T) $R"; sleep 0.3; done
```
 
On voit en direct que les requêtes continuent d'être servies pendant l'ajout et le retrait : rien ne se coupe.
 
### Fenêtre A : les commandes à filmer
 
**Scène 1 : l'état de départ (10 s)**
 
```bash
docker ps
tail -5 haproxy.cfg
```
 
On voit `lb_test`, `web1`, `web2`, et les deux lignes `server` entre les marqueurs. Dans la fenêtre B, deux identifiants alternent.
 
**Scène 2 : ajout de web4 sous charge (20 s)**
 
```bash
./scale.sh add web4
```
 
On voit `Creation de web4...`, `Attente de /health...`, `OK : web4 ajoute`. Dans la fenêtre B, un troisième identifiant apparaît environ 2 s plus tard, sans aucun code autre que 200.
 
```bash
tail -5 haproxy.cfg
jq -c '.[0].targets' monitoring/targets/web.json
```
 
On voit la ligne `server web4` et la cible `10.0.3.24:9113`.
 
**Scène 3 : retrait de web4 avec des connexions en cours (45 s environ)**
 
```bash
for i in 1 2 3 4 5 6; do ( (sleep 25; echo x) | curl -s -m 40 -T - http://localhost:8080/ >/dev/null ) & done
sleep 2
echo "show stat" | socat - TCP:127.0.0.1:9999 | awk -F, '$1=="be" {print $2, "sessions:", $5}'
time ./scale.sh remove web4
```
 
**Scène 4 : les protections du script (15 s)**
 
```bash
./scale.sh add serveur4
./scale.sh add web50
./scale.sh remove web1
```
 
On voit les refus : nom invalide, adresse hors du pool, retrait refusé avec seulement 1 autre serveur UP.
 
**Scène 5 : les résultats mesurés (15 s)**
 
```bash
grep "Requetes OK" c4_run*.log
grep "Duree de vidange" c5_run*.log
```
 
On voit 300/300 pour chaque run C4, et les durées de vidange de C5.
 
