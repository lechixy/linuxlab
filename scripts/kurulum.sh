#!/usr/bin/env bash
# =============================================================================
#  kurulum.sh — Laboratuvar kurulumu (Ubuntu 22.04/24.04)
#
#  Kullanım:
#    sudo ./kurulum.sh sunucu   # VM1: 192.168.56.10, nginx web servisi
#    sudo ./kurulum.sh istemci  # VM2: 192.168.56.20, teşhis araçları
#
#  Ortam değişkenleri ile değiştirilebilir:
#    ARAYUZ=enp0s8  SUNUCU_IP=192.168.56.10  ISTEMCI_IP=192.168.56.20
# =============================================================================
set -euo pipefail

ROL=${1:-}
ARAYUZ=${ARAYUZ:-enp0s8}           # VirtualBox Host-Only (2. adaptör)
SUNUCU_IP=${SUNUCU_IP:-192.168.56.10}
ISTEMCI_IP=${ISTEMCI_IP:-192.168.56.20}
ALAN_ADI="web.lab.local"

[[ $EUID -eq 0 ]] || { echo "root ile çalıştırın (sudo)"; exit 1; }
[[ $ROL == sunucu || $ROL == istemci ]] || { echo "Kullanım: $0 sunucu|istemci"; exit 1; }

if [[ $ROL == sunucu ]]; then IP=$SUNUCU_IP; AD=sunucu; else IP=$ISTEMCI_IP; AD=istemci; fi

echo ">> Paketler kuruluyor"
apt-get update -qq
apt-get install -y -qq iproute2 iputils-ping traceroute tcpdump dnsutils curl netcat-openbsd

echo ">> Sabit IP ($IP/24, $ARAYUZ) netplan ile yapılandırılıyor"
cat > /etc/netplan/60-lab.yaml <<EOF
network:
  version: 2
  ethernets:
    $ARAYUZ:
      dhcp4: false
      addresses: [$IP/24]
EOF
chmod 600 /etc/netplan/60-lab.yaml
netplan apply

echo ">> Ana makine adı ve /etc/hosts"
hostnamectl set-hostname "$AD"
grep -q "$ALAN_ADI" /etc/hosts || echo "$SUNUCU_IP  $ALAN_ADI sunucu" >> /etc/hosts
grep -q " istemci$" /etc/hosts || echo "$ISTEMCI_IP  istemci" >> /etc/hosts

if [[ $ROL == sunucu ]]; then
    echo ">> nginx web servisi kuruluyor"
    apt-get install -y -qq nginx
    cat > /var/www/html/index.html <<EOF
<!DOCTYPE html>
<html lang="tr"><head><meta charset="utf-8"><title>Grup 12</title></head>
<body><h1>Grup 12 — Örnek Web Servisi</h1>
<p>Sunucu: $(hostname) ($SUNUCU_IP)</p></body></html>
EOF
    systemctl enable --now nginx
    # ufw etkinse HTTP'ye izin ver
    if command -v ufw >/dev/null && ufw status | grep -q "Status: active"; then ufw allow 80/tcp; fi
    echo ">> Kontrol:"; ss -tlnp | grep ':80 ' || true
fi

echo ">> Tamamlandı."
ip -br addr show "$ARAYUZ"
