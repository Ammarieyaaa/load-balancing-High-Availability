# Bloc E : Campagnes de performance

**Responsable : membre E**

## À déposer ici
- `load_C1.sh` à `load_C3.sh` (wrk ou k6, curl, iperf3), avec des paramètres identiques pour V0 et V1
- CSV bruts nommés `<scenario>_<version>_<run>.csv`, colonnes `horodatage,requetes,erreurs,latence`
- graphiques : débit, latence moyenne et p95, taux d'erreur, disponibilité, point de saturation

## Cibles
- V0 : `http://10.0.3.21/` depuis client1 (`bash infra/deploy.sh v0`)
- V1 : `http://10.0.2.10/` depuis client1 et client2 (`bash infra/deploy.sh v1`)
- `wrk` et `iperf3` sont déjà installés dans les clients : `docker exec client1 wrk -t2 -c50 -d30s http://10.0.2.10/`
