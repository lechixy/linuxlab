#!/usr/bin/env bash
# =============================================================================
#  ariza.sh — Üç arıza senaryosunu oluşturur ve düzeltir
#
#  Kullanım:  sudo ./ariza.sh <olustur|duzelt> <ip|dns|servis>
#
#    ip     (SUNUCU'da)  : Sunucu IP'si yanlış alt ağa alınır (192.168.65.10)
#    dns    (İSTEMCİ'de) : DNS sunucusu ağda olmayan bir adrese (192.168.56.53) çevrilir
#    servis (SUNUCU'da)  : nginx durdurulur -> port 80 kapalı
#
#  Not: Arızalar geçicidir (netplan/resolv.conf yedekten geri yüklenir).
# =============================================================================
set -euo pipefail

ISLEM=${1:-}; SENARYO=${2:-}
ARAYUZ=${ARAYUZ:-enp0s8}
DOGRU_IP=${SUNUCU_IP:-192.168.56.10}/24
YANLIS_IP=192.168.65.10/24
SAHTE_DNS=192.168.56.53       # host-only ağda böyle bir makine yok: sorgular yanıtsız kalır
YEDEK=/root/resolv.conf.yedek

[[ $EUID -eq 0 ]] || { echo "root ile çalıştırın (sudo)"; exit 1; }

case "$ISLEM:$SENARYO" in
# ---------------------------------------------------------------- 1. HATALI IP
olustur:ip)
    ip addr del "$DOGRU_IP" dev "$ARAYUZ"
    ip addr add "$YANLIS_IP" dev "$ARAYUZ"
    echo "[ARIZA] $ARAYUZ IP'si $YANLIS_IP yapıldı."; ip -br addr show "$ARAYUZ" ;;
duzelt:ip)
    ip addr flush dev "$ARAYUZ"
    netplan apply              # kalıcı (doğru) yapılandırmayı geri yükler
    sleep 2                    # adresin arayüze yeniden atanmasını bekle
    echo "[ÇÖZÜM] IP netplan'dan geri yüklendi."; ip -br addr show "$ARAYUZ" ;;

# ---------------------------------------------------------------- 2. DNS SORUNU
olustur:dns)
    cp -a /etc/resolv.conf "$YEDEK" 2>/dev/null || true
    # systemd-resolved kullanılan sistemlerde resolv.conf bir symlink'tir;
    # onu düz bir dosya ile değiştirip hatalı nameserver yazıyoruz.
    readlink /etc/resolv.conf > /root/resolv.conf.link 2>/dev/null || true
    rm -f /etc/resolv.conf
    printf 'nameserver %s\noptions timeout:1 attempts:1\n' "$SAHTE_DNS" > /etc/resolv.conf
    echo "[ARIZA] DNS sunucusu $SAHTE_DNS yapıldı."; cat /etc/resolv.conf ;;
duzelt:dns)
    rm -f /etc/resolv.conf
    if [[ -s /root/resolv.conf.link ]]; then
        ln -s "$(cat /root/resolv.conf.link)" /etc/resolv.conf
    elif [[ -f $YEDEK ]]; then
        cp -a "$YEDEK" /etc/resolv.conf
    else
        echo "nameserver 1.1.1.1" > /etc/resolv.conf
    fi
    command -v resolvectl >/dev/null && resolvectl flush-caches || true
    echo "[ÇÖZÜM] resolv.conf geri yüklendi."; cat /etc/resolv.conf | grep nameserver ;;

# ---------------------------------------------------------------- 3. KAPALI SERVİS
olustur:servis)
    systemctl stop nginx
    echo "[ARIZA] nginx durduruldu."; systemctl is-active nginx || true ;;
duzelt:servis)
    systemctl start nginx
    systemctl enable nginx >/dev/null 2>&1
    echo "[ÇÖZÜM] nginx başlatıldı."; ss -tlnp | grep ':80 ' ;;

*)  sed -n '2,13p' "$0" | sed 's/^# \{0,1\}//'; exit 1 ;;
esac
