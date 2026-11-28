# Bloc C : haute disponibilité et tests de panne

**Responsable : membre C**

Ce bloc fournit les deux répartiteurs `lb1` et `lb2` (HAProxy + Keepalived dans le même conteneur), qui se partagent l'adresse virtuelle **VIP 10.0.2.10** : `lb1` la porte, `lb2` la reprend en moins de 5 s s'il tombe (BNF2). Il contient aussi les scripts de panne et de mesure, et les résultats des tests (P1 à P4, split-brain).

La configuration de HAProxy est celle du bloc B (voir `lb/membre-B-load-balancing/`). `ha/haproxy.cfg` en est une **copie d'intégration** (voir [section 3](#3-haproxy-copie-dintégration)).

---

## 1. Contenu du dossier

```
ha/
├── docker-compose.yml       lb1 et lb2 (réseaux net_lb et net_web de A, en external)
├── haproxy.cfg              configuration HAProxy utilisée par lb1 et lb2
├── .env.example             modèle des mots de passe (copier en .env, jamais commité)
├── lb/
│   ├── Dockerfile           image HAProxy 2.8 + Keepalived + outils (tcpdump, iptables...)
│   ├── entrypoint.sh        démarre HAProxy puis Keepalived
│   ├── keepalived.conf.tpl  modèle de configuration Keepalived (rempli au démarrage)
│   └── chk_haproxy.sh       contrôle « HAProxy tourne-t-il ? » utilisé par Keepalived
├── scripts/                 pannes, mesures, charge, analyse (voir section 5)
├── results/                 CSV des mesures (<scénario>_<version>_<essai>.csv)
├── captures/                captures réseau légères
└── RESULTATS.md             tableaux détaillés des mesures
```

## 2. Mise en route

Prérequis : le socle du bloc A (voir le README principal).

```bash
cp ha/.env.example ha/.env      # puis éditer ha/.env : AUTH_PASS (8 caractères max) et STATS_PASS
bash infra/deploy.sh v1         # déploie le socle puis lance ha/docker-compose.yml
cd ha/scripts && ./vip.sh       # doit afficher : lb1 porte la VIP 10.0.2.10
for i in 1 2 3 4 5 6; do docker exec client1 curl -s -m 3 http://10.0.2.10/whoami; done
```

On doit voir `web1 web2 web3` en alternance (round robin à poids égaux). Sans `ha/.env`, Docker Compose s'arrête avec le message « AUTH_PASS manquant ». Les mots de passe ne sont jamais dans Git.

Sur Docker Engine (Linux ou WSL), si le test `curl` ci-dessus ne répond pas, voir le [dépannage](#8-dépannage).

## 3. HAProxy : copie d'intégration

`ha/haproxy.cfg` reprend le fichier du bloc B avec les changements nécessaires à l'environnement intégré. À reporter dans le fichier de B :

| Paramètre | Valeur | Raison |
|---|---|---|
| `bind *:80` | au lieu de `:8080` | le pare-feu n'autorise que `VIP:80` |
| `option httpchk GET /health` | sans `/` final | le serveur web ne répond que sur `/health` exact |
| serveurs `10.0.3.21` à `.23` | adresses fixes | un nom DNS ne se résout pas quand le conteneur est arrêté |
| pas de `weight` | poids égaux | round robin équilibré (les poids restent dans `strategies/weighted.cfg`) |
| `timeout connect 1s`, `timeout check 1s`, `fastinter 1s` | | détection d'un serveur en panne ≤ 10 s (BNF2) ; avec 5 s de `timeout connect`, la détection mesurée était de 12,5 s |
| `retries 2`, `option redispatch` | | une requête échouée est renvoyée vers un autre serveur |
| `stats auth "admin:${STATS_PASS}"` | mot de passe en variable | aucun mot de passe dans Git |
| `http-request use-service prometheus-exporter if { path /metrics }` | | métriques pour Prometheus (bloc E) |

## 4. Keepalived

Le modèle `lb/keepalived.conf.tpl` est rempli au démarrage par `entrypoint.sh` (variables `STATE`, `PRIORITY`, `MY_IP`, `PEER_IP`, `AUTH_PASS`, interface détectée automatiquement).

| Paramètre | lb1 | lb2 | Effet |
|---|---|---|---|
| `state` | MASTER | BACKUP | rôle au démarrage |
| `priority` | 101 | 100 | la plus haute garde la VIP |
| `advert_int` | 1 s | 1 s | une annonce VRRP par seconde |
| `virtual_ipaddress` | 10.0.2.10/24 | 10.0.2.10/24 | VIP partagée |
| `unicast_src_ip` / `unicast_peer` | 10.0.2.11 / .12 | 10.0.2.12 / .11 | annonces en unicast (plus fiable entre conteneurs) |
| `vrrp_script chk_haproxy` | toutes les **1 s**, poids −20 | idem | si HAProxy s'arrête, la priorité de lb1 passe à 81 et lb2 reprend la VIP |
| `authentication` | mot de passe `AUTH_PASS` | idem | voir les limites (section 7) |

**Délai de bascule en cas d'arrêt de lb1** : lb2 attend 3 × 1 s + (256 − 100)/256 × 1 s = **3,61 s** après la dernière annonce reçue. La capture Wireshark confirme cet écart (3,610 s).

Choix pour les tests : `docker kill lb1` simule un plantage immédiat ; `docker stop lb1` met environ 10 s à arrêter réellement Keepalived (délai de Docker).

## 5. Scripts (dossier `scripts/`)

À lancer depuis `ha/scripts/`, après avoir vérifié `./vip.sh` (lb1) et, sous Docker Engine, `bridge-nf-call-iptables = 0`.

| Script | Rôle |
|---|---|
| `vip.sh` | indique quel répartiteur porte la VIP |
| `fail_lb.sh [kill\|haproxy]` | panne de lb1 : arrêt, plantage immédiat (`kill`) ou arrêt de HAProxy seul (`haproxy`) |
| `fail_web.sh [web2]` | arrête un serveur web |
| `restore.sh` | relance tout ce qui est arrêté (lb1, lb2, web1 à web3) |
| `measure.sh <csv>` | une requête toutes les ~0,1 s depuis `client1` vers la VIP, résultat en CSV |
| `analyze.sh <csv>` | durée de chaque coupure et requêtes perdues |
| `latency.sh <csv>` | latence moyenne, p95, max |
| `watch_web.sh [web2]` | état d'un serveur vu par HAProxy, avec l'heure de chaque changement |
| `load.sh [n] [durée]`, `load_report.sh` | charge de `n` workers, puis bilan (requêtes, erreurs, lentes > 0,9 s, temps max) |
| `split_brain.sh start\|stop` | coupe / rétablit le protocole VRRP entre lb1 et lb2 |

### Exemple : panne de lb1 (P2)

```bash
# onglet 1
./measure.sh ../results/P2kill_int_1.csv
# onglet 2, ~10 s plus tard
./fail_lb.sh kill ; sleep 8 ; ./vip.sh      # doit afficher lb2
./restore.sh ; sleep 8 ; ./vip.sh           # doit afficher lb1
# onglet 1 : Ctrl+C, puis
./analyze.sh ../results/P2kill_int_1.csv
```

### Autres scénarios

| Scénario | Commande de panne | Mesure |
|---|---|---|
| P2 : HAProxy tué, machine allumée | `./fail_lb.sh haproxy` | `measure.sh` + `analyze.sh` |
| P1 / P4 : un serveur tombe puis revient | `./fail_web.sh web2` puis `./restore.sh` | `watch_web.sh` pour les heures de DOWN et UP |
| P3 : panne sous charge | `./load.sh 10 70`, puis `./fail_web.sh web2` | `./load_report.sh` après la charge |
| Split-brain | `./split_brain.sh start` puis `stop` | `./vip.sh` : les deux répartiteurs portent la VIP |

Chaque mesure est répétée au moins 3 fois ; utiliser un nom de fichier différent à chaque essai.

Capture VRRP (Wireshark) :
```bash
docker exec -it lb2 tcpdump -i any -n -U ip proto 112 -w /captures/vrrp_P2.pcap
```
Ne pas commiter les `.pcap` (ils contiennent le mot de passe VRRP en clair) : les ranger sur le Drive.

## 6. Résultats mesurés (environnement intégré)

Mesures depuis `client1`, à travers le pare-feu. Détails, kit isolé et explications dans [RESULTATS.md](RESULTATS.md).

| Scénario | Essais | Résultat (moyenne ± écart-type) | Pire cas | Exigence |
|---|---|---|---|---|
| Plantage de lb1 (`kill`) | 3 | coupure **3,33 ± 0,37 s** | 3,59 s | reprise de la VIP ≤ 5 s |
| HAProxy tué sur lb1, contrôle `interval 1` | 6 | coupure **4,15 ± 0,45 s** | 4,71 s | reprise de la VIP ≤ 5 s |
| web2 arrêté (P1) | 3 | détection **6,37 ± 0,72 s** | 7,19 s | détection ≤ 10 s |
| web2 relancé (P4) | 3 | réintégration **2,47 ± 0,52 s** | 3,06 s | |
| web2 arrêté sous charge (P3) | 3 | **0 erreur** sur ~136 500 requêtes ; détection 6,17 ± 1,02 s ; 54 ± 12 requêtes lentes (≈ 1 s) | 6,85 s | service disponible |

Avec `interval 2` pour `chk_haproxy`, 1 essai sur 3 dépassait 5 s (5,22 s) : le contrôle a donc été ramené à 1 s. La marge du pire cas reste faible (0,29 s), et `measure.sh` ajoute jusqu'à ~1 s d'imprécision.

## 7. Limites

- **Split-brain** : si le lien entre lb1 et lb2 est coupé alors que les deux fonctionnent, les deux portent la VIP. Ici le service reste disponible (0 erreur) car le service est sans état ; avec un service à état, ce serait dangereux. Pas de correction prévue ; pistes : second lien de heartbeat, fencing.
- **Panne simultanée de lb1 et lb2** : service coupé, hors périmètre.
- **Authentification VRRP** (`auth_type PASS`) : le mot de passe circule en clair dans les annonces ; elle protège contre une interférence accidentelle, pas contre un attaquant présent sur le réseau. Le réseau `net_lb` doit rester privé.
- **Mesures** : réalisées sur un seul hôte Docker, avec `measure.sh` (timeout 0,4 s, `docker exec`) ; l'imprécision est de l'ordre de la seconde.

## 8. Dépannage

| Symptôme | Cause probable | Solution |
|---|---|---|
| `curl` vers la VIP sans réponse depuis `client1`, mais `vip.sh` affiche lb1 | Docker Engine (Linux/WSL) : des règles DROP de la table raw perdent les réponses entre réseaux | `sudo sysctl -w net.bridge.bridge-nf-call-iptables=0` (à refaire après un redémarrage de WSL) |
| « AUTH_PASS manquant » ou « STATS_PASS manquant » | `ha/.env` absent | `cp ha/.env.example ha/.env` puis choisir les mots de passe |
| `Permission denied` sur un script | droit d'exécution perdu | `chmod +x ha/scripts/*.sh ha/lb/*.sh` |
| `vip.sh` n'affiche rien | Keepalived n'a pas posé la VIP | `docker logs lb1`, vérifier `cap_add: NET_ADMIN` |
| `watch_web.sh` affiche `web2 : ?` | mot de passe `/stats` absent ou faux | vérifier `STATS_PASS` dans `ha/.env` |
| `deploy.sh` : « image p9/web:1.0 already exists » | constructions en parallèle sur Docker 29 | construire les services un par un (voir le README principal) |
