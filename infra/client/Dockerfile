# Image des clients de test et du poste d'administration
FROM alpine:3.20

RUN apk add --no-cache bash coreutils curl wrk iperf3 iproute2 \
        openssh-client tcpdump procps

COPY entrypoint.sh /usr/local/bin/p9-entrypoint.sh
RUN chmod +x /usr/local/bin/p9-entrypoint.sh

ENTRYPOINT ["/usr/local/bin/p9-entrypoint.sh"]
CMD ["sleep", "infinity"]
