#!/bin/bash

ZONES_PATH="/var/lib/bind/zones"

usage()
{
    cat << USAGE >&2
Brug (Interaktiv):
    ./bind9-master-slave.sh

Brug (Direkte flags):
    ./bind9-master-slave.sh --mode <master|slave> --zone <domæne> [yderligere parametre]

Parametre:
    --mode master    --zone <domæne> --slave-ip <IP>      Opsæt som Master server
    --mode slave     --zone <domæne> --master-ip <IP>     Opsæt som Slave server
    -h, --help                                            Vis denne hjælp
USAGE
    exit 1
}

# Parse parametre (hvis man sender dem med direkte)
while [ "${1:-}" != "" ]; do
    case "$1" in
        --mode )
            shift
            MODE=$1
            ;;
        --zone )
            shift
            DOMAIN=$1
            ;;
        --slave-ip )
            shift
            SLAVE_IP=$1
            ;;
        --master-ip )
            shift
            MASTER_IP=$1
            ;;
        -h | --help | * )
            usage
            ;;
    esac
    shift
done

# --- INTERAKTIV SPØRGE-RUNDE ---
# Hvis der ikke er givet parametre med fra start, spørger vi brugeren
if [[ -z "$MODE" ]]; then
    echo "================================================================"
    echo "          Bind9 Master/Slave Auto-Installer"
    echo "================================================================"
    echo ""
    
    # Spørg om Mode
    while [[ "$MODE" != "master" && "$MODE" != "slave" ]]; do
        read -p "Skal denne server køre som [master] eller [slave]? " MODE
        MODE=$(echo "$MODE" | tr '[:upper:]' '[:lower:]') # Gør til små bogstaver
    done

    # Spørg om Domæne
    while [[ -z "$DOMAIN" ]]; do
        read -p "Indtast dit domænenavn (f.eks. mitdomaene.local): " DOMAIN
    done

    # Spørg om IPs baseret på den valgte rolle
    if [[ "$MODE" == "master" ]]; then
        while [[ -z "$SLAVE_IP" ]]; do
            read -p "Indtast IP-adressen på din kommende SLAVE-server: " SLAVE_IP
        done
    elif [[ "$MODE" == "slave" ]]; then
        while [[ -z "$MASTER_IP" ]]; do
            read -p "Indtast IP-adressen på din eksisterende MASTER-server: " MASTER_IP
        done
    fi
    echo ""
    echo "-> Starter konfigurationen af Bind9 som $MODE..."
    echo "================================================================"
fi

# Dobbelt-tjek af validering (hvis scriptet blev kørt med ukomplette flags)
if [[ "$MODE" == "master" && -z "$SLAVE_IP" ]]; then
    echo "Fejl: Master kræver en slave-IP."
    exit 1
fi
if [[ "$MODE" == "slave" && -z "$MASTER_IP" ]]; then
    echo "Fejl: Slave kræver en master-IP."
    exit 1
fi

# Detekter distribution
DISTRO=""
get_distro()
{
    if [[ -e /etc/debian_version ]]; then
        VERSION=$(cat /etc/debian_version | awk -F'.' '{print $1}')
        [[ $VERSION -ge 10 ]] && DISTRO="debian" || DISTRO="debian-old"
    fi
    if [[ -e /etc/lsb-release ]]; then DISTRO="ubuntu"; fi
}
get_distro

if [[ "$DISTRO" != "ubuntu" && "$DISTRO" != "debian" && "$DISTRO" != "debian-old" ]]; then
    echo "Kun Ubuntu og Debian er understøttet."
    exit 1
fi

# Installerer Bind9 pakker
setup_bind9()
{
    case "$DISTRO" in
        "debian-old" )
            apt -y update && apt -y install bind9 procps resolvconf
            sed -i 's/OPTIONS=.*/OPTIONS="-u bind -4"/' /etc/default/named
            systemctl enable --now named-resolvconf
            ;;
        "ubuntu"|"debian" )
            apt -y update && apt -y install bind9 bind9-dnsutils iproute2 resolvconf
            if [[ -f /etc/default/named ]]; then
                sed -i 's/OPTIONS=.*/OPTIONS="-4 -u bind"/' /etc/default/named
            else
                sed -i 's/OPTIONS=.*/OPTIONS="-4 -u bind"/' /etc/default/bind9
            fi
            systemctl enable --now bind9-resolvconf
            ;;
    esac

    [[ ! -d "$ZONES_PATH" ]] && mkdir -p $ZONES_PATH && chown bind:bind $ZONES_PATH

    # Options opsætning
    cat << EOF > /etc/bind/named.conf.options
options {
    directory "/var/cache/bind";
    recursion yes;
    listen-on port 53 { any; };
    forwarders { 8.8.8.8; 8.8.4.4; };
    allow-query { any; };
};
EOF
}

setup_bind9

# Netværksdetektering
IP=$(ip -o route get to 8.8.8.8 | sed -n 's/.*src \([0-9.]\+\).*/\1/p')
OCTR321=$(echo $IP | awk -F'.' '{print $3,$2,$1}' OFS='.')
OCTR4=$(echo $IP | awk -F'.' '{print $4}')

# Genstart Bind9 funktion
restart_bind9()
{
    if [[ "$DISTRO" == "debian-old" ]]; then
        systemctl restart named
    else
        systemctl restart bind9
    fi
}

# --- MASTER KONFIGURATION ---
if [[ "$MODE" == "master" ]]; then
    KEY_SECRET=$(openssl rand -base64 16)

    # Opret TSIG-nøgle
    cat << EOF > $ZONES_PATH/$DOMAIN.key
key "$DOMAIN." {
    algorithm hmac-md5;
    secret "$KEY_SECRET";
};
EOF

    # Master named.conf.local
    cat << EOF > /etc/bind/named.conf.local
include "$ZONES_PATH/$DOMAIN.key";

zone "$DOMAIN" {
    type master;
    allow-transfer { $SLAVE_IP; };
    also-notify { $SLAVE_IP; };
    update-policy {
        grant $DOMAIN zonesub any;
    };
    file "$ZONES_PATH/$DOMAIN";
};

zone "$OCTR321.in-addr.arpa" {
    type master;
    allow-transfer { $SLAVE_IP; };
    also-notify { $SLAVE_IP; };
    file "$ZONES_PATH/$DOMAIN.reverse";
};
EOF

    # Opret Forward Zone
    cat << EOF > $ZONES_PATH/$DOMAIN
\$ORIGIN $DOMAIN.
\$TTL    604800
@        IN      SOA      ns1.$DOMAIN. root.ns1.$DOMAIN. (
                              4         ; Serial
                         604800         ; Refresh
                          86400         ; Retry
                        2419200         ; Expire
                         604800 )       ; Negative Cache TTL
; Navneservere (Både master og slave)
@     IN      NS      ns1.$DOMAIN.
@     IN      NS      ns2.$DOMAIN.

ns1   IN      A       $IP
ns2   IN      A       $SLAVE_IP
EOF

    # Opret Reverse Zone
    cat << EOF > $ZONES_PATH/$DOMAIN.reverse
\$TTL    604800
@        IN      SOA      ns1.$DOMAIN. root.$DOMAIN. (
                              4         ; Serial
                         604800         ; Refresh
                          86400         ; Retry
                        2419200         ; Expire
                         604800 )       ; Negative Cache TTL

@        IN      NS      ns1.$DOMAIN.
@        IN      NS      ns2.$DOMAIN.

$OCTR4   IN      PTR     ns1.$DOMAIN.
EOF

    chown -R bind:bind $ZONES_PATH
    chmod 750 $ZONES_PATH
    chmod 640 $ZONES_PATH/*
    
    restart_bind9
    
    echo "================================================================"
    echo " MASTER SERVER KONFIGURERET!"
    echo " Gem denne TSIG-nøgle, du skal bruge den når du sætter slaven op:"
    echo " Secret: $KEY_SECRET"
    echo "================================================================"
fi

# --- SLAVE KONFIGURATION ---
if [[ "$MODE" == "slave" ]]; then
    # Da vi kører interaktivt, spørger vi direkte efter TSIG hemmeligheden
    echo "----------------------------------------------------------------"
    echo " For at synkronisere med Master, skal du bruge dens TSIG Secret."
    echo "----------------------------------------------------------------"
    while [[ -z "$KEY_SECRET" ]]; do
        read -r -p "Indtast TSIG Secret (fra masteren): " KEY_SECRET
    done

    # Opret nøglefil på slaven
    cat << EOF > $ZONES_PATH/$DOMAIN.key
key "$DOMAIN." {
    algorithm hmac-md5;
    secret "$KEY_SECRET";
};
EOF

    # Slave named.conf.local
    cat << EOF > /etc/bind/named.conf.local
include "$ZONES_PATH/$DOMAIN.key";

zone "$DOMAIN" {
    type slave;
    masters { $MASTER_IP; };
    file "/var/cache/bind/$DOMAIN.db";
};

zone "$OCTR321.in-addr.arpa" {
    type slave;
    masters { $MASTER_IP; };
    file "/var/cache/bind/$DOMAIN.reverse.db";
};
EOF

    chown -R bind:bind $ZONES_PATH
    chmod 750 $ZONES_PATH
    chmod 640 $ZONES_PATH/*
    chown -R bind:bind /var/cache/bind

    restart_bind9

    echo "================================================================"
    echo " SLAVE SERVER KONFIGURERET!"
    echo " Den synkroniserer nu zonerne fra Masteren ($MASTER_IP)."
    echo " Du kan overvåge overførslen med: 'journalctl -u bind9 -f'"
    echo "================================================================"
fi