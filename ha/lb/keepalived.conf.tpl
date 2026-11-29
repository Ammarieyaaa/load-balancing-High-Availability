global_defs {
    script_user root
    enable_script_security
}

vrrp_script chk_haproxy {
    script "/usr/local/bin/chk_haproxy.sh"
    interval 1
    weight -20
}

vrrp_instance VI_1 {
    state ${STATE}
    interface ${IFACE}
    virtual_router_id 51
    priority ${PRIORITY}
    advert_int 1
    authentication {
        auth_type PASS
        auth_pass ${AUTH_PASS}
    }
    # unicast : plus fiable que le multicast entre conteneurs Docker
    unicast_src_ip ${MY_IP}
    unicast_peer {
        ${PEER_IP}
    }
    virtual_ipaddress {
        10.0.2.10/24
    }
    track_script {
        chk_haproxy
    }
}
