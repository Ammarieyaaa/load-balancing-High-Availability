<div align="center">

# Projet 9 : Équilibrage de charge et haute disponibilité des services réseau

**Supprimer le point unique de défaillance d'un service web avec HAProxy, Keepalived/VRRP, Nginx et Docker, puis le prouver par la mesure.**

![Docker](https://img.shields.io/badge/Docker-29.x-2496ED?logo=docker&logoColor=white)
![Nginx](https://img.shields.io/badge/Nginx-1.27-009639?logo=nginx&logoColor=white)
![HAProxy](https://img.shields.io/badge/HAProxy-load%20balancer-106DA9)
![Keepalived](https://img.shields.io/badge/Keepalived-VRRP-orange)
![Prometheus](https://img.shields.io/badge/Prometheus-supervision-E6522C?logo=prometheus&logoColor=white)
![Grafana](https://img.shields.io/badge/Grafana-tableaux%20de%20bord-F46800?logo=grafana&logoColor=white)
![Tests](https://img.shields.io/badge/tests%20socle-33%2F33%20OK-brightgreen)

GL3 · Projet 9 

</div>

---

## Sommaire

1. [Le problème et notre solution](#1-le-problème-et-notre-solution)
2. [Architecture](#2-architecture)
3. [Plan d'adressage et ports](#3-plan-dadressage-et-ports)
4. [Démarrage rapide](#4-démarrage-rapide)
5. [Installation pas à pas](#5-installation-pas-à-pas)
6. [Déployer V0 puis V1](#6-déployer-v0-puis-v1)
7. [Vérifier que tout fonctionne](#7-vérifier-que-tout-fonctionne)
8. [Le service web](#8-le-service-web)
9. [Sécurité réseau](#9-sécurité-réseau)
10. [Routage entre zones : netagent](#10-routage-entre-zones--netagent)
11. [Contrat d'interface et intégration des blocs](#11-contrat-dinterface-et-intégration-des-blocs)
12. [Résultats mesurés](#12-résultats-mesurés)
13. [Référence des commandes](#13-référence-des-commandes)
14. [Dépannage](#14-dépannage)
15. [Structure du dépôt](#15-structure-du-dépôt)
16. [Équipe et répartition](#16-équipe-et-répartition)

> **Rapports du projet**
> - [Rendu de conception](docs/rapports/rendu-conception.pdf) : besoins, architecture, configurations prévues et plan de validation.
> - [Rapport final](docs/rapports/rapport-final.pdf) : réalisation, mesures et résultats comparatifs V0/V1 (25 pages).

---

## 1. Le problème et notre solution

**Le problème.** Un service web publié sur **un seul serveur** est un *point unique de défaillance* (SPOF) : si ce serveur tombe en panne, plante ou doit être mis à jour, le service s'arrête pour tout le monde. Sa capacité est aussi limitée à celle d'une seule machine.

**Notre solution.** Nous comparons deux architectures, construites uniquement avec des logiciels libres et entièrement conteneurisées :

| | **V0 : référence** | **V1 : solution** |
| --- | --- | --- |
| Serveurs web | 1 (web1) | 3 (web1 à web3), extensible jusqu'à 10 avec `scale.sh` |
| Accès client | direct à `10.0.3.21` | uniquement par la **VIP `10.0.2.10`** |
| Répartiteur | aucun | 2 HAProxy (lb1 actif, lb2 en secours) |
| Basculement | aucun | Keepalived/VRRP : la VIP passe sur lb2 si lb1 tombe |
| Contrôle de santé | aucun | `GET /health` toutes les 2 s ; serveur retiré après 3 échecs |
| Supervision | Prometheus + Grafana | Prometheus + Grafana |
| SPOF | **oui** (web1) | **non** pour les serveurs et le répartiteur |

L'objectif est de démontrer, chiffres à l'appui, que V1 offre un meilleur débit, une meilleure disponibilité et un basculement rapide en cas de panne.

---

## 2. Architecture

L'environnement est découpé en **4 zones réseau isolées**. Chaque zone est un réseau Docker distinct. Les zones ne communiquent **que** par le pare-feu `fw`, qui refuse tout par défaut.

```mermaid
flowchart TB
    subgraph CL["Zone clients · net_clients · 10.0.1.0/24"]
        C1["client1<br/>10.0.1.21"]
        C2["client2<br/>10.0.1.22"]
    end

    FW{{"fw : pare-feu et routeur<br/>.254 dans chaque zone<br/>politique DROP par défaut"}}

    subgraph LBZ["Zone répartiteurs · net_lb · 10.0.2.0/24"]
        VIP(["VIP 10.0.2.10"])
        LB1["lb1 · 10.0.2.11<br/>HAProxy + Keepalived<br/>MASTER, priorité 101"]
        LB2["lb2 · 10.0.2.12<br/>HAProxy + Keepalived<br/>BACKUP, priorité 100"]
    end

    subgraph WEBZ["Zone serveurs web · net_web · 10.0.3.0/24"]
        W1["web1 · 10.0.3.21<br/>nginx :80 · sshd :22<br/>exporter :9113"]
        W2["web2 · 10.0.3.22"]
        W3["web3 · 10.0.3.23"]
        W4["web4 à web10<br/>10.0.3.24 à .30<br/>ajoutés par scale.sh"]
    end

    subgraph SUP["Zone supervision · net_sup · 10.0.4.0/24"]
        P["prometheus · 10.0.4.31"]
        G["grafana · 10.0.4.32"]
        A["admin · 10.0.4.40<br/>poste SSH"]
    end

    C1 & C2 -->|"HTTP :80"| FW
    FW -->|"vers la VIP uniquement"| VIP
    VIP -.- LB1
    VIP -.- LB2
    LB1 <-->|VRRP| LB2
    LB1 & LB2 -->|"requêtes et /health<br/>(patte directe dans net_web)"| W1 & W2 & W3 & W4
    P -->|":8404 et :9113"| FW
    A -->|"SSH :22 par clé"| FW
    G --> P
```

**Les trois idées clés :**

1. **Les clients ne connaissent que la VIP.** En V1, le pare-feu bloque l'accès direct aux serveurs web. Tout le trafic passe donc par le répartiteur, et les mesures de V1 reflètent bien l'architecture répartie.
2. **Les répartiteurs ont deux pattes.** lb1 et lb2 sont à la fois dans `net_lb` (côté clients) et dans `net_web` (côté serveurs). Les requêtes et les contrôles de santé vers les serveurs ne traversent pas le pare-feu.
3. **Le routage est automatique.** Docker ne permet pas de donner des routes statiques à un conteneur. Le conteneur `netagent` les installe tout seul à chaque démarrage (voir [section 10](#10-routage-entre-zones--netagent)).

En **V0**, seuls `client1`, `fw`, `web1` et son exporter, `admin` et `netagent` sont déployés, et le pare-feu autorise `client1 → 10.0.3.21:80` en direct.

Une version texte du schéma, imprimable, est dans [docs/schema-reseau.md](docs/schema-reseau.md).

---

## 3. Plan d'adressage et ports

### Adresses

| Zone | Réseau Docker | Sous-réseau | Adresses fixes |
| ---- | ------------- | ----------- | -------------- |
| Clients | `net_clients` | `10.0.1.0/24` | client1 `.21` · client2 `.22` |
| Répartiteurs | `net_lb` | `10.0.2.0/24` | **VIP `.10`** · lb1 `.11` · lb2 `.12` |
| Serveurs web | `net_web` | `10.0.3.0/24` | patte web de lb1 `.11` et de lb2 `.12` · **web N = `.(20+N)`** : web1 `.21`, web2 `.22`, web3 `.23` · pool `scale.sh` : `.24` à `.30` |
| Supervision | `net_sup` | `10.0.4.0/24` | prometheus `.31` · grafana `.32` · admin `.40` |

**Adresses réservées dans chaque zone :**

| Adresse | Rôle | Pourquoi c'est important |
| ------- | ---- | ------------------------ |
| `.1` | passerelle Docker (l'hôte) | **ne jamais l'utiliser comme VIP**. C'est pour cela que la VIP est en `10.0.2.10` et non en `10.0.2.1`. |
| `.254` | pare-feu `fw` | passage obligé entre zones |
| `.128` à `.253` | plage d'attribution automatique de Docker | un conteneur sans adresse explicite ne peut jamais prendre la VIP ni l'adresse d'un serveur |

### Ports

| Port | Service | Où |
| ---- | ------- | -- |
| 80 | HTTP | VIP, lb1, lb2, serveurs web |
| 22 | SSH (clé uniquement) | serveurs web (sshd inclus dans l'image) ; le pare-feu autorise aussi la zone lb si B ou C y installent sshd |
| 8404 | statistiques HAProxy (`/stats`) | lb1, lb2 |
| 9113 | exporter Prometheus Nginx | chaque serveur web |
| 9090 | Prometheus | 10.0.4.31 |
| 3000 | Grafana | 10.0.4.32 |
| 5201 | iperf3 (campagne C3) | serveurs web |

### Noms des conteneurs

`fw`, `netagent`, `web1`…`web10`, `web1-exporter`…`web10-exporter`, `client1`, `client2`, `admin`, `lb1`, `lb2`, `prometheus`, `grafana`.

---

## 4. Démarrage rapide

Si Docker est déjà installé :

```bash
git clone https://github.com/Ammarieyaaa/load-balancing-High-Availability.git
cd load-balancing-High-Availability

cp ha/.env.example ha/.env              # puis éditer AUTH_PASS (8 caractères max) et STATS_PASS
bash infra/deploy.sh v1                 # déploie tout (environ 10 s une fois les images construites)
bash infra/scripts/test_infra.sh v1     # 33 vérifications automatiques
docker exec client1 curl -s http://10.0.2.10/whoami    # passe par la VIP (nécessite lb/ et ha/)

bash infra/destroy.sh                   # supprime tout
```

---

## 5. Installation pas à pas

### 5.1 Prérequis

| Élément | Version testée | Remarque |
| ------- | -------------- | -------- |
| Système | Windows 11 + WSL 2 | Linux pris en charge ; macOS non testé |
| Docker Engine | 29.9.3 | inclus dans Docker Desktop |
| Docker Compose | v2 (5.7.0) | commande `docker compose`, **avec un espace** |
| Bash | Git Bash (Windows) ou bash (Linux) | tous les scripts sont en bash |
| Git | 2.x | pour cloner le dépôt |
| Internet | au premier lancement | téléchargement des images de base |

### 5.2 Installer Docker sous Windows 10/11

1. Ouvrir **PowerShell en administrateur** et activer WSL 2 :
   ```powershell
   wsl --install
   ```
   Redémarrer le PC.
2. Télécharger et installer **Docker Desktop** : <https://docs.docker.com/desktop/setup/install/windows-install/>. Pendant l'installation, cocher **« Use WSL 2 based engine »**.
3. Installer **Git for Windows**, qui fournit Git Bash : <https://git-scm.com/download/win>. Garder les options par défaut.
4. Lancer Docker Desktop et attendre que la barre du bas affiche **« Engine running »**.
5. Ouvrir **Git Bash**. Toutes les commandes de ce README se tapent dans Git Bash.

### 5.3 Installer Docker sous Linux (Ubuntu ou Debian)

```bash
curl -fsSL https://get.docker.com | sudo sh
sudo usermod -aG docker $USER
# se déconnecter puis se reconnecter pour que le groupe docker soit pris en compte
```

### 5.4 Vérifier l'installation

```bash
docker version            # doit afficher une section "Server"
docker compose version    # doit afficher "Docker Compose version v2..." ou plus
docker run --rm hello-world
```

Si `docker version` n'affiche pas de section *Server*, Docker Desktop n'est pas lancé.

### 5.5 Récupérer le projet

```bash
git clone https://github.com/Ammarieyaaa/load-balancing-High-Availability.git
cd load-balancing-High-Availability
```

> **Windows :** ne pas modifier les fichiers `.sh` avec un éditeur qui les convertit en fins de ligne Windows (CRLF). Le fichier `.gitattributes` force les fins de ligne Unix au clonage.

---

## 6. Déployer V0 puis V1

Toutes les commandes se lancent **depuis la racine du dépôt**.

### 6.1 V0 : l'architecture de référence (avec SPOF)

```bash
bash infra/deploy.sh v0
```

Le script exécute 6 étapes et affiche `OK` pour chacune :

| Étape | Ce qui se passe |
| ----- | --------------- |
| 1/6 Prérequis | vérifie que `docker` et `docker compose` répondent |
| 2/6 Images | construit `p9/web`, `p9/client`, `p9/fw`, `p9/netagent` **une par une** (les construire en parallèle peut échouer), puis télécharge l'exporter. Compter 2 à 3 min au premier lancement, quelques secondes ensuite grâce au cache |
| 3/6 Clés SSH | génère la paire de clés Ed25519 de l'administrateur dans `infra/ssh/`, si elle n'existe pas encore |
| 4/6 Socle | crée les 4 réseaux, démarre `fw`, `netagent`, `web1`, `web1-exporter`, `client1`, `admin`, puis passe le pare-feu en mode `v0` |
| 5/6 Blocs | non utilisé en V0 |
| 6/6 Santé | attend que `web1` soit `healthy` (30 s au maximum) |

Test manuel, le client accède **directement** au serveur :

```bash
docker exec client1 curl -s http://10.0.3.21/whoami
# web1
```

### 6.2 V1 : la solution

Le bloc `ha/` (lb1 et lb2) lit ses mots de passe dans un fichier `ha/.env`, qui n'est pas dans Git. Il faut le créer une fois :

```bash
cp ha/.env.example ha/.env
# éditer ha/.env :
#   AUTH_PASS  = mot de passe VRRP partagé par lb1 et lb2 (8 caractères au maximum)
#   STATS_PASS = mot de passe de la page /stats de HAProxy (utilisateur admin)
```

Sans ce fichier, `deploy.sh` s'arrête avec le message `ha/.env manquant`. Ensuite :

```bash
bash infra/deploy.sh v1
```

On peut lancer V1 directement, ou passer de V0 à V1 sans rien détruire. Le script ajoute web2, web3, leurs exporters et client2, passe le pare-feu en mode `v1`, puis lance automatiquement les blocs des autres membres s'ils existent :

```
lb/docker-compose.yml          (bloc B : HAProxy)
ha/docker-compose.yml          (bloc C : Keepalived)
monitoring/docker-compose.yml  (bloc E : Prometheus, Grafana)
```

Ce qui change pour le client en V1 :

```bash
docker exec client1 curl -s -m 3 http://10.0.3.21/health
# (rien, délai dépassé) : l'accès direct est bloqué par le pare-feu

docker exec client1 curl -s http://10.0.2.10/whoami
# web1, puis web2, puis web3... : passe par la VIP
```

### 6.3 Revenir à V0, détruire

```bash
bash infra/deploy.sh v0        # retire web2, web3 et client2, et remet le pare-feu en mode v0
bash infra/destroy.sh          # supprime tous les conteneurs et réseaux (images et clés conservées)
bash infra/destroy.sh --all    # supprime aussi les images p9/* et les clés SSH
```

`destroy.sh` arrête aussi les blocs `lb/`, `ha/`, `monitoring/` et les serveurs `web4` à `web10` créés par `scale.sh`.

---

## 7. Vérifier que tout fonctionne

```bash
bash infra/scripts/test_infra.sh v0     # 19 vérifications
bash infra/scripts/test_infra.sh v1     # 33 vérifications (34 si lb1 tourne)
```

Chaque ligne affiche `[OK]` ou `[ECHEC]` avec la valeur attendue et la valeur obtenue. Les résultats sont aussi écrits dans `infra/results/test_infra_<version>.csv`.

| Catégorie | Ce qui est vérifié |
| --------- | ------------------ |
| Réseaux | les 4 sous-réseaux et l'adresse de chaque serveur web |
| Service web | `/health` = 200, `/whoami` = nom du serveur, en-tête `X-Server`, fichier C5 de 20 971 520 octets |
| Supervision | l'exporter répond sur `:9113` avec `nginx_up 1` ; `/nginx_status` n'est **pas** joignable depuis le réseau |
| Routage | client1 et web1 ont bien leurs routes via le pare-feu |
| Filtrage V0 | client1 joint web1 en direct |
| Filtrage V1 | client1 **ne peut pas** joindre web1 ni client2 joindre web2 ; client1 joint la VIP (si lb1 tourne) |
| SSH | client1 ne peut pas ouvrir de session SSH ; admin se connecte par clé ; mot de passe et root refusés |

---

## 8. Le service web

Image `p9/web:1.0`, construite à partir de `nginx:1.27-alpine` ([infra/web/](infra/web/)).

| URL | Réponse | Utilisée par |
| --- | ------- | ------------ |
| `/` | page HTML avec le nom et l'IP du serveur | démonstration dans le navigateur ou avec curl |
| `/health` | `200 OK` (texte), non journalisée | contrôles de santé HAProxy (B), `scale.sh` (D) |
| `/whoami` | nom du serveur, par exemple `web2` | boucles curl de répartition et de disponibilité (B, C, D) |
| `/download/big.bin` | fichier de 20 Mo, débit limité à 512 ko/s (environ 40 s) | scénario C5 : vidange d'un serveur pendant un téléchargement (D) |
| `127.0.0.1:8080/nginx_status` | `stub_status` Nginx, **local uniquement** | exporter (E) |
| `<ip>:9113/metrics` | métriques Prometheus | Prometheus (E) |

Toutes les réponses portent l'en-tête **`X-Server: webN`**. Pour compter la répartition :

```bash
for i in $(seq 30); do docker exec client1 curl -s http://10.0.2.10/whoami; done | sort | uniq -c
```

**Variables d'environnement du conteneur :**

| Variable | Défaut | Effet |
| -------- | ------ | ----- |
| `SERVER_NAME` | nom d'hôte | nom affiché par `/`, `/whoami` et `X-Server` |
| `DOWNLOAD_RATE` | `512k` | débit de `/download/` (syntaxe Nginx `limit_rate`) |

L'exporter (`nginx/nginx-prometheus-exporter:1.3.0`) est un conteneur séparé qui **partage la pile réseau** de son serveur. Il lit `/nginx_status` en local et répond à la même adresse IP que le serveur, sur le port 9113.

---

## 9. Sécurité réseau

### 9.1 Pare-feu entre zones

Le conteneur `fw` ([infra/fw/rules.sh](infra/fw/rules.sh)) applique un filtrage iptables **à états** : politique `DROP` par défaut, réponses (`ESTABLISHED,RELATED`) acceptées, paquets `INVALID` rejetés. Seuls les flux suivants sont autorisés :

| Source | Destination | Port | Mode | Pourquoi |
| ------ | ----------- | ---- | ---- | -------- |
| clients `10.0.1.0/24` | web1 `10.0.3.21` | TCP 80 | **V0** | accès direct de référence |
| clients `10.0.1.0/24` | VIP `10.0.2.10` | TCP 80 | **V1** | seul point d'entrée du service |
| clients `10.0.1.0/24` | zone web `10.0.3.0/24` | TCP 5201 | V0 et V1 | iperf3 (campagne C3) ; se désactive avec `ALLOW_IPERF=0` |
| prometheus `10.0.4.31` | zone lb `10.0.2.0/24` | TCP 8404 | V0 et V1 | statistiques HAProxy |
| prometheus `10.0.4.31` | zone web `10.0.3.0/24` | TCP 9113 | V0 et V1 | exporters Nginx |
| admin `10.0.4.40` | zones lb et web | TCP 22 | V0 et V1 | administration SSH |
| toutes | toutes | ICMP echo | V0 et V1 | diagnostic (`ping`) |
| *tout le reste* | | | | **refusé** |

```bash
docker exec fw iptables -L FORWARD -v -n    # règles et compteurs de paquets
docker exec fw /fw/rules.sh v1              # changer de mode sans redéployer
```

### 9.2 SSH par clé uniquement (BNF5)

Configuration de `sshd` ([infra/web/sshd_config](infra/web/sshd_config)) :

- `PasswordAuthentication no` et `KbdInteractiveAuthentication no` : pas de mot de passe ;
- `PermitRootLogin no` : root interdit ;
- `AllowUsers admin` : un seul compte autorisé ;
- `MaxAuthTries 3`, `LoginGraceTime 20` ;
- `AllowTcpForwarding no`, `X11Forwarding no`.

La paire de clés Ed25519 est générée automatiquement au premier `deploy.sh` dans `infra/ssh/`, qui est **exclu de Git**. La clé publique est montée dans chaque serveur web ; la clé privée seulement dans le conteneur `admin`. Chaque serveur génère ses propres clés d'hôte au démarrage.

```bash
docker exec -it admin ssh admin@10.0.3.21        # connexion interactive à web1
docker exec admin ssh admin@10.0.3.22 hostname   # commande à distance -> web2
```

### 9.3 Autres mesures

- `/nginx_status` n'écoute que sur `127.0.0.1`.
- **Aucun port n'est publié sur l'hôte** : le service n'est joignable que depuis les réseaux du laboratoire.
- Images basées sur Alpine, toutes les versions sont figées.
- Aucun secret dans Git : `.gitignore` exclut les clés, `.env`, les images exportées et les résultats locaux.

### 9.4 Limites assumées

| Limite | Explication | Perspective |
| ------ | ----------- | ----------- |
| `netagent` est privilégié | il accède au socket Docker pour installer les routes | en production : routeur dédié ou routes distribuées par DHCP |
| `fw` est un SPOF pour le trafic entre zones | sa panne coupe l'accès des clients à la VIP (pas le trafic LB → serveurs) | doubler le pare-feu avec VRRP |
| Trafic en HTTP clair | pas de TLS | terminaison TLS sur HAProxy |
| Filtrage par adresse IP | une usurpation d'IP au sein d'une même zone n'est pas traitée | filtrage de niveau 2 |

---

## 10. Routage entre zones : netagent

**Le problème.** Un conteneur Docker n'a qu'une route par défaut, vers l'hôte, et Docker isole les réseaux entre eux. Sans routes statiques, `client1` ne peut pas atteindre `10.0.2.10` en passant par le pare-feu.

**La solution.** `netagent` ([infra/netagent/netagent.sh](infra/netagent/netagent.sh)) écoute les événements Docker. Dès qu'un conteneur démarre ou se connecte à un réseau, il ajoute dans ce conteneur une route vers chacune des **autres** zones, via le `.254` de la zone du conteneur. Exemples :

| Conteneur | Zones attachées | Routes ajoutées |
| --------- | --------------- | --------------- |
| client1 | 10.0.1 | `10.0.2.0/24`, `10.0.3.0/24`, `10.0.4.0/24` via `10.0.1.254` |
| web1 | 10.0.3 | `10.0.1.0/24`, `10.0.2.0/24`, `10.0.4.0/24` via `10.0.3.254` |
| lb1 | 10.0.2 et 10.0.3 | `10.0.1.0/24`, `10.0.4.0/24` via `10.0.2.254` |
| prometheus | 10.0.4 | `10.0.1.0/24`, `10.0.2.0/24`, `10.0.3.0/24` via `10.0.4.254` |

Un balayage complet toutes les 15 s sert de filet de sécurité.

**Exporters.** Un exporter partage la pile réseau de son serveur. Quand le serveur redémarre (panne P1 ou P4 de C), sa pile réseau est recréée et l'exporter resterait attaché à l'ancienne, devenue vide : Prometheus ne verrait plus jamais ce serveur. `netagent` détecte ce cas et relance l'exporter automatiquement (testé : `nginx_up 1` de nouveau après `docker stop web2 && docker start web2`).

**Conséquence pour l'équipe : aucune configuration de route à faire.** Un `docker restart lb1` (pannes de C) ou un `scale.sh add web4` (D) récupère ses routes automatiquement.

```bash
docker logs netagent
# [netagent] 14:30:11 lb1 : 10.0.1.0/24 via 10.0.2.254
# [netagent] 14:30:11 lb1 : 10.0.4.0/24 via 10.0.2.254
```

---

## 11. Contrat d'interface et intégration des blocs

Le contrat a été figé le jour 1 pour que chaque bloc soit développé indépendamment. L'intégration consiste ensuite à assembler les blocs.

| Règle | Valeur |
| ----- | ------ |
| VIP | `10.0.2.10` (jamais `10.0.2.1`, qui est la passerelle Docker) |
| LB | lb1 `10.0.2.11` / `10.0.3.11`, lb2 `10.0.2.12` / `10.0.3.12` |
| Serveurs web | web N = `10.0.3.(20+N)` ; pool de `scale.sh` : `.24` à `.30` |
| Supervision | prometheus `10.0.4.31`, grafana `10.0.4.32` |
| D ↔ B | dans `haproxy.cfg`, la liste des serveurs est entre les lignes `# BEGIN-SERVERS` et `# END-SERVERS` |
| D ↔ E | les cibles Prometheus sont dans un fichier unique (`monitoring/targets/web.json`) que `scale.sh` modifie |
| Tous | résultats bruts en CSV nommés `<scenario>_<version>_<run>.csv`, colonnes communes `horodatage,requetes,erreurs,latence` |

### 11.1 Brancher son bloc sur les réseaux (B, C, E)

Les réseaux appartiennent au bloc A. Dans votre `docker-compose.yml`, déclarez-les en **`external: true`** et utilisez les adresses du contrat :

```yaml
# lb/docker-compose.yml (exemple pour B et C)
networks:
  net_lb:  { external: true }
  net_web: { external: true }

services:
  lb1:
    image: ...                 # votre image HAProxy + Keepalived
    container_name: lb1
    cap_add: [NET_ADMIN, NET_RAW]   # Keepalived : poser la VIP et émettre VRRP
    networks:
      net_lb:  { ipv4_address: 10.0.2.11, interface_name: eth0 }
      net_web: { ipv4_address: 10.0.3.11, interface_name: eth1 }
  lb2:
    image: ...
    container_name: lb2
    cap_add: [NET_ADMIN, NET_RAW]
    networks:
      net_lb:  { ipv4_address: 10.0.2.12, interface_name: eth0 }
      net_web: { ipv4_address: 10.0.3.12, interface_name: eth1 }
```

```yaml
# monitoring/docker-compose.yml (exemple pour E)
networks:
  net_sup: { external: true }

services:
  prometheus:
    image: prom/prometheus
    container_name: prometheus
    networks:
      net_sup: { ipv4_address: 10.0.4.31 }
  grafana:
    image: grafana/grafana
    container_name: grafana
    networks:
      net_sup: { ipv4_address: 10.0.4.32 }
```

Les fichiers placés à ces emplacements sont lancés par `deploy.sh v1` et arrêtés par `destroy.sh`. Pour développer seul, lancez d'abord `bash infra/deploy.sh v1`, puis `docker compose -f lb/docker-compose.yml up -d`.

Cibles Prometheus à utiliser : `10.0.3.21:9113`, `10.0.3.22:9113`, `10.0.3.23:9113`, `10.0.2.11:8404`, `10.0.2.12:8404`.

### 11.2 Créer un serveur web (pour `scale.sh`, bloc D)

Commande testée pour `web4`. Remplacer `4` par N et `.24` par `.(20+N)` :

```bash
docker run -d --name web4 --hostname web4 \
  --network net_web --ip 10.0.3.24 \
  -e SERVER_NAME=web4 \
  -v "$PWD/infra/ssh/id_ed25519.pub:/run/keys/authorized_keys:ro" \
  --health-cmd "wget -q -O /dev/null http://127.0.0.1/health" --health-interval 5s \
  p9/web:1.0

docker run -d --name web4-exporter --network container:web4 \
  nginx/nginx-prometheus-exporter:1.3.0 \
  --nginx.scrape-uri=http://127.0.0.1:8080/nginx_status
```

Sous Git Bash : ajouter `export MSYS_NO_PATHCONV=1` en tête du script et remplacer `$PWD` par `$(pwd -W)`. Les routes de `web4` sont installées automatiquement par `netagent`.

Retrait : `docker rm -f web4 web4-exporter`, après la vidange côté HAProxy.

### 11.3 Bloc C : haute disponibilité (lb1, lb2) et tests de panne

Le bloc C fournit les deux répartiteurs `lb1` et `lb2` (HAProxy + Keepalived dans le même conteneur, définis dans `ha/docker-compose.yml`), qui se partagent la **VIP 10.0.2.10** : `lb1` la porte, `lb2` la reprend en moins de 5 s s'il tombe (BNF2). Il contient aussi les scripts de panne et de mesure, et les résultats des tests (P1 à P4, split-brain). `lb1` et `lb2` ne sont définis que dans `ha/docker-compose.yml` ; la configuration de HAProxy est celle du bloc B (`lb/membre-B-load-balancing/`). Les tableaux détaillés des mesures sont dans [ha/RESULTATS.md](ha/RESULTATS.md).

#### Contenu du dossier `ha/`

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
├── scripts/                 pannes, mesures, charge, analyse (voir plus bas)
├── results/                 CSV des mesures (<scénario>_<version>_<essai>.csv)
├── captures/                captures réseau légères
└── RESULTATS.md             tableaux détaillés des mesures
```

#### Mise en route

Prérequis : le socle du bloc A.

```bash
cp ha/.env.example ha/.env      # puis éditer ha/.env : AUTH_PASS (8 caractères max) et STATS_PASS
bash infra/deploy.sh v1         # déploie le socle puis lance ha/docker-compose.yml
cd ha/scripts && ./vip.sh       # doit afficher : lb1 porte la VIP 10.0.2.10
for i in 1 2 3 4 5 6; do docker exec client1 curl -s -m 3 http://10.0.2.10/whoami; done
```

On doit voir `web1 web2 web3` en alternance (round robin à poids égaux). Sans `ha/.env`, le déploiement s'arrête avec un message explicite. Sur Docker Engine (Linux ou WSL), si le test `curl` ci-dessus ne répond pas, voir la [section 14](#14-dépannage).

#### HAProxy : copie d'intégration

`ha/haproxy.cfg` est la configuration HAProxy utilisée par `lb1` et `lb2`. Elle reprend celle du bloc B avec les paramètres suivants, nécessaires à l'environnement intégré, qui doivent rester identiques dans le fichier de B :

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

#### Keepalived

Le modèle `lb/keepalived.conf.tpl` est rempli au démarrage par `entrypoint.sh` (variables `STATE`, `PRIORITY`, `MY_IP`, `PEER_IP`, `AUTH_PASS`, interface détectée automatiquement).

| Paramètre | lb1 | lb2 | Effet |
|---|---|---|---|
| `state` | MASTER | BACKUP | rôle au démarrage |
| `priority` | 101 | 100 | la plus haute garde la VIP |
| `advert_int` | 1 s | 1 s | une annonce VRRP par seconde |
| `virtual_ipaddress` | 10.0.2.10/24 | 10.0.2.10/24 | VIP partagée |
| `unicast_src_ip` / `unicast_peer` | 10.0.2.11 / .12 | 10.0.2.12 / .11 | annonces en unicast (plus fiable entre conteneurs) |
| `vrrp_script chk_haproxy` | toutes les **1 s**, poids −20 | idem | si HAProxy s'arrête, la priorité de lb1 passe à 81 et lb2 reprend la VIP |
| `authentication` | mot de passe `AUTH_PASS` | idem | voir les limites ci-dessous |

**Délai de bascule en cas d'arrêt de lb1** : lb2 attend 3 × 1 s + (256 − 100)/256 × 1 s = **3,61 s** après la dernière annonce reçue. La capture Wireshark confirme cet écart (3,610 s).

Choix pour les tests : `docker kill lb1` simule un plantage immédiat ; `docker stop lb1` met environ 10 s à arrêter réellement Keepalived (délai de Docker).

#### Scripts de panne et de mesure (`ha/scripts/`)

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

Exemple, panne de lb1 (P2) :

```bash
# onglet 1
./measure.sh ../results/P2kill_int_1.csv
# onglet 2, ~10 s plus tard
./fail_lb.sh kill ; sleep 8 ; ./vip.sh      # doit afficher lb2
./restore.sh ; sleep 8 ; ./vip.sh           # doit afficher lb1
# onglet 1 : Ctrl+C, puis
./analyze.sh ../results/P2kill_int_1.csv
```

Autres scénarios :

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

#### Résultats mesurés du bloc C (environnement intégré)

Mesures depuis `client1`, à travers le pare-feu. Détails, kit isolé et explications dans [ha/RESULTATS.md](ha/RESULTATS.md).

| Scénario | Essais | Résultat (moyenne ± écart-type) | Pire cas | Exigence |
|---|---|---|---|---|
| Plantage de lb1 (`kill`) | 3 | coupure **3,33 ± 0,37 s** | 3,59 s | reprise de la VIP ≤ 5 s |
| HAProxy tué sur lb1, contrôle `interval 1` | 6 | coupure **4,15 ± 0,45 s** | 4,71 s | reprise de la VIP ≤ 5 s |
| web2 arrêté (P1) | 3 | détection **6,37 ± 0,72 s** | 7,19 s | détection ≤ 10 s |
| web2 relancé (P4) | 3 | réintégration **2,47 ± 0,52 s** | 3,06 s | |
| web2 arrêté sous charge (P3) | 3 | **0 erreur** sur ~136 500 requêtes ; détection 6,17 ± 1,02 s ; 54 ± 12 requêtes lentes (≈ 1 s) | 6,85 s | service disponible |

Avec `interval 2` pour `chk_haproxy`, 1 essai sur 3 dépassait 5 s (5,22 s) : le contrôle a donc été ramené à 1 s. La marge du pire cas reste faible (0,29 s), et `measure.sh` ajoute jusqu'à ~1 s d'imprécision.

#### Limites du bloc C

- **Split-brain** : si le lien entre lb1 et lb2 est coupé alors que les deux fonctionnent, les deux portent la VIP. Ici le service reste disponible (0 erreur) car le service est sans état ; avec un service à état, ce serait dangereux. Pas de correction prévue ; pistes : second lien de heartbeat, fencing.
- **Panne simultanée de lb1 et lb2** : service coupé, hors périmètre.
- **Authentification VRRP** (`auth_type PASS`) : le mot de passe circule en clair dans les annonces ; elle protège contre une interférence accidentelle, pas contre un attaquant présent sur le réseau. Le réseau `net_lb` doit rester privé.
- **Mesures** : réalisées sur un seul hôte Docker, avec `measure.sh` (timeout 0,4 s, `docker exec`) ; l'imprécision est de l'ordre de la seconde.

#### Dépannage propre au bloc C

Les cas généraux (VIP qui ne répond pas sous Docker Engine, construction des images) sont dans la [section 14](#14-dépannage).

| Symptôme | Cause probable | Solution |
|---|---|---|
| « AUTH_PASS manquant » ou « STATS_PASS manquant » | `ha/.env` présent mais incomplet | éditer `ha/.env` : il doit contenir les deux lignes `AUTH_PASS=...` et `STATS_PASS=...` |
| `Permission denied` sur un script | droit d'exécution perdu | `chmod +x ha/scripts/*.sh ha/lb/*.sh` |
| `vip.sh` n'affiche rien | Keepalived n'a pas posé la VIP | `docker logs lb1`, vérifier `cap_add: NET_ADMIN` |
| `watch_web.sh` affiche `web2 : ?` | mot de passe `/stats` absent ou faux | vérifier `STATS_PASS` dans `ha/.env` |

### 11.4 Bloc E : supervision et performance

Le bloc E fournit la **supervision** (Prometheus, Grafana, alertes) et la **campagne de mesures** qui compare V0 (un seul serveur web) et V1 (HAProxy, Keepalived, trois serveurs) avec des scénarios de charge identiques. Les chiffres obtenus sont dans la [section 12](#12-résultats-mesurés) ; les graphiques et le tableau de synthèse sont dans `perf/graphs/`.

#### Contenu des dossiers `monitoring/` et `perf/`

```
monitoring/
├── docker-compose.yml       Prometheus (10.0.4.31) et Grafana (10.0.4.32), réseau net_sup de A en external
├── prometheus.yml           collecte toutes les 5 s ; référence les règles d'alerte
├── alerts.yml               4 règles d'alerte
├── targets/web.json         cibles Nginx (fichier que scale.sh modifie)
├── grafana/provisioning/    source de données et tableau de bord, chargés automatiquement
└── .env.example             modèle des identifiants Grafana (copier en .env, jamais commité)
perf/
├── campagne.sh              enchaîne C1, C2, C3 sur la version déployée
├── load.sh                  un scénario, une version, un essai
├── report.lua               calcule le p95 pour wrk
├── plot.py                  graphiques et tableau de synthèse
├── results/                 CSV bruts (<scénario>_<version>_<essai>.csv)
├── graphs/                  graphiques et synthèse.md / synthèse.csv
└── preliminaire/            essais ayant servi à choisir la limite de CPU
```

#### Mise en route

Prérequis : le socle du bloc A. En V1, `deploy.sh` lance aussi `monitoring/docker-compose.yml` (section 6.2) : le fichier `monitoring/.env` doit donc exister **avant** le déploiement.

```bash
cp monitoring/.env.example monitoring/.env    # puis éditer GRAFANA_PASSWORD (obligatoire)
bash infra/deploy.sh v1                       # lance aussi Prometheus et Grafana
docker compose -f monitoring/docker-compose.yml ps    # prometheus et grafana doivent être « Up »
```

En V0, `deploy.sh` ne lance pas les autres blocs : démarrer la supervision à la main.

```bash
bash infra/deploy.sh v0
cd monitoring && docker compose up -d && cd ..
```

| Quoi | Adresse | Résultat attendu |
|---|---|---|
| Cibles Prometheus | http://localhost:9090/targets | V1 : 5 cibles UP (2 HAProxy, 3 Nginx). V0 : seule `10.0.3.21:9113` est UP, les autres sont DOWN (normal, elles n'existent pas) |
| Alertes | http://localhost:9090/alerts | 4 règles, *Inactive* si tout va bien |
| Tableau de bord | http://localhost:3000 (identifiants de `monitoring/.env`), tableau « Projet 9 - Supervision HAProxy et Nginx » | 9 panneaux : état des serveurs, débit, connexions, temps de réponse, erreurs |

La source de données, le tableau de bord et les alertes se chargent seuls au démarrage. En V0, les panneaux HAProxy restent vides, car il n'y a pas de HAProxy.

#### Campagne de mesures

La même épreuve est jouée sur V0 et sur V1 ; seule la cible change (`10.0.3.21` pour V0, la VIP `10.0.2.10` pour V1). La charge part de `client1` avec `wrk`.

| Scénario | Charge | Durée | Rôle |
|---|---|---|---|
| C1 | 10 connexions | 60 s | performance de référence |
| C2 | 300 connexions | 30 s | pic de charge |
| C3 | 5, 10, 25, 50, 100, 200, 400 puis 800 connexions | 20 s par palier, 5 s de pause | point de saturation |

```bash
bash perf/campagne.sh v1 3 2>&1 | tee perf/results/log_campagne_v1.txt     # 3 essais, environ 17 min
python3 perf/plot.py                                                       # graphiques dans perf/graphs/
```

- **La version demandée doit être celle qui est déployée**, sinon le script s'arrête avec un message d'erreur.
- **Limite de CPU.** Avant de mesurer, le script limite chaque serveur web à **0,5 CPU** (`docker update --cpus`), pour que le serveur web soit le facteur limitant et non la machine de test. Autre valeur : `CPUS=0.25 bash perf/campagne.sh v1 3`. La limite est perdue à chaque redéploiement ; le script la réapplique à chaque lancement.
- **Essai rapide** (paliers de 5 s, fichiers préfixés `test_`, ignorés par Git) : `QUICK=1 bash perf/campagne.sh v1 1`.
- **Pendant la mesure** : machine sur secteur, mise en veille désactivée, applications lourdes fermées, pas d'enregistrement d'écran.
- **Refaire une campagne** : déplacer ou supprimer d'abord les anciens `perf/results/C?_<version>_*.csv`.
- **Changer de version** : `bash infra/destroy.sh` (qui arrête aussi `monitoring/`, section 6.3), puis `bash infra/deploy.sh v0` ou `v1`.

Les CSV ont les colonnes `horodatage,requetes,erreurs,latence,p95,rps,connexions` (latences en millisecondes, débit en requêtes par seconde). Les quatre premières sont celles du contrat d'interface.

#### Alertes

| Règle | Condition |
|---|---|
| `ServeurWebHorsService` | un serveur est DOWN depuis plus de 10 s |
| `AucunServeurDisponible` | plus aucun serveur n'est UP |
| `TauxErreurs5xxEleve` | plus de 1 % de réponses 5xx pendant 30 s |
| `TempsReponseEleve` | temps de réponse moyen supérieur à 100 ms pendant 30 s |

Vérification en V1 : `docker stop web2`, attendre environ 20 s, puis consulter http://localhost:9090/alerts (`ServeurWebHorsService` passe à *Firing*) ; `docker start web2` éteint l'alerte. Le retrait d'un serveur par `scale.sh` passe par DRAIN puis MAINT, jamais par DOWN : il ne déclenche pas d'alerte. Aucune notification n'est envoyée (pas d'Alertmanager) : les alertes se consultent sur cette page.

#### Limites du bloc E

- **Un seul hôte.** Le client de charge, le pare-feu, HAProxy et les serveurs partagent les mêmes processeurs. Avec chaque serveur web limité à 0,5 CPU, le rapport d'environ 3 entre V1 et V0 reflète surtout la capacité ajoutée (trois serveurs au lieu d'un) ; il ne mesure pas les performances absolues d'une machine dédiée.
- **Erreurs de `wrk`.** Les erreurs relevées sont des délais dépassés (2 s) ; leur nombre est le plus souvent égal ou proche du nombre de connexions du palier. Leur cause n'est pas établie, et elles touchent V0 comme V1. Elles ne permettent pas de classer les deux versions : le taux est plus faible en V1 surtout parce que V1 traite environ trois fois plus de requêtes.
- **Latence à faible charge.** L'écart de latence entre V0 et V1 y est très grand. La limite de CPU met le conteneur en pause par tranches de 100 ms, ce qui amplifie probablement l'écart (hypothèse non vérifiée) : à ne pas lire comme un gain propre à l'architecture.
- **V1 en forte charge.** Le débit de V1 recule après son pic (environ 20 % de moins à 800 connexions qu'à 200). La cause n'a pas été identifiée.
- **Disponibilité.** Les campagnes C1 à C3 ne mesurent pas un temps de service ; la continuité du service pendant une panne est mesurée par le bloc C (section 11.3).
- **Ordre des mesures.** V1 a été mesuré avant V0, sans alternance : un effet d'ordre (échauffement de la machine, caches) n'est pas exclu.
- **Historique.** Prometheus conserve 7 jours de données.

#### Dépannage propre au bloc E

| Symptôme | Cause probable | Solution |
|---|---|---|
| `required variable GRAFANA_PASSWORD is missing` | `monitoring/.env` n'existe pas | `cp monitoring/.env.example monitoring/.env`, puis renseigner le mot de passe |
| `network net_sup declared as external, but could not be found` | le socle n'est pas déployé | `bash infra/deploy.sh v0` ou `v1` avant la supervision |
| `ERREUR : ... ne répond pas. Déploie d'abord : ...` (`campagne.sh`) | la version demandée n'est pas celle qui est déployée | redéployer avec `bash infra/deploy.sh v0` ou `v1` |
| Cibles Nginx `10.0.3.22` et `.23`, ou HAProxy, en DOWN avec V0 | normal : ces machines n'existent qu'en V1 | aucune |
| Cibles DOWN alors que les conteneurs tournent | version déployée différente de celle attendue, ou route de Prometheus vers `fw` absente | `docker ps`, puis `docker logs netagent` |
| Le tableau de bord n'apparaît pas | fichiers de `provisioning/` non chargés | `docker compose -f monitoring/docker-compose.yml restart grafana`, puis `docker logs grafana` |

---

## 12. Résultats mesurés

> **Règle de l'équipe : aucun chiffre inventé.** Un résultat qui n'a pas encore été mesuré est noté *à mesurer*.

### Environnement de mesure

| Élément | Valeur |
| ------- | ------ |
| Processeur | Intel Core i5-1235U (12ᵉ génération) |
| Mémoire de l'hôte | 20 Go |
| Système | Windows 11 Pro, WSL 2 (noyau 6.18.58.1) |
| Ressources de Docker | 12 processeurs logiques, 9,6 Gio |
| Docker / Compose | 29.9.3 / 5.7.0 |

### Socle (bloc A), mesuré

| Mesure | Résultat |
| ------ | -------- |
| Vérifications automatiques V0 | **19 / 19 OK** |
| Vérifications automatiques V1 | **33 / 33 OK** |
| V1 avec un HAProxy de test sur la VIP | **34 / 34 OK** |
| Répartition round robin à travers le pare-feu (9 requêtes) | web1 : 3 · web2 : 3 · web3 : 3 |
| Reprise après `docker restart lb1` | VIP de nouveau joignable (HTTP 200) 2 s après le redémarrage |
| `deploy.sh v1 --no-build` depuis un environnement vide (3 essais) | 12,40 s · 11,33 s · 10,00 s → **11,2 s ± 1,2 s** |
| `destroy.sh` | 7,4 s (1 essai) |
| Mémoire du socle V1 au repos (11 conteneurs) | 57 Mio |
| Taille des images | web 119 Mo · client 40,5 Mo · fw 20,6 Mo · netagent 288 Mo · exporter 17,2 Mo |

### Autres blocs, à compléter par chaque responsable

| Mesure | Responsable | V0 | V1 |
| ------ | ----------- | -- | -- |
| Débit (requêtes/s), campagnes C1 à C3 | E | C1 : **4 557 ± 129** ; C2 : **5 386 ± 191** ; pic de C3 : 5 627 (à 100 connexions) | C1 : **13 003 ± 1 780** ; C2 : **17 297 ± 1 019** ; pic de C3 : 16 962 (à 200 connexions) |
| Latence moyenne et p95 (ms) | E | C1 : 20,9 et 77,6 ; C2 : 57,0 et 101,4 | C1 : 3,0 et 18,6 ; C2 : 20,9 et 59,3 |
| Taux d'erreur (délais dépassés de `wrk`), disponibilité | E | erreurs : 0,072 % des requêtes ; disponibilité : sans objet | erreurs : 0,034 % des requêtes ; continuité du service : voir bloc C (section 11.3) |
| Comparaison des 4 stratégies de répartition | B | sans objet | **FAST (`wrk` 2t/30c/20s) :** `roundrobin` 547,9 req/s · `leastconn` 480,8 req/s · `source` 472,4 req/s · `weighted` 421,6 req/s.<br>**SLOW (`slow.bin` 100 Ko) :** `leastconn` 595,4 req/s (+23,8 %) · `source` 488,2 req/s (+3,3 %) · `roundrobin` 11,95 req/s (-97,8 %) · `weighted` 7,4 req/s (-98,2 %).<br>**Répartition :** `roundrobin` 3/3/3 (9 req) ; `weighted` (3:2:1) 30/20/10 (60 req) ; `source` 1 IP = 1 serveur (`WEB3` depuis l'hôte, 5/5 par client Docker) ; `leastconn` adapte le routage aux connexions longues (`WEB1` ralenti ~10 Ko/s, ~9,27 s). |
| Temps de basculement VIP, pannes P1 à P4 | C | sans objet | plantage de lb1 : **3,33 ± 0,37 s** ; HAProxy tué : **4,15 ± 0,45 s** (exigence ≤ 5 s) ; détection d'un serveur en panne : **6,37 ± 0,72 s** (exigence ≤ 10 s) ; réintégration : 2,47 ± 0,52 s (détails : section 11.3) |
| Requêtes perdues pendant le basculement | C | sans objet | plantage de lb1 : 3,7 ; HAProxy tué : 9,8 ; panne de web2 : 5,3 ; **0 erreur** sur ~136 500 requêtes sous charge (détails : section 11.3) |
| Délai d'intégration de web4 (C4), durée de vidange (C5) | D | sans objet | **C4 (ajout de web4, 3 essais, 300 requêtes par essai) :** 0 / 300 erreur ; durée de `add` **1,69 ± 0,03 s** ; délai d'intégration **2,04 ± 0,02 s**.<br>**C5 (retrait de web4 sous charge, 3 essais, 300 requêtes et 6 connexions lentes par essai) :** 0 / 300 erreur ; 0 / 6 connexion lente coupée ; durée de vidange **26,56 ± 4,68 s** (23,86 s · 31,96 s · 23,85 s).<br>Mesures faites dans l'environnement de test de D (un HAProxy, deux Nginx). **Validation sur l'environnement de A (via la VIP) :** `add web4` : rotation web1 à web4 ; `remove web4` : DRAIN puis MAINT ; avec 8 téléchargements en cours, `remove` dure 10,4 s puis 15,6 s et les 8 téléchargements finissent avec le code 0. |

Mesures du bloc E : moyenne ± écart-type sur 3 essais, serveurs web limités à 0,5 CPU, détails et graphiques dans `perf/graphs/` et à la [section 11.4](#114-bloc-e--supervision-et-performance). Le taux d'erreur ne classe pas les versions : voir les limites du bloc E.

### Environnement de mesure du bloc E

| Élément | Valeur |
| ------- | ------ |
| Processeur | AMD Ryzen 7 7435HS (8 cœurs, 16 processeurs logiques) |
| Mémoire de l'hôte | 15,8 Go |
| Ressources de WSL 2 | 8 processeurs logiques, 7,8 Gio de mémoire (limite fixée dans `.wslconfig`) |
| Docker / Compose | 29.9.3 / 5.7.1 |

---

## 13. Référence des commandes

| Commande | Effet |
| -------- | ----- |
| `bash infra/deploy.sh v0` | déploie V0 |
| `bash infra/deploy.sh v1` | déploie V1 et les blocs lb, ha et monitoring présents |
| `bash infra/deploy.sh v1 --no-build` | idem, sans reconstruire les images |
| `bash infra/deploy.sh v1 --save` | exporte aussi les images dans `infra/images/p9-images.tar` |
| `docker load -i infra/images/p9-images.tar` | recharge les images sur une machine sans Internet |
| `bash infra/destroy.sh` | supprime conteneurs et réseaux |
| `bash infra/destroy.sh --all` | supprime aussi les images et les clés |
| `bash infra/scripts/test_infra.sh v0` ou `v1` | vérifications automatiques |
| `docker exec fw /fw/rules.sh v0` ou `v1` | change le mode du pare-feu |
| `docker exec fw iptables -L FORWARD -v -n` | règles et compteurs du pare-feu |
| `docker logs netagent` | journal des routes installées |
| `docker exec -it admin ssh admin@10.0.3.21` | session SSH sur web1 |
| `docker exec client1 curl -s http://10.0.2.10/whoami` | requête par la VIP |
| `docker exec client1 tcpdump -i eth0 -w /tmp/c.pcap` puis `docker cp client1:/tmp/c.pcap .` | capture à ouvrir dans Wireshark |
| `docker ps --format '{{.Names}}\t{{.Status}}'` | état des conteneurs |
| `bash perf/campagne.sh v1 3` | campagne C1 à C3 (3 essais) sur la version déployée (`v0` ou `v1`) |
| `python3 perf/plot.py` | graphiques et synthèse à partir de `perf/results/` |
| `docker compose -f monitoring/docker-compose.yml up -d` | lance Prometheus et Grafana (automatique avec `deploy.sh v1`) |

---

## 14. Dépannage

| Symptôme | Cause | Solution |
| -------- | ----- | -------- |
| `le démon Docker ne répond pas` | Docker Desktop n'est pas lancé | le lancer et attendre « Engine running » |
| `Pool overlaps with other one on this address space` | un autre réseau Docker utilise déjà un `10.0.X.0/24` | `docker network ls`, puis `docker network rm <réseau>` sur le réseau en conflit |
| `exec: "C:/Program Files/Git/..."` | Git Bash convertit les chemins `/xxx` | les scripts l'évitent ; en manuel : `export MSYS_NO_PATHCONV=1` |
| `$'\r': command not found` | fichier `.sh` enregistré avec des fins de ligne Windows | `git config --global core.autocrlf false`, puis recloner |
| `web1 : état unhealthy` | Nginx n'a pas démarré | `docker logs web1` |
| Un conteneur ne joint pas une autre zone | route absente ou flux non autorisé | `docker logs netagent`, puis `docker exec fw iptables -L FORWARD -v -n` (le compteur de la dernière règle DROP augmente) |
| `curl` vers la VIP expire en V1 | lb1/lb2 absents, ou VIP non posée | `docker ps`, puis `docker exec lb1 ip addr` pour voir si `10.0.2.10` est présente |
| `curl` vers la VIP expire alors que lb1 porte bien la VIP (**Docker Engine installé directement sous Linux ou WSL**, pas Docker Desktop) | le filtrage du pont Linux (`br_netfilter`) applique les règles iptables de l'hôte au trafic qui passe par le pare-feu `fw` | `sudo sysctl -w net.bridge.bridge-nf-call-iptables=0`. Ce réglage concerne toute la machine et disparaît au redémarrage. Constaté par le bloc C ; Docker Desktop n'est pas concerné (vérifié). `deploy.sh` affiche un avertissement quand il détecte ce cas |
| `image p9/web:1.0 already exists` pendant la construction | ancienne version de `deploy.sh` qui construisait la même image en parallèle | mettre à jour le dépôt (`git pull`) : les images sont maintenant construites une par une |
| `ha/.env manquant` | le fichier des mots de passe du bloc C n'a pas été créé | `cp ha/.env.example ha/.env` puis l'éditer |
| `Permission denied (publickey)` | clé absente ou régénérée | relancer `bash infra/deploy.sh v1` pour remonter la clé dans les serveurs |
| Le port 9113 ne répond pas | exporter relancé par netagent après le redémarrage de son serveur (environ 1 s) | attendre 2 s ; sinon `docker logs netagent` puis `docker restart web1-exporter` |

---

## 15. Structure du dépôt

```
.
├── README.md                  ce document
├── infra/                     Bloc A : socle réseau et service web
│   ├── docker-compose.yml     réseaux, fw, netagent, web1-3, exporters, clients, admin
│   ├── deploy.sh              déploiement V0 / V1 (BNF6)
│   ├── destroy.sh             suppression complète
│   ├── web/                   image Nginx + sshd : Dockerfile, conf, entrypoint
│   ├── client/                image clients et admin : curl, wrk, iperf3, tcpdump, ssh
│   ├── fw/rules.sh            règles du pare-feu inter-zones
│   ├── netagent/              agent de routage inter-zones
│   ├── scripts/test_infra.sh  vérifications automatiques (CSV)
│   └── ssh/                   clés de l'administrateur (générées, hors Git)
├── lb/                        Bloc B : HAProxy, 4 stratégies, set_strategy.sh
├── ha/                        Bloc C : Keepalived, scripts de panne P1 à P4
├── scale/                     Bloc D : scale.sh, scénarios C4 et C5
├── monitoring/                Bloc E : Prometheus, Grafana, tableau de bord
├── perf/                      Bloc E : scripts de charge C1 à C3, CSV bruts
└── docs/
    ├── rapports/
    │   ├── rendu-conception.pdf   rendu de conception (avant réalisation)
    │   └── rapport-final.pdf      rapport final (réalisation et mesures)
    ├── schema-reseau.md       schéma et matrice des flux
    └── rapport_partie_A.md    sections du rapport rédigées par A
```

---

## 16. Équipe et répartition

Il n'y a pas de chef de projet : chaque membre est le responsable technique de son bloc et rédige ses propres sections.

| Membre | Bloc | Dossier | Tâches transverses |
| ------ | ---- | ------- | ------------------ |
| **Conception** · Malek Gdara, Mohamed Yassine Lajmi, Mayssa Souihi, Nefzi May | Rendu de conception : besoins, architecture, configurations prévues, plan de validation | `docs/rapports/` | rédaction du rendu de conception |
| **A** · Eya Ammari | Infrastructure, réseau, service web, sécurité SSH | `infra/` | résumé et introduction du rapport ; test du README sur machine vierge ; export et impression |
| **B** · Jlassi Malak | Load balancing HAProxy, 4 stratégies, health checks | `lb/` | concepts fondamentaux ; partie HAProxy de la vidéo |
| **C** · Raed Jani | Haute disponibilité Keepalived/VRRP, pannes P1 à P4, split-brain | `ha/` | travaux connexes ; partie bascule VIP de la vidéo |
| **D** · Maram Saidani | Scaling manuel `scale.sh`, scénarios C4 et C5 | `scale/` | discussion et conclusion ; démo `scale.sh add web4` |
| **E** · Mouhamed Ali Frifita | Supervision Prometheus et Grafana, campagnes C1 à C3, V0 vs V1 | `monitoring/`, `perf/` | montage de la vidéo pitch ; partie Grafana de la vidéo |

### Livrables de la remise finale

| Livrable | Contenu | Où |
| -------- | ------- | -- |
| README | ce document (installation et exécution pas à pas) | dépôt + Drive |
| Vidéo d'installation et de tests | 10 min max : installation puis fonctionnalités | Drive |
| Vidéo pitch | 3 min max | Drive |
| Rapport scientifique | 25 pages max, Word ou PDF, plus une version papier | [docs/rapports/rapport-final.pdf](docs/rapports/rapport-final.pdf) + Drive + papier |
| Rendu de conception | besoins, architecture, plan de validation | [docs/rapports/rendu-conception.pdf](docs/rapports/rendu-conception.pdf) |
