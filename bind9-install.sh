#!/bin/bash

ZONES_PATH="/var/lib/bind/zones"

[[ "$#" == 0 ]] && echo "Prøv './bind9-install.sh -h' for mere information" && exit 1

usage()
{
    cat << USAGE >&2
Usage:
    ./bind9-install.sh [--zone <domain>]

    --zone <domain>     Define domain for default zone
    -h --help            Show this help dialog
USAGE
    exit 1
}

while [ "${1:-}" != "" ]; do
    case "$1" in
        --zone )
            shift
            DOMAIN=$1
            ;;
        -h | --help | * )
            usage
            exit 1
            ;;
    esac
    shift
done

[[ -z $DOMAIN ]] && echo -e "You must specify default zone.\n" && usage

DISTRO=""
get_distro()
{
    if [[ -e /etc/debian_version ]]; then
        VERSION=$(cat /etc/debian_version | awk -F'.' '{print $1}')
        [[ $VERSION -ge 10 ]] && DISTRO="debian" || DISTRO="debian-old"
    fi

    if [[ -e /etc/lsb-release ]]; then
        DISTRO="ubuntu"
    fi

    if [[ -e /etc/redhat-release ]]; then
        DISTRO="redhat"
    fi

    if [[ -e /etc/centos-release ]]; then
        DISTRO="centos"
    fi

    if [[ -e /etc/fedora-release ]]; then
        DISTRO="fedora"
    fi

    if [[ -e /etc/gentoo-release ]]; then
        DISTRO="gentoo"
    fi

    if [[ -e /etc/SuSE-release ]]; then
        DISTRO="suse"
    fi
}
get_distro

# Robust tjek af distribution i stedet for extglob @(...)
if [[ "$DISTRO" != "ubuntu" && "$DISTRO" != "debian" && "$DISTRO" != "debian-old" ]]; then
    echo "Kun Ubuntu og Debian distributioner er understøttet i øjeblikket."
    exit 1
fi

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
            # Tjekker om /etc/default/named eksisterer (nyere systemer), ellers bruges /etc/default/bind9
            if [[ -f /etc/default/named ]]; then
                sed -i 's/OPTIONS=.*/OPTIONS="-4 -u bind"/' /etc/default/named
            else
                sed -i 's/OPTIONS=.*/OPTIONS="-4 -u bind"/' /etc/default/bind9
            fi
            systemctl enable --now bind9-resolvconf
            ;;
    esac

    [[ ! -d "$ZONES_PATH" ]] && mkdir -p $ZONES_PATH && chown bind:bind $ZONES_PATH

    cat << EOF > /etc/bind/named.conf.options
options {
    directory "/var/cache/bind";
    recursion yes;
    listen-on port 53 { any; };
    forwarders { 8.8.8.8; 8.8.4.4; };
};
EOF
}

# Kør installationen af pakkerne først
setup_bind9

# Hent IP-adresse
IP=$(ip -o route get to 8.8.8.8 | sed -n 's/.*src \([0-9.]\+\).*/\1/p')

# Split IP op til brug i Reverse DNS (Antager standard /24 netværk)
# Hvis IP er 192.168.1.50 -> OCTR321 bliver 1.168.192 og OCTR4 bliver 50
OCTR321=$(echo $IP | awk -F'.' '{print $3,$2,$1}' OFS='.')
OCTR4=$(echo $IP | awk -F'.' '{print $4}')

# Generer en sikker og valid Base64 TSIG-nøgle
KEY_SECRET=$(openssl rand -base64 16)

# Opret nøglefil
cat << EOF > $ZONES_PATH/$DOMAIN.key
key "$DOMAIN." {
    algorithm hmac-md5;
    secret "$KEY_SECRET";
};
EOF

# Opret lokal konfiguration med rigtige zone-stier
cat << EOF > /etc/bind/named.conf.local
include "$ZONES_PATH/$DOMAIN.key";

zone "$DOMAIN" {
    type master;
    update-policy {
        grant $DOMAIN zonesub any;
    };
    file "$ZONES_PATH/$DOMAIN";
};

zone "$OCTR321.in-addr.arpa" {
    type master;
    file "$ZONES_PATH/$DOMAIN.reverse";
};
EOF

# Opret Forward Zone-fil
cat << EOF > $ZONES_PATH/$DOMAIN
\$ORIGIN $DOMAIN.
\$TTL    604800
@        IN      SOA      ns.$DOMAIN. root.ns.$DOMAIN. (
                              3         ; Serial
                         604800         ; Refresh
                          86400         ; Retry
                        2419200         ; Expire
                         604800 )       ; Negative Cache TTL
; name servers - NS records
@     IN      NS      ns.$DOMAIN.
ns    IN      A       $IP
EOF

# Opret Reverse Zone-fil
cat << EOF > $ZONES_PATH/$DOMAIN.reverse
\$TTL    604800
@        IN      SOA      ns.$DOMAIN. root.$DOMAIN. (
                              3         ; Serial
                         604800         ; Refresh
                          86400         ; Retry
                        2419200         ; Expire
                         604800 )       ; Negative Cache TTL
; name servers
@        IN      NS      ns.$DOMAIN.

; PTR for DNS Server
$OCTR4   IN      PTR     ns.$DOMAIN.
EOF

# Sæt korrekte rettigheder på zonerne FØR genstart
chown -R bind:bind $ZONES_PATH
chmod 750 $ZONES_PATH
chmod 640 $ZONES_PATH/*

# Genstart Bind9
restart_bind9()
{
    case "$DISTRO" in
        "debian-old" )
            systemctl restart named
            ;;
        "ubuntu"|"debian" )
            systemctl restart bind9
            ;;
    esac
}
restart_bind9

echo "Bind9 er nu installeret og konfigureret for zonen: $DOMAIN"
