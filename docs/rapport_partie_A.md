# Rapport, sections rédigées par le membre A

> Sections : Résumé et mots-clés, 1. Introduction, 3. Architecture et plan d'adressage, 3.x Environnement de déploiement, 3.y Sécurité réseau.
> Les passages entre crochets [ ... ] sont à compléter avec les chiffres des autres membres. **Aucun chiffre ne doit être inventé** : tant qu'un résultat n'est pas mesuré, laisser « à mesurer ».

---

## Résumé

Un service web publié sur un serveur unique constitue un point unique de défaillance (SPOF) : la moindre panne matérielle, logicielle ou de maintenance interrompt le service pour tous les utilisateurs, et la capacité du système est bornée par celle d'une seule machine. Ce travail conçoit, déploie et évalue une architecture d'équilibrage de charge et de haute disponibilité entièrement construite avec des logiciels libres et conteneurisée avec Docker. Une architecture de référence V0 (un serveur Nginx unique accédé directement) est comparée à une architecture V1 composée de trois serveurs Nginx, de deux répartiteurs HAProxy et d'une adresse virtuelle (VIP) portée par Keepalived/VRRP, le tout segmenté en quatre zones réseau isolées par un pare-feu à états. Nous comparons quatre stratégies de répartition (round robin, leastconn, source, pondérée), mesurons le temps de basculement du répartiteur et les requêtes perdues lors de quatre scénarios de panne, évaluons l'ajout et le retrait de serveurs à chaud et supervisons l'ensemble avec Prometheus et Grafana. [Résultats principaux à insérer par E, C et D : gain de débit V1/V0, disponibilité, temps de basculement mesuré.] L'ensemble se déploie avec une seule commande, en [11,2 s ± 1,2 s] pour le socle (moyenne de 3 déploiements, images déjà construites).

**Mots-clés** : équilibrage de charge, haute disponibilité, HAProxy, Keepalived, VRRP, point unique de défaillance, conteneurs Docker, segmentation réseau, supervision.

---

## 1. Introduction

### 1.1 Contexte et problème

Les services numériques sont aujourd'hui attendus en continu. Or l'architecture la plus simple pour publier un service web, un serveur unique joint directement par ses clients, cumule deux faiblesses structurelles.

1. **Le point unique de défaillance (SPOF).** Un composant est un SPOF lorsque sa panne suffit à rendre l'ensemble du service indisponible. Dans une architecture à serveur unique, une panne du processus web, du système d'exploitation, de la machine ou de son lien réseau, de même qu'une simple opération de maintenance, interrompt le service pour tous les clients.
2. **La capacité bornée.** Le débit maximal et le temps de réponse sous charge sont limités par les ressources d'une seule machine. Au-delà d'un seuil de saturation, la latence augmente puis les requêtes échouent.

Ajouter des serveurs ne suffit pas : il faut un composant qui répartisse les requêtes, détecte les serveurs défaillants et les retire du service. Ce répartiteur devient à son tour un SPOF s'il n'est pas lui-même redondant. Une solution complète doit donc traiter la redondance à deux niveaux : les serveurs applicatifs et le répartiteur.

### 1.2 Objectifs

Ce travail poursuit cinq objectifs, chacun confié à un responsable technique :

- **O1, socle reproductible** : construire un environnement segmenté en zones, déployable et supprimable en une commande, d'abord sous la forme de référence V0 puis du socle V1 (bloc A) ;
- **O2, répartition de charge** : configurer HAProxy avec contrôles de santé et comparer quatre stratégies de répartition (bloc B) ;
- **O3, haute disponibilité du répartiteur** : supprimer le SPOF du répartiteur grâce à VRRP et mesurer le basculement lors de pannes (bloc C) ;
- **O4, élasticité** : ajouter et retirer des serveurs sans coupure de service (bloc D) ;
- **O5, mesure** : superviser l'ensemble et démontrer quantitativement que V1 fait mieux que V0 (bloc E).

### 1.3 Démarche

La démarche suit une logique d'ingénierie expérimentale : (i) déployer l'architecture V0 et mesurer ses performances de référence, (ii) introduire progressivement les mécanismes de V1, (iii) mener des campagnes de charge et de pannes identiques sur V0 et V1, chaque mesure étant répétée au moins trois fois, (iv) comparer les résultats. Pour que les cinq blocs puissent être développés en parallèle, un **contrat d'interface** (adresses, ports, noms de conteneurs, formats de fichiers) a été figé dès le premier jour ; chaque bloc a été testé de manière autonome avec des composants « bouchons » avant l'intégration.

### 1.4 Organisation de l'article

La section 2 présente les concepts fondamentaux et la section [3] les travaux connexes. La section [4] décrit l'architecture, le plan d'adressage, l'environnement de déploiement et la sécurité réseau. Les sections [5 à 8] détaillent le répartiteur, la haute disponibilité, le scaling manuel et la supervision. La section [9] présente les résultats et la section [10] discute les limites et conclut.

---

## 3. Architecture et plan d'adressage

### 3.1 Architecture générale

L'architecture est organisée en **quatre zones réseau**, chacune réalisée par un réseau Docker de type *bridge* distinct (figure [X], `docs/schema-reseau.md`) :

| Zone | Réseau | Rôle |
| ---- | ------ | ---- |
| Clients | `net_clients` | générateurs de trafic et de tests (curl, wrk, iperf3) |
| Répartiteurs | `net_lb` | HAProxy et Keepalived ; porte la VIP |
| Serveurs web | `net_web` | serveurs Nginx et leurs exporters |
| Supervision | `net_sup` | Prometheus, Grafana, poste d'administration |

Cette séparation reproduit le découpage classique d'un centre de données : les clients ne connaissent que l'adresse publique du service, les serveurs applicatifs sont placés dans une zone interne et la supervision dans une zone d'administration. Deux principes en découlent.

1. **Un seul point d'entrée par zone.** Les zones ne communiquent qu'à travers un pare-feu à états, le conteneur `fw`, qui possède une interface dans chacune d'elles (adresse `.254`) et fait office de routeur.
2. **Les répartiteurs ont deux pattes.** `lb1` et `lb2` sont reliés à `net_lb` (côté clients) et à `net_web` (côté serveurs). Les contrôles de santé et le trafic vers les serveurs ne traversent donc pas le pare-feu, qui ne voit que le trafic client.

**V0 (référence).** Seuls `client1`, `web1` et son exporter, le pare-feu et le poste d'administration sont déployés. Le pare-feu autorise le client à joindre directement `web1` sur le port 80 : c'est l'architecture à SPOF que l'on cherche à améliorer.

**V1.** Trois serveurs web (`web1` à `web3`), deux clients et les deux répartiteurs sont déployés. Le pare-feu **retire l'accès direct aux serveurs** : la seule destination autorisée pour les clients est la VIP `10.0.2.10`. Tout le trafic applicatif passe donc par le répartiteur, ce qui garantit que les mesures de V1 reflètent bien l'architecture répartie.

### 3.2 Plan d'adressage

Le plan d'adressage (tableau [X]) utilise un sous-réseau /24 par zone dans le bloc privé 10.0.0.0/16. Le troisième octet identifie la zone, ce qui rend chaque adresse lisible.

| Zone | Sous-réseau | Passerelle Docker | Pare-feu | Adresses fixes | Plage dynamique |
| ---- | ----------- | ----------------- | -------- | -------------- | --------------- |
| Clients | 10.0.1.0/24 | 10.0.1.1 | 10.0.1.254 | client1 .21, client2 .22 | .128 à .253 |
| Répartiteurs | 10.0.2.0/24 | 10.0.2.1 | 10.0.2.254 | **VIP .10**, lb1 .11, lb2 .12 | .128 à .253 |
| Serveurs web | 10.0.3.0/24 | 10.0.3.1 | 10.0.3.254 | lb1 .11, lb2 .12, web N = .(20+N) | .128 à .253 |
| Supervision | 10.0.4.0/24 | 10.0.4.1 | 10.0.4.254 | prometheus .31, grafana .32, admin .40 | .128 à .253 |

Trois règles guident ce plan.

- **La VIP n'est pas la passerelle.** Docker attribue `.1` de chaque sous-réseau à l'interface de l'hôte. Une VIP en `10.0.2.1`, présente dans une version préliminaire de la conception, serait entrée en conflit avec cette adresse ; elle a été fixée à `10.0.2.10` dans tous les documents.
- **Adresses fixes hors de la plage dynamique.** L'allocation automatique de Docker est restreinte à `.128-.253` (paramètre `ip_range`). Un conteneur créé sans adresse explicite ne peut donc jamais occuper la VIP ou l'adresse d'un serveur.
- **Un pool réservé à l'élasticité.** Les serveurs web suivent la règle `10.0.3.(20+N)`. Les adresses `.24` à `.30` sont réservées aux serveurs ajoutés par `scale.sh`, soit jusqu'à dix serveurs web.

Les ports sont également figés par le contrat : 80 (HTTP), 22 (SSH), 8404 (statistiques HAProxy), 9113 (exporter Nginx), 9090 (Prometheus) et 3000 (Grafana).

### 3.3 Le service web

Chaque serveur web est un conteneur construit à partir d'une image commune `p9/web:1.0`, dérivée de l'image officielle `nginx:1.27-alpine`. L'image est paramétrée par une seule variable (`SERVER_NAME`) et expose :

- une page d'accueil affichant le nom et l'adresse du serveur, ainsi qu'un en-tête `X-Server` présent dans toutes les réponses, ce qui permet de mesurer la répartition côté client ;
- `/health`, qui répond `200` et sert aux contrôles de santé de HAProxy ;
- `/whoami`, qui renvoie le nom du serveur en texte brut pour les boucles de mesure ;
- `/download/big.bin`, un fichier de 20 Mo servi à débit limité (512 ko/s par défaut, soit environ 40 s) qui simule une connexion longue pour le scénario de vidange C5 ;
- `/nginx_status` (module `stub_status`), qui n'écoute que sur `127.0.0.1:8080`.

L'exporter Prometheus Nginx (port 9113) est un conteneur séparé qui **partage la pile réseau** de son serveur (`network_mode: service:webN`). Il lit donc `/nginx_status` en local, sans exposer cette page au réseau, et il est joignable à la même adresse IP que le serveur qu'il supervise.

### 3.4 Routage entre zones

Docker ne permet pas de configurer de routes statiques dans un conteneur : un conteneur n'a qu'une route par défaut vers l'hôte, et Docker isole les réseaux *bridge* entre eux. Nous avons donc développé un petit agent, `netagent`, qui s'abonne au flux d'événements du démon Docker. À chaque démarrage d'un conteneur, ou à chaque connexion d'un conteneur à un réseau, il ajoute dans l'espace de noms réseau de ce conteneur une route vers chacune des autres zones, via l'adresse `.254` du pare-feu dans la zone du conteneur. Un balayage complet toutes les 15 s sert de filet de sécurité.

Ce mécanisme rend le routage transparent pour les autres blocs : un répartiteur redémarré après une panne simulée, ou un serveur `web4` ajouté par `scale.sh`, reçoit ses routes sans intervention. Lors de nos tests, les routes de `lb1` et de `web4` ont été installées dans la même seconde que leur démarrage (résolution du journal : 1 s), et un `docker restart lb1` a été suivi d'une requête réussie vers la VIP 2 s plus tard.

---

## 3.x Environnement de déploiement

### Plateforme

Les expérimentations ont été menées sur la plateforme décrite au tableau [X].

| Élément | Valeur |
| ------- | ------ |
| Processeur | Intel Core i5-1235U (12ᵉ génération) |
| Mémoire de l'hôte | 20 Go |
| Système hôte | Windows 11 Pro |
| Virtualisation | WSL 2, noyau 6.18.58.1-microsoft-standard-WSL2 |
| Ressources allouées à Docker | 12 processeurs logiques, 9,6 Gio de mémoire |
| Docker Engine / Compose | 29.9.3 / 5.7.0 (Docker Desktop) |

> Les campagnes de mesure des autres blocs doivent indiquer si elles ont été exécutées sur la même machine. Sinon, ajouter une colonne par machine.

### Images

| Image | Base | Taille | Contenu |
| ----- | ---- | ------ | ------- |
| `p9/web:1.0` | nginx:1.27-alpine | 119 Mo | Nginx, OpenSSH, fichier de test de 20 Mo |
| `p9/client:1.0` | alpine:3.20 | 40,5 Mo | curl, wrk, iperf3, tcpdump, client SSH |
| `p9/fw:1.0` | alpine:3.20 | 20,6 Mo | iptables, iproute2, tcpdump |
| `p9/netagent:1.0` | docker:27-cli | 288 Mo | client Docker, iproute2, nsenter |
| `nginx/nginx-prometheus-exporter:1.3.0` | officielle | 17,2 Mo | exporter Prometheus |

Toutes les versions sont figées. L'option `deploy.sh --save` exporte les images dans une archive qu'un `docker load` recharge sur une machine sans accès à Internet.

### Reproductibilité (BNF6)

L'environnement est entièrement décrit en code : un fichier `docker-compose.yml` avec deux profils (`v0`, `v1`) et deux scripts.

- `deploy.sh v0|v1` vérifie les prérequis, construit les images, génère la paire de clés SSH, crée les réseaux et les conteneurs, applique les règles du pare-feu adaptées à la version, lance les blocs `lb/`, `ha/` et `monitoring/` s'ils sont présents, puis attend que tous les serveurs web soient en bonne santé. Le script est idempotent et permet de passer de V0 à V1 et inversement.
- `destroy.sh` supprime tous les conteneurs, y compris ceux ajoutés par `scale.sh`, ainsi que les réseaux. Avec `--all`, il supprime aussi les images et les clés.

Mesures (images déjà construites, machine du tableau [X]) :

| Opération | Résultat |
| --------- | -------- |
| `deploy.sh v1 --no-build` depuis un environnement vide (3 essais) | 12,40 s ; 11,33 s ; 10,00 s, soit une moyenne de **11,2 s ± 1,2 s** |
| `destroy.sh` (1 essai) | 7,4 s |
| Mémoire consommée par le socle V1 au repos (`docker stats`) | 57 Mio pour 11 conteneurs |

### Validation automatique

Le script `scripts/test_infra.sh` vérifie automatiquement le socle et enregistre ses résultats en CSV : sous-réseaux, adresses, réponses `/health`, `/whoami` et `X-Server`, taille du fichier C5, métriques de l'exporter, inaccessibilité de `/nginx_status` depuis le réseau, routes, règles du pare-feu et authentification SSH. Résultats obtenus : **19/19** vérifications en V0, **33/33** en V1, et **34/34** en V1 avec un répartiteur HAProxy de test placé sur la VIP. Ce dernier test a aussi montré une répartition round robin exacte (3 requêtes sur chacun des 3 serveurs pour 9 requêtes) à travers le pare-feu.

---

## 3.y Sécurité réseau

### Modèle

La sécurité du socle repose sur trois principes : **refus par défaut**, **moindre privilège** entre zones et **authentification forte** pour l'administration.

### Filtrage entre zones

Le pare-feu `fw` applique une politique `DROP` par défaut sur la chaîne `FORWARD` (iptables) et un filtrage à états : seuls les paquets d'une connexion déjà autorisée (`ESTABLISHED`, `RELATED`) et les flux explicitement listés au tableau [X] sont acceptés. Les paquets `INVALID` sont rejetés.

| Source | Destination | Port | Version | Justification |
| ------ | ----------- | ---- | ------- | ------------- |
| Clients | web1 (10.0.3.21) | TCP 80 | V0 | accès direct de référence |
| Clients | VIP (10.0.2.10) | TCP 80 | V1 | seul point d'entrée du service |
| Clients | zone web | TCP 5201 | V0, V1 | iperf3 (campagne C3), désactivable |
| Prometheus (10.0.4.31) | zone lb | TCP 8404 | V0, V1 | statistiques HAProxy |
| Prometheus (10.0.4.31) | zone web | TCP 9113 | V0, V1 | exporters |
| Admin (10.0.4.40) | zones lb et web | TCP 22 | V0, V1 | administration |
| Toutes | toutes | ICMP echo | V0, V1 | diagnostic |

Trois propriétés sont vérifiées automatiquement par `test_infra.sh` :
- en V1, un client ne peut plus joindre directement un serveur web : la requête vers `10.0.3.21:80` expire, alors que la même requête vers la VIP aboutit ;
- un client ne peut pas ouvrir de session SSH vers les serveurs ;
- seul Prometheus peut lire les métriques, et seul le poste d'administration peut se connecter en SSH.

Les compteurs du pare-feu (`iptables -L FORWARD -v -n`) donnent une preuve directe du filtrage. Lors du test d'intégration V1, la règle finale de refus a comptabilisé 16 paquets, correspondant aux tentatives d'accès direct et SSH des tests négatifs, tandis que la règle clients → VIP en a accepté 11.

### Administration par clé SSH (BNF5)

Chaque serveur web exécute un démon OpenSSH durci : authentification par mot de passe et par clavier désactivée, connexion de `root` interdite, un seul compte autorisé (`AllowUsers admin`), trois tentatives au maximum, transferts de ports et X11 désactivés. La paire de clés Ed25519 de l'administrateur est générée au premier déploiement. La clé publique est montée en lecture seule dans les serveurs puis recopiée avec des droits `600` (exigence `StrictModes`). La clé privée n'est montée que dans le poste `admin`. Les deux sont exclues du dépôt Git. Les clés d'hôte sont générées au démarrage de chaque conteneur, donc distinctes d'un serveur à l'autre. Les tests vérifient qu'une connexion par clé aboutit, et qu'une connexion par mot de passe ou en tant que `root` est refusée.

### Surface d'exposition des serveurs

- `/nginx_status` n'écoute que sur l'interface locale. Le test depuis la zone web confirme que la connexion est refusée.
- Aucun port n'est publié sur l'hôte : le service n'est joignable que depuis les réseaux du laboratoire.
- Les images partent de bases minimales (Alpine) avec des versions figées.

### Limites assumées

- **`netagent` est privilégié.** Il a accès au socket Docker et à l'espace de noms des processus de l'hôte pour installer les routes. En production, on le remplacerait par un vrai routage (routeur dédié, ou routes poussées par DHCP), ce que Docker ne permet pas nativement. Ce compromis est limité au laboratoire.
- **Le pare-feu est lui-même un SPOF pour le trafic entre zones.** Sa panne couperait l'accès des clients à la VIP, alors que le trafic répartiteur → serveurs, qui ne le traverse pas, continuerait. Le rendre redondant (deux pare-feu avec VRRP, comme les répartiteurs) est une perspective de ce travail.
- **Le trafic n'est pas chiffré** (HTTP). La terminaison TLS sur HAProxy est une extension naturelle.
- Le pare-feu filtre par adresse IP. Une usurpation d'adresse à l'intérieur d'une même zone n'est pas traitée : elle demanderait un filtrage de niveau 2, hors du périmètre de ce travail.

---

## Références proposées pour la liste commune

- R. Hinden (dir.), *Virtual Router Redundancy Protocol (VRRP) Version 3 for IPv4 and IPv6*, RFC 5798, IETF, 2010.
- Docker Inc., *Docker documentation : Networking overview, bridge network driver*, docs.docker.com.
- Netfilter Project, *iptables / conntrack documentation*, netfilter.org.
- OpenSSH Project, *sshd_config(5) manual page*, openssh.com.
- NGINX Inc., *Module ngx_http_stub_status_module* et *nginx-prometheus-exporter*, nginx.org et github.com/nginx/nginx-prometheus-exporter.
