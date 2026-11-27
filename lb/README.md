# Bloc B : Load balancing (HAProxy)

**Responsable : membre B** · Voir le [README principal](../README.md), section 11, pour le contrat d'interface.

## À déposer ici
- `haproxy.cfg` : frontend, backend, `GET /health` (`inter 2s fall 3 rise 2`), `retries`, `option redispatch`, `/stats` protégée sur `:8404`, socket admin, `server-state-file`, lignes `# BEGIN-SERVERS` / `# END-SERVERS`
- les 4 variantes : `roundrobin`, `leastconn`, `source`, pondérée
- `set_strategy.sh` : `./set_strategy.sh leastconn`
- `docker-compose.yml` : lb1 et lb2 sur les réseaux externes `net_lb` et `net_web` (exemple dans le README principal, section 11.1)
- tableau et graphique comparant les stratégies, captures Wireshark annotées

## Serveurs à déclarer
```
# BEGIN-SERVERS
server web1 10.0.3.21:80 check
server web2 10.0.3.22:80 check
server web3 10.0.3.23:80 check
# END-SERVERS
```
Chaque serveur répond à `/whoami` et renvoie l'en-tête `X-Server`, ce qui permet de compter la répartition.
