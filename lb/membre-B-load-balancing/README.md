# Load Balancing HTTP avec HAProxy, Nginx et Docker

Répartiteur de charge **HAProxy** placé devant trois serveurs web **Nginx**, orchestré avec **Docker Compose**.

> **Projet 9** : Load Balancing HTTP, répartition de charge, supervision et administration.

![Interface de supervision HAProxy Stats](captures/haproxy-stats.png)

---

## Architecture

Un point d'entrée unique (HAProxy, port `8080`) distribue les requêtes vers trois serveurs Nginx (`web1`, `web2`, `web3`) sur un réseau Docker dédié. L'interface de supervision est exposée sur le port `8404`.

## Démarrage rapide

```bash
docker compose -f docker/docker-compose.yml up -d
curl -i http://localhost:8080
```

## Stratégies de répartition

Quatre stratégies sont disponibles : **Round Robin**, **Least Connections**, **Source** (hachage d'IP) et **Weighted Round Robin**. Un script permet de basculer de l'une à l'autre après validation de la configuration :

```bash
./set_strategy.sh {roundrobin|leastconn|source|weighted}
```

## Tolérance aux pannes

Des health checks HTTP sur `/health/` détectent automatiquement les serveurs défaillants et les réintègrent une fois rétablis.

## Supervision et administration

- **HAProxy Stats** : tableau de bord protégé par authentification (`http://localhost:8404/stats`).
- **Admin Socket** : administration de HAProxy en ligne de commande, locale au conteneur.
- **Server State File** : conservation de l'état des serveurs lors d'un redémarrage.

## Benchmarks et analyse réseau

Des tests de charge avec `wrk` (scénarios FAST et SLOW) comparent les quatre stratégies : `leastconn` se montre la plus régulière, notamment face à un serveur ralenti. Wireshark a servi à vérifier les requêtes de health check au niveau réseau.

## Sécurité

Les identifiants fournis sont destinés à la démonstration uniquement. En dehors d'un environnement de test, utiliser un mot de passe robuste hors du dépôt et restreindre l'accès au port `8404`.
