# Agent de routage : écoute les événements Docker et installe les routes
# statiques vers le pare-feu dans chaque conteneur des zones du projet.
FROM docker:27-cli
RUN apk add --no-cache iproute2 util-linux-misc
COPY netagent.sh /netagent.sh
RUN chmod +x /netagent.sh
ENTRYPOINT ["/netagent.sh"]
