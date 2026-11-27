# Pare-feu / routeur inter-zones (iptables, filtrage stateful)
FROM alpine:3.20
RUN apk add --no-cache iptables iproute2 tcpdump
COPY rules.sh /fw/rules.sh
RUN chmod +x /fw/rules.sh
# Applique les règles du mode demandé ($MODE) puis reste actif
CMD ["sh", "-c", "/fw/rules.sh \"${MODE:-v0}\"; trap 'exit 0' TERM INT; sleep infinity & wait"]
