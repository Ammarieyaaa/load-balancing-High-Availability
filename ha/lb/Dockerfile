FROM haproxy:2.8
USER root
RUN apt-get update && apt-get install -y --no-install-recommends \
      keepalived iproute2 iputils-ping curl tcpdump iptables gettext-base procps \
    && rm -rf /var/lib/apt/lists/* \
    && mkdir -p /var/lib/haproxy
COPY keepalived.conf.tpl /etc/keepalived/keepalived.conf.tpl
COPY entrypoint.sh /entrypoint.sh
COPY chk_haproxy.sh /usr/local/bin/chk_haproxy.sh
RUN chmod 755 /entrypoint.sh /usr/local/bin/chk_haproxy.sh
ENTRYPOINT ["/entrypoint.sh"]
