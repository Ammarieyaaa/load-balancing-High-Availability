# Bloc D : Scaling manuel (scale.sh)

**Responsable : membre D** · Voir le [README principal](../README.md), section 11.2, pour la commande testée qui crée un serveur web.

## À déposer ici
- `scale.sh add webN` et `scale.sh remove webN` : pré-vérifications (nom, adresse dans le pool `10.0.3.24` à `.30`), création du conteneur et de son exporter, contrôle de `/health`, cible Prometheus dans `monitoring/targets/web.json`, reload gracieux de lb2 puis lb1, rollback
- retrait : au moins 2 autres serveurs UP, DRAIN, attente de 0 connexion (60 s au maximum), MAINT, retrait de la ligne entre `# BEGIN-SERVERS` et `# END-SERVERS`, arrêt du conteneur
- scripts des scénarios C4 et C5, 3 répétitions chacun

## Bon à savoir
- Le fichier `/download/big.bin` (20 Mo à 512 ko/s, environ 40 s) de chaque serveur sert à tester la vidange du scénario C5.
- `bash infra/destroy.sh` supprime automatiquement les serveurs web4 à web10.
