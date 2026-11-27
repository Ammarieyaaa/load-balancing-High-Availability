#!/bin/sh
# Si une clé privée est montée (poste admin), on la recopie avec des droits
# corrects : ssh refuse une clé lisible par tous.
if [ -f /run/keys/id_ed25519 ]; then
    install -d -m 700 /root/.ssh
    install -m 600 /run/keys/id_ed25519 /root/.ssh/id_ed25519
    printf 'Host 10.0.*\n  User admin\n  StrictHostKeyChecking accept-new\n  UserKnownHostsFile /root/.ssh/known_hosts\n' > /root/.ssh/config
    chmod 600 /root/.ssh/config
fi
exec "$@"
