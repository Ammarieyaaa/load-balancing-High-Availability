# Schéma réseau du projet 9

## Vue d'ensemble (V1)

```
                       ZONE CLIENTS  net_clients  10.0.1.0/24
              ┌──────────────┐        ┌──────────────┐
              │ client1 .21  │        │ client2 .22  │
              └──────┬───────┘        └──────┬───────┘
                     └──────────┬────────────┘
                                │ 10.0.1.254
                   ┌────────────┴─────────────┐
                   │            fw            │  pare-feu / routeur inter-zones
                   │ iptables, FORWARD = DROP │  (seul passage entre zones)
                   └──┬─────────────┬──────┬──┘
           10.0.2.254 │  10.0.3.254 │      │ 10.0.4.254
 ZONE LB net_lb       │             │      │      ZONE SUPERVISION net_sup 10.0.4.0/24
 10.0.2.0/24          │             │      │   ┌───────────────┐ ┌─────────────┐ ┌──────────┐
   ┌──────────────────┴──────┐      │      └───┤ prometheus .31│ │ grafana .32 │ │ admin .40│
   │      VIP 10.0.2.10      │      │          └───────────────┘ └─────────────┘ └──────────┘
   │ ┌──────────┐ ┌──────────┐      │
   │ │ lb1 .11  │ │ lb2 .12  │ VRRP │
   │ │ HAProxy  │ │ HAProxy  │◄────►│
   │ │keepalived│ │keepalived│      │
   │ └────┬─────┘ └────┬─────┘      │
   └──────┼────────────┼────────────┘
     .3.11│       .3.12│            │
 ZONE WEB net_web 10.0.3.0/24       │
   ┌──────┴────────────┴────────────┴──────────────────────────┐
   │ ┌──────────┐ ┌──────────┐ ┌──────────┐  ┌ ─ ─ ─ ─ ─ ─ ┐   │
   │ │ web1 .21 │ │ web2 .22 │ │ web3 .23 │    web4 .24 ...     │
   │ │ nginx:80 │ │ nginx:80 │ │ nginx:80 │  │ (scale.sh)  │   │
   │ │ sshd:22  │ │ sshd:22  │ │ sshd:22  │   ─ ─ ─ ─ ─ ─ ─    │
   │ │ exp:9113 │ │ exp:9113 │ │ exp:9113 │                    │
   │ └──────────┘ └──────────┘ └──────────┘                    │
   └───────────────────────────────────────────────────────────┘
```

En **V0**, seuls `client1`, `fw`, `web1` (+ exporter) et `admin` sont déployés ; le pare-feu autorise alors `client1 → 10.0.3.21:80` directement.

## Flux autorisés par le pare-feu

| # | Source | Destination | Port | Mode | Rôle |
| - | ------ | ----------- | ---- | ---- | ---- |
| 1 | 10.0.1.0/24 (clients) | 10.0.3.21 (web1) | TCP 80 | V0 | accès direct de référence |
| 2 | 10.0.1.0/24 (clients) | 10.0.2.10 (VIP) | TCP 80 | V1 | service publié |
| 3 | 10.0.1.0/24 (clients) | 10.0.3.0/24 (web) | TCP 5201 | V0, V1 | iperf3 (campagne C3), désactivable |
| 4 | 10.0.4.31 (prometheus) | 10.0.2.0/24 (lb) | TCP 8404 | V0, V1 | statistiques HAProxy |
| 5 | 10.0.4.31 (prometheus) | 10.0.3.0/24 (web) | TCP 9113 | V0, V1 | exporters Nginx |
| 6 | 10.0.4.40 (admin) | 10.0.2.0/24, 10.0.3.0/24 | TCP 22 | V0, V1 | administration SSH par clé |
| 7 | toutes | toutes | ICMP echo | V0, V1 | diagnostic |
| - | réponses (ESTABLISHED, RELATED) | | | V0, V1 | filtrage stateful |
| - | tout le reste | | | | **refusé** |

Le trafic HAProxy → serveurs web (health checks et requêtes) ne traverse pas le pare-feu : les répartiteurs ont une patte directement dans `net_web`.
