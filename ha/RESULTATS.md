# Bloc C – Résultats mesurés (à reporter dans le rapport)

Environnement : kit de test isolé (HAProxy minimal, 3 serveurs Nginx, VIP 10.0.2.10), mesure par `measure.sh`
(une requête toutes les ~0,1 s, timeout 0,4 s). Écarts-types : échantillon (n-1).

## P2 – Panne du répartiteur maître (BNF2 : reprise de l'IP ≤ 5 s)

| Panne | Essais | Coupure (moy ± σ) | Pire cas | Requêtes perdues (moy) |
|---|---|---|---|---|
| Arrêt de la machine LB1 | 3,61 / 3,54 / 3,87 / 3,56 s | **3,65 ± 0,15 s** | 3,87 s | 4,25 |
| HAProxy tué sur LB1 (machine allumée) | 4,47 / 4,33 / 4,56 s | **4,45 ± 0,12 s** | 4,56 s | 10,3 |
| Plantage immédiat de LB1 (`docker kill lb1`) | 4,25 / 3,67 / 4,15 s | **4,02 ± 0,31 s** | 4,25 s | 4,67 |

- Plantage immédiat (`docker kill`) : la coupure vue par le client varie avec l'instant du plantage dans le cycle d'annonces
  (LB1 annonce toutes les 1 s, LB2 attend 3,61 s après la dernière annonce reçue) ; l'ordre de grandeur théorique est de 2,6 à 3,6 s,
  auquel s'ajoute l'imprécision de `measure.sh` (timeout 0,4 s, `docker exec`). Le pire cas mesuré (4,25 s) reste sous 5 s.
- Les essais « arrêt de la machine » ont en pratique le même effet : `docker stop lb1` laisse Keepalived annoncer ~10 s avant que le
  conteneur soit tué (voir capture VRRP). L'écart entre 3,65 ± 0,15 s (4 essais) et 4,02 ± 0,31 s (3 essais) n'est pas concluant avec si peu d'essais.
- Bascule dans les deux sens vérifiée (`vip.sh` : lb1 → lb2 → lb1), aucune coupure visible au retour de LB1.
- Constat : le 1er test « HAProxy tué » a échoué car Keepalived désactivait `chk_haproxy`
  (`/bin/pidof` est un lien symbolique, refusé par Keepalived). Corrigé avec un vrai script
  (`/usr/local/bin/chk_haproxy.sh`) + `enable_script_security`.
- Réserve : ces essais P2 ont été faits avec l'ancienne configuration HAProxy (timeout connect 5 s, sans fastinter).
  Ils ont été revérifiés dans l'environnement intégré, puis sur la branche fusionnée (voir les sections suivantes).

## P1 / P4 – Panne et retour de web2 (BNF2 : détection ≤ 10 s)

| Configuration | Détection | Réintégration | Requêtes perdues |
|---|---|---|---|
| Initiale (`inter 2s fall 3 rise 2`, timeout connect 5 s) – 1 essai | 12,48 s | 4,90 s | 8 |
| Après correction 1 (`timeout check 1s`, `fastinter 1s`) – 1 essai | 10,24 s | 3,94 s | 7 |
| Finale (+ `timeout connect 1s`) – 3 essais : 7,34 / 7,20 / 7,45 s | **7,36 ± 0,13 s** | **3,13 ± 0,59 s** | **5,3 ± 0,6** |

Explication : `docker stop` supprime l'interface réseau du conteneur, donc aucune réponse (pas de « connection refused »).
Chaque contrôle échoué attend `min(timeout connect, inter)` avant d'échouer ; `timeout check` ne s'applique qu'après
l'établissement de la connexion. Réduire `timeout connect` à 1 s et utiliser `fastinter 1s` ramène le cycle d'un contrôle échoué de ~4 s à ~2 s.
Les requêtes « perdues » sont des requêtes envoyées à web2 avant sa détection, abandonnées par le client de mesure au bout de 0,4 s
(HAProxy les redirige vers un autre serveur après 1 s).

## Paramètres HAProxy retenus (à communiquer au membre B et à reporter dans la conception)
- `timeout connect 1s`, `timeout check 1s`
- `server ... check inter 2s fastinter 1s fall 3 rise 2`

## P3 – Panne de web2 pendant un pic de charge (10 workers curl en boucle, 70 s ; panne ~10 s après le début)

La charge enregistre le code HTTP et le temps de chaque requête (`load.sh`, bilan par `load_report.sh`).

| Essai | Détection | Réintégration | Requêtes | Erreurs | Lentes (> 0,9 s) | Plus lente |
|---|---|---|---|---|---|---|
| Témoin (sans panne, 40 s) | – | – | 26 389 | 0 | 0 | 0,02 s |
| 1 | 6,98 s | 3,56 s | 35 761 | 0 | 50 (0,14 %) | 1,00 s |
| 2 | 7,47 s | 3,10 s | 35 679 | 0 | 61 (0,17 %) | 1,04 s |
| 3 | 8,72 s | 3,14 s | 34 885 | 0 | 63 (0,18 %) | 1,01 s |
| **Moyenne ± σ** | **7,72 ± 0,90 s** | **3,27 ± 0,25 s** | | **0** | **58 ± 7** | max 1,04 s |

- Aucune requête en échec ; les requêtes envoyées à web2 avant sa détection sont renvoyées par HAProxy vers un autre serveur
  après le `timeout connect` (1 s), d'où des requêtes lentes d'environ 1 s mais réussies.
- Détection : 6,98 à 8,72 s, sous la limite de 10 s (BNF2) mais avec une marge de 1,3 s dans le pire cas. L'étendue observée est plus large
  que l'estimation théorique (5 à 7 s) ; la cause n'a pas été isolée (hypothèses : charge CPU qui retarde les contrôles, délai d'arrêt du
  conteneur compté dans la mesure, sondage de `watch_web.sh` toutes les ~0,3 s).
- Le nombre de requêtes lentes dépend du générateur de charge (boucle fermée : un worker bloqué 1 s n'envoie pas d'autre requête).
- `measure.sh` (une requête toutes les ~0,6 s sous charge) est trop espacé pour compter les pertes en P3 : un premier essai
  affichait 0 erreur sans qu'aucune requête n'ait touché web2 pendant la fenêtre de détection.

## Capture VRRP (Wireshark, panne de LB1 puis retour)

- Annonces de LB1 (10.0.2.11, priorité 101, VRRPv2, intervalle 1 s) reçues toutes les ~1,000 s.
- Après la dernière annonce de LB1 : silence de **3,610 s**, puis première annonce de LB2 (10.0.2.12, priorité 100) = prise de la VIP.
- Valeur théorique : Master_Down_Interval = 3 × 1 s + (256 − 100)/256 × 1 s = **3,61 s** : la capture confirme la formule, et les 4 mesures
  par requêtes (3,65 ± 0,15 s) sont cohérentes avec elle.
- Au retour de LB1 : annonce de priorité 101 reçue 0,30 s après la dernière annonce de LB2, qui repasse en secours (pas de seconde coupure).
- Remarque : `docker stop lb1` met ~10 s à arrêter réellement Keepalived (le conteneur est tué au bout du délai de 10 s par défaut) :
  l'heure affichée par `fail_lb.sh` n'est donc pas le début de la coupure ; utiliser la dernière annonce capturée, ou
  `docker kill lb1` pour une panne immédiate (validé sur 3 essais, voir P2).
- Sécurité : avec `auth_type PASS`, le mot de passe VRRP est lisible en clair dans la capture (octets du champ d'authentification).
  Protège contre une interférence accidentelle, pas contre un attaquant présent sur le segment réseau ; le réseau LB doit rester privé.
  Le mot de passe est désormais fourni par `ha/.env` (exclu de Git).
- Le fichier `.pcap` n'est pas dans le dépôt (il contient le mot de passe de test en clair) : il est sur le Drive de l'équipe.

## Split-brain (coupure du lien VRRP entre LB1 et LB2, les deux restent allumés)

Méthode : `split_brain.sh start` bloque le protocole VRRP (112) en entrée sur LB1 et LB2 (iptables) ; `split_brain.sh stop` rétablit.

- Après la coupure : **LB1 et LB2 portent tous les deux la VIP 10.0.2.10** (`vip.sh`) ; LB2, ne recevant plus d'annonces, passe MASTER et envoie des ARP gratuits.
- Disponibilité pendant le split-brain : 169 requêtes, **0 erreur** (100 %). Les deux répartiteurs servent les mêmes serveurs web sans état partagé :
  pour du HTTP sans état, le split-brain est ici sans conséquence visible. `measure.sh` ne dit pas quel LB a répondu.
- Rétablissement du lien : LB2 reçoit une annonce de priorité 101 (« Master received advert from 10.0.2.11 with higher priority 101, ours 100 »),
  passe en BACKUP et retire la VIP, sans intervention ; une seule machine porte la VIP au contrôle suivant (moins de 6 s après `stop` ; durée exacte non chronométrée).
- Limites : avec un service à état (sessions, stick tables, NAT, base de données), deux maîtres simultanés seraient dangereux ;
  sur un réseau réel, des ARP contradictoires peuvent faire alterner les clients entre les deux machines. Aucune correction prévue (hors périmètre du projet) ;
  pistes : lien de heartbeat redondant, fencing, vérification de l'accès à la passerelle.

## Environnement intégré (socle du bloc A + ha/ : lb1/lb2 avec HAProxy + Keepalived, clients derrière le pare-feu fw)

Mesure depuis client1 (10.0.1.21) vers la VIP 10.0.2.10 à travers fw, `measure.sh` (timeout 0,4 s, requête `/whoami`). Configuration HAProxy : `ha/haproxy.cfg`
(copie adaptée de celle du bloc B : bind :80, `GET /health`, serveurs en IP fixes, `timeout connect 1s`, `timeout check 1s`, `fastinter 1s`, `retries 2`, `option redispatch`).

| Essai | Essais | Résultat (moy ± σ) | Pire cas | Requêtes perdues (moy) |
|---|---|---|---|---|
| Plantage immédiat de LB1 (`docker kill lb1`) | 2,91 / 3,59 / 3,49 s | **3,33 ± 0,37 s** | 3,59 s | 3,7 |
| HAProxy tué sur LB1 (machine allumée) | 4,61 / **5,22** / 3,07 s | **4,30 ± 1,11 s** | **5,22 s (> 5 s)** | 10,3 ± 3,1 |
| web2 arrêté (P1) : détection | 5,87 / 6,04 / 7,19 s | **6,37 ± 0,72 s** | 7,19 s | 5,3 ± 0,6 |
| web2 redémarré (P4) : réintégration | 2,07 / 2,29 / 3,06 s | **2,47 ± 0,52 s** | 3,06 s | |

- La VIP bascule dans les deux sens à chaque essai (`vip.sh` : lb1 → lb2 → lb1) ; une seule coupure par essai, aucune au retour de LB1
  (les routes de lb1 redémarré sont réinstallées par netagent).
- **HAProxy tué : 1 essai sur 3 dépasse 5 s (5,22 s)**, BNF2 non respecté dans ce cas. La dispersion (3,07 à 5,22 s, soit ~2 s) correspond à la période du
  contrôle `chk_haproxy` (`interval 2`) : la panne n'est vue qu'au prochain passage du script, entre 0 et 2 s après le plantage ; `measure.sh`
  ajoute jusqu'à ~1 s d'imprécision (timeout 0,4 s, `docker exec`). Les 3 essais du kit isolé (4,47 / 4,33 / 4,56 s) étaient plus resserrés par hasard.
  Correction appliquée : `interval 1` dans `ha/lb/keepalived.conf.tpl` (résultats ci-dessous).
- P1 : détection 5,9 à 7,2 s, conforme à l'estimation théorique (5 à 7 s) ; réintégration ~2,5 s (kit isolé : 7,36 s et 3,13 s).
- Contournements nécessaires sur Docker Engine (Linux/WSL) : `sudo sysctl -w net.bridge.bridge-nf-call-iptables=0`
  (sinon les réponses de lb1 vers les clients sont perdues à cause des règles DROP de la table raw), et construction des images du bloc A une par une
  (`deploy.sh` échouait sur Docker 29 avec « image p9/web:1.0 already exists » ; corrigé par le bloc A).

### Essai `chk_haproxy interval 1` (au lieu de `interval 2`), HAProxy tué sur LB1, environnement intégré

| Configuration | Essais | Coupure (moy ± σ) | Pire cas | Requêtes perdues (moy ± σ) |
|---|---|---|---|---|
| `interval 2` | 4,61 / 5,22 / 3,07 s | 4,30 ± 1,11 s | 5,22 s (> 5 s) | 10,3 ± 3,1 |
| `interval 1` | 4,54 / 4,11 / 3,44 s | **4,03 ± 0,55 s** | **4,54 s** | 9,7 ± 1,5 |

- Le pire cas baisse de ~0,7 s et la dispersion est divisée par deux (étendue 1,1 s au lieu de 2,1 s), ce qui va dans le sens attendu (contrôle plus fréquent).
  La moyenne ne baisse que de 0,27 s, dans le bruit de 3 essais : ne pas conclure plus que cela. BNF2 est respecté sur les 3 essais, avec une marge de 0,46 s sur le pire cas.
- Essais 4 à 6 avec `interval 1` : 4,17 / 4,71 / 3,95 s (10 / 11 / 9 requêtes perdues). Sur les **6 essais** `interval 1` : **4,15 ± 0,45 s**, pire cas **4,71 s**,
  perdues 9,8 ± 1,2 ; les 6 essais respectent BNF2 (marge de 0,29 s sur le pire cas), contre 1 essai sur 3 au-dessus de 5 s avec `interval 2`.
  (Vérification de la valeur active : `docker exec lb1 grep -n interval /etc/keepalived/keepalived.conf`.)
- Les fichiers CSV de la série `interval 2` (`P2haproxy_int_*.csv`) ont été écrasés par la série `interval 1` ; seuls les résultats de `analyze.sh` de la série `interval 2` subsistent.

### P3 sur l'environnement intégré : web2 arrêté pendant un pic de charge (10 workers curl en boucle depuis client1, 70 s ; panne ~16 s après le début)

| Essai | Détection | Réintégration | Requêtes | Erreurs | Lentes (> 0,9 s) | Plus lente |
|---|---|---|---|---|---|---|
| Témoin (sans panne, 40 s) | – | – | 31 173 | 0 | 0 | 0,01 s |
| 1 | 5,00 s | 3,99 s | 45 915 | 0 | 40 (0,09 %) | 1,01 s |
| 2 | 6,67 s | 4,66 s | 45 560 | 0 | 60 (0,13 %) | 1,01 s |
| 3 | 6,85 s | 3,39 s | 45 058 | 0 | 61 (0,14 %) | 1,02 s |
| **Moyenne ± σ** | **6,17 ± 1,02 s** | **4,01 ± 0,63 s** | | **0** | **54 ± 12** | max 1,02 s |

- Aucune requête en échec sur ~136 500 requêtes au total (3 essais, panne de web2 incluse) ; les requêtes envoyées à web2 avant sa détection sont renvoyées par HAProxy après `timeout connect 1s`
  (requêtes lentes d'environ 1 s). Détection sous la limite de 10 s dans les 3 essais.
- Détection sous charge (6,17 ± 1,02 s) du même ordre que sans charge dans le même environnement (P1 : 6,37 ± 0,72 s) : la charge ne semble pas la dégrader.
  La réintégration sous charge (4,0 s) est plus longue qu'en P1 sans charge (2,5 s) ; cause non isolée.
  Kit isolé pour mémoire : détection 7,72 ± 0,90 s, réintégration 3,27 s, 58 ± 7 requêtes lentes.

## Validation finale après fusion dans main

Déploiement complet par `bash infra/deploy.sh v1` (images construites une par une, bloc `ha/` lancé) : test d'infrastructure
`bash infra/scripts/test_infra.sh v1` : 34 vérifications OK, 0 échec ; la VIP est portée par lb1.
Un essai de chaque type sur la branche fusionnée :

| Test | Résultat | Critère |
|---|---|---|
| Plantage de lb1 (`docker kill`) | 1 coupure de 3,67 s, 4 requêtes perdues (`results/final_P2kill_1.csv`) | reprise de la VIP ≤ 5 s : respecté |
| HAProxy arrêté sur lb1 | critère respecté ; valeurs du même ordre que les séries précédentes (3,4 à 4,7 s avec `interval 1`) | reprise de la VIP ≤ 5 s |
| web2 arrêté puis relancé | critère respecté ; valeurs du même ordre que les séries précédentes (détection 5,9 à 7,2 s) | détection ≤ 10 s |
| web2 arrêté sous charge (10 clients, 70 s) | 47 754 requêtes, 0 erreur, 60 lentes (> 0,9 s), temps maximal 1,01 s | service disponible : respecté |

Les valeurs détaillées de ces essais de contrôle ne sont pas reportées : elles sont cohérentes avec les séries ci-dessus.

Note : les fichiers `results/kit-isole/P2kill_V1_1.csv` et `results/P2haproxy_int_1.csv` ont été écrasés par une mesure ultérieure ; les valeurs de ces deux essais (4,25 s et 4,61 s) proviennent de la sortie de `analyze.sh` relevée au moment du test.
