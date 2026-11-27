# Bloc C : Haute disponibilité et pannes (Keepalived / VRRP)

**Responsable : membre C** · Voir le [README principal](../README.md), section 11, pour le contrat d'interface.

## À déposer ici
- `keepalived_lb1.conf` (MASTER, priorité 101) et `keepalived_lb2.conf` (BACKUP, priorité 100) : `advert_int 1`, authentification, `vrrp_script chk_haproxy` avec `weight -20`, VIP `10.0.2.10/24`
- `fail_web.sh`, `fail_lb.sh`, `restore.sh`
- tableaux des temps de basculement et des requêtes perdues (pannes P1 à P4), captures VRRP, test du split-brain

## Bon à savoir
- Les conteneurs lb1 et lb2 ont besoin de `cap_add: [NET_ADMIN, NET_RAW]` pour poser la VIP et émettre les annonces VRRP.
- Après un `docker restart lb1`, les routes sont réinstallées automatiquement par `netagent` (rien à faire).
- **Windows : ne montez pas `keepalived.conf` avec un volume.** Un fichier monté depuis Windows apparaît avec les droits 777 et Keepalived le refuse (« Configuration file ... is not a regular non-executable file - skipping »), puis s'arrête. Copiez plutôt le fichier dans l'image (`COPY keepalived_lb1.conf /etc/keepalived/keepalived.conf` puis `RUN chmod 644 /etc/keepalived/keepalived.conf`).
- Testé avec le socle : une bascule VRRP de lb1 vers lb2, puis le retour, fonctionne à travers le pare-feu. Il faut `cap_add: [NET_ADMIN, NET_RAW]` sur lb1 et lb2, et fixer `interface_name: eth0` pour `net_lb` dans le compose (Docker 28 et plus), afin que `interface eth0` dans `keepalived.conf` désigne bien la patte de la VIP.
- Pour mesurer les requêtes perdues : `docker exec client1 sh -c 'while true; do echo "$(date +%s.%N),$(curl -s -m 1 -o /dev/null -w %{http_code} http://10.0.2.10/whoami)"; sleep 0.1; done'`
