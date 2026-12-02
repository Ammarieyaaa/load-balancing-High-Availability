#!/usr/bin/env bash
# =============================================================================
# demo_video.sh - partie A de la vidéo d'installation (0:00 à 3:00)
#
#   bash infra/scripts/demo_video.sh            mode automatique (minuté, environ 3 min)
#   bash infra/scripts/demo_video.sh --manuel   on avance avec la touche Entrée
#
# Avant d'enregistrer :
#   - images déjà construites (un premier "bash infra/deploy.sh v1" suffit)
#   - ha/.env et monitoring/.env présents (cp ha/.env.example ha/.env, idem monitoring)
#   - terminal en plein écran, police assez grande (au moins 16 pt), 110 colonnes environ
# Le script détruit l'environnement AVANT de commencer, pour montrer un
# déploiement depuis zéro. Lancer l'enregistrement quand le titre s'affiche.
# =============================================================================
export MSYS_NO_PATHCONV=1
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "$ROOT"

MANUEL=0; [ "${1:-}" = "--manuel" ] && MANUEL=1

# --- Mise en forme -------------------------------------------------------------
B=$'\033[1m'; D=$'\033[2m'; R=$'\033[0m'
BLEU=$'\033[1;34m'; VERT=$'\033[1;32m'; ROUGE=$'\033[1;31m'; JAUNE=$'\033[1;33m'; CYAN=$'\033[1;36m'

pause() {   # pause <secondes en mode automatique>
    if [ "$MANUEL" = 1 ]; then read -r -s -p "" _; else sleep "$1"; fi
}
titre() {   # bandeau de chapitre
    clear
    printf '%s\n' "${BLEU}════════════════════════════════════════════════════════════════════════════════${R}"
    printf '%s  %s%s\n' "${BLEU}" "$1" "${R}"
    printf '%s\n\n' "${BLEU}════════════════════════════════════════════════════════════════════════════════${R}"
}
dire() {    # texte d'explication, affiché progressivement
    printf '%s▶ %s%s\n' "${JAUNE}" "$1" "${R}"
}
taper() {   # affiche la commande comme si on la tapait, puis l'exécute
    printf '\n%s$%s ' "${VERT}" "${R}"
    local s="$1" i
    for ((i=0; i<${#s}; i++)); do printf '%s' "${s:i:1}"; sleep 0.03; done
    printf '\n'; sleep 0.4
    eval "$1"
}

# --- Préparation (hors caméra) ---------------------------------------------------
for f in ha/.env monitoring/.env; do
    [ -f "$f" ] || { echo "Il manque $f (cp ${f}.example $f)"; exit 1; }
done
docker image inspect p9/web:1.0 >/dev/null 2>&1 || { echo "Images absentes : lancer d'abord bash infra/deploy.sh v1"; exit 1; }
echo "Préparation : suppression de l'environnement existant..."
bash infra/destroy.sh >/dev/null 2>&1

# =============================================================================
# 0:00 - Titre
# =============================================================================
titre "Projet 9 : Équilibrage de charge et haute disponibilité des services réseau"
printf '%s\n\n' "   ${B}Partie A : infrastructure, réseau et service web${R}"
printf '%s\n' "   HAProxy · Keepalived/VRRP · Nginx · Docker · Prometheus · Grafana"
pause 5

# =============================================================================
# 0:06 - Le problème : V0
# =============================================================================
titre "1. Le problème : un serveur unique = point unique de défaillance (SPOF)"
cat <<EOF
   ${B}V0 - architecture de référence${R}

        ┌──────────────┐                        ┌──────────────┐
        │   client1    │ ───── HTTP :80 ──────► │     web1     │
        │  10.0.1.21   │      accès direct      │  10.0.3.21   │
        └──────────────┘                        └──────────────┘
                                                  ${ROUGE}✗ panne = service arrêté${R}
EOF
echo
pause 3
dire "Un seul serveur : s'il tombe en panne ou doit être mis à jour, le service s'arrête pour tous."
pause 4
dire "Sa capacité est aussi limitée à celle d'une seule machine."
pause 4

# =============================================================================
# 0:20 - La solution : V1
# =============================================================================
titre "2. La solution : V1, 4 zones isolées par un pare-feu"
cat <<EOF
   ${CYAN}net_clients 10.0.1.0/24${R}     client1 .21    client2 .22
                                     │
                          ┌──────────┴──────────┐
                          │   ${B}fw${R}  (.254 partout)  │  pare-feu : tout refusé par défaut
                          └──┬───────────────┬──┘
   ${CYAN}net_lb 10.0.2.0/24${R}        │               │                ${CYAN}net_sup 10.0.4.0/24${R}
       ${B}VIP 10.0.2.10${R} ◄───────┘               └───────► prometheus .31  grafana .32
      lb1 .11  ◄─VRRP─►  lb2 .12                             admin .40 (SSH par clé)
      HAProxy + Keepalived
          │            │
   ${CYAN}net_web 10.0.3.0/24${R}
      web1 .21     web2 .22     web3 .23     (web4 à web10 : .24 à .30 avec scale.sh)
      nginx :80 · sshd :22 · exporter :9113
EOF
echo
pause 4
dire "3 serveurs web derrière 2 répartiteurs HAProxy : si un serveur tombe, il est retiré du service."
pause 5
dire "Keepalived porte une adresse virtuelle, la VIP : si lb1 tombe, lb2 la reprend."
pause 5
dire "Les clients ne connaissent que la VIP : le pare-feu leur interdit l'accès direct aux serveurs."
pause 5
dire "Tout est en conteneurs Docker et se déploie en une seule commande."
pause 5

# =============================================================================
# 1:00 - Déploiement
# =============================================================================
titre "3. Déploiement de V1 en une commande"
dire "deploy.sh vérifie Docker, prépare les images et les clés SSH, crée les 4 réseaux,"
dire "démarre le pare-feu et les serveurs web, puis les blocs ha/ (lb1, lb2) et monitoring/."
pause 3
taper "bash infra/deploy.sh v1 --no-build"
pause 4

titre "4. Les conteneurs déployés"
taper "docker ps --format 'table {{.Names}}\t{{.Status}}' | sort"
pause 5

# =============================================================================
# 1:50 - Vérification automatique
# =============================================================================
titre "5. Vérification automatique du socle"
dire "test_infra.sh vérifie les réseaux, le service web, le routage, le filtrage et le SSH."
sleep 3   # laisser le temps aux répartiteurs de prendre la VIP
taper "bash infra/scripts/test_infra.sh v1"
pause 5

# =============================================================================
# 2:45 - Démonstration du filtrage
# =============================================================================
titre "6. Le client passe obligatoirement par la VIP"
dire "Accès direct à web1 : bloqué par le pare-feu."
taper "docker exec client1 curl -s -m 3 http://10.0.3.21/whoami || echo '${ROUGE}✗ bloqué (délai dépassé)${R}'"
pause 2
dire "Accès par la VIP : les requêtes sont réparties sur les 3 serveurs."
taper "for i in 1 2 3 4 5 6; do docker exec client1 curl -s http://10.0.2.10/whoami; done"
pause 3

titre "Partie A : socle prêt"
printf '   %s✔%s 4 zones réseau, pare-feu, routage automatique\n' "$VERT" "$R"
printf '   %s✔%s 3 serveurs web supervisés, SSH par clé uniquement\n' "$VERT" "$R"
printf '   %s✔%s accès client uniquement par la VIP 10.0.2.10\n\n' "$VERT" "$R"
printf '   %sSuite : la répartition de charge avec HAProxy (partie B)%s\n' "$B" "$R"
pause 3
