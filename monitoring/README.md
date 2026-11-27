# Bloc E : Supervision (Prometheus, Grafana)

**Responsable : membre E** · Voir le [README principal](../README.md), section 11.1, pour le compose d'exemple.

## À déposer ici
- `docker-compose.yml` : prometheus `10.0.4.31` et grafana `10.0.4.32` sur le réseau externe `net_sup`
- `prometheus.yml` et `targets/web.json` (fichier de cibles modifié par `scale.sh`)
- tableau de bord Grafana en JSON, seuils d'alerte

## Cibles
| Cible | Contenu |
| ----- | ------- |
| `10.0.3.21:9113`, `10.0.3.22:9113`, `10.0.3.23:9113` | exporters Nginx |
| `10.0.2.11:8404`, `10.0.2.12:8404` | statistiques HAProxy |

Le pare-feu n'autorise ces flux que depuis `10.0.4.31` : Prometheus doit avoir exactement cette adresse.
