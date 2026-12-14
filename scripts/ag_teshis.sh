#!/usr/bin/env bash
# =============================================================================
#  ag_teshis.sh — Linux Ağ ve Servis Teşhis Betiği (Grup 12)
#
#  Katman katman kontrol eder: arayüz -> IP -> ağ geçidi -> hedef -> DNS
#  -> port -> HTTP. Her adımın sonucunu raporlar, hata bulursa olası nedeni
#  ve çözüm önerisini yazar. İstenirse traceroute ve tcpdump çıktısı ekler.
#
#  Kullanım:
#    ./ag_teshis.sh -t 192.168.56.10 [-p 80] [-n web.lab.local] [-i enp0s8]
#                   [-o rapor.txt] [-T] [-c 5]
#
#    -t HEDEF   Kontrol edilecek sunucu (IP veya ad)          (zorunlu)
#    -p PORT    Kontrol edilecek TCP portu                     (vars: 80)
#    -n AD      DNS ile çözülecek alan adı                     (vars: google.com)
#    -i ARAYUZ  Kullanılacak ağ arayüzü                        (vars: otomatik)
#    -o DOSYA   Raporu dosyaya da yaz                          (vars: ./ag_rapor_TARIH.txt)
#    -T         traceroute çalıştır
#    -c SANIYE  tcpdump ile SANIYE süre paket yakala (root gerekir)
#    -h         Yardım
#
#  Çıkış kodu: 0 = tüm kontroller geçti, 1 = en az bir hata var, 2 = kullanım hatası
# =============================================================================

set -u

# ---------------------------- Varsayılanlar ----------------------------------
HEDEF=""
PORT=80
ALAN="google.com"
ARAYUZ=""
RAPOR="./ag_rapor_$(date +%Y%m%d_%H%M%S).txt"
TRACEROUTE=0
YAKALAMA=0

GECTI=0; HATA=0; UYARI=0
ONERILER=()

# Terminal renkleri (dosyaya yazarken renk kodlarını temizleyeceğiz)
if [[ -t 1 ]]; then
    YESIL=$'\e[32m'; KIRMIZI=$'\e[31m'; SARI=$'\e[33m'; MAVI=$'\e[1;34m'; SIFIR=$'\e[0m'
else
    YESIL=""; KIRMIZI=""; SARI=""; MAVI=""; SIFIR=""
fi

# ---------------------------- Yardımcılar ------------------------------------
kullanim() { sed -n '2,25p' "$0" | sed 's/^# \{0,1\}//'; exit 2; }

baslik()  { echo; echo "${MAVI}=== $* ===${SIFIR}"; }
gecti()   { echo "  ${YESIL}[GEÇTİ]${SIFIR} $*"; ((GECTI++)); }
hata()    { echo "  ${KIRMIZI}[HATA ]${SIFIR} $*"; ((HATA++)); }
uyari()   { echo "  ${SARI}[UYARI]${SIFIR} $*"; ((UYARI++)); }
bilgi()   { echo "          $*"; }
oner()    { ONERILER+=("$*"); }
var_mi()  { command -v "$1" >/dev/null 2>&1; }

# IP adresi mi, ad mı?
ip_mi() { [[ $1 =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}$ ]]; }

# ---------------------------- Argümanlar -------------------------------------
while getopts ":t:p:n:i:o:Tc:h" opt; do
    case $opt in
        t) HEDEF=$OPTARG ;;
        p) PORT=$OPTARG ;;
        n) ALAN=$OPTARG ;;
        i) ARAYUZ=$OPTARG ;;
        o) RAPOR=$OPTARG ;;
        T) TRACEROUTE=1 ;;
        c) YAKALAMA=$OPTARG ;;
        h|*) kullanim ;;
    esac
done
[[ -z $HEDEF ]] && { echo "Hata: -t HEDEF zorunludur." >&2; kullanim; }
[[ $PORT =~ ^[0-9]+$ ]] || { echo "Hata: port sayı olmalı." >&2; exit 2; }

# Tüm çıktıyı hem ekrana hem (renksiz) rapor dosyasına gönder
exec > >(tee >(sed 's/\x1b\[[0-9;]*m//g' > "$RAPOR")) 2>&1

echo "Ağ Teşhis Raporu"
echo "Tarih   : $(date '+%d.%m.%Y %H:%M:%S')"
echo "Makine  : $(hostname)  |  Kullanıcı: $(id -un)"
echo "Hedef   : $HEDEF:$PORT  |  DNS testi: $ALAN"

# ---------------------------- 0. Araçlar -------------------------------------
baslik "0. Gerekli araçlar"
for arac in ip ss ping getent curl traceroute tcpdump dig; do
    if var_mi "$arac"; then gecti "$arac mevcut"
    else
        case $arac in
            traceroute|tcpdump|dig) uyari "$arac yok (isteğe bağlı) -> sudo apt install ${arac/dig/dnsutils}" ;;
            *) hata "$arac yok"; oner "Eksik araç: sudo apt install iproute2 iputils-ping curl" ;;
        esac
    fi
done

# ---------------------------- 1. Arayüz --------------------------------------
baslik "1. Ağ arayüzü (ip link / ip addr)"
if [[ -z $ARAYUZ ]]; then
    # Hedefe giden rotanın arayüzünü kullan; bulunamazsa varsayılan rotanınkini
    hedef_ip=$HEDEF
    ip_mi "$HEDEF" || hedef_ip=$(getent ahostsv4 "$HEDEF" 2>/dev/null | awk 'NR==1{print $1}')
    [[ -n ${hedef_ip:-} ]] && ARAYUZ=$(ip -4 route get "$hedef_ip" 2>/dev/null | grep -oP 'dev \K\S+')
    [[ -z $ARAYUZ ]] && ARAYUZ=$(ip -4 route show default 2>/dev/null | grep -oP 'dev \K\S+' | head -1)
fi
bilgi "Tüm arayüzler:"
ip -br addr | sed 's/^/            /'

if [[ -z $ARAYUZ ]] || ! ip link show "$ARAYUZ" >/dev/null 2>&1; then
    hata "Kullanılabilir arayüz bulunamadı (${ARAYUZ:-yok})"
    oner "Arayüzü belirtin (-i) veya 'ip link' ile adını kontrol edin."
else
    durum=$(ip -br link show "$ARAYUZ" | awk '{print $2}')
    if [[ $durum == UP || $durum == UNKNOWN ]]; then
        gecti "$ARAYUZ arayüzü açık ($durum)"
    else
        hata "$ARAYUZ arayüzü kapalı ($durum)"
        oner "Arayüzü açın: sudo ip link set $ARAYUZ up"
    fi

    YEREL_CIDR=$(ip -4 -br addr show "$ARAYUZ" | awk '{print $3}')
    if [[ -n $YEREL_CIDR ]]; then
        gecti "$ARAYUZ IPv4 adresi: $YEREL_CIDR"
    else
        hata "$ARAYUZ üzerinde IPv4 adresi yok"
        oner "IP atayın: sudo ip addr add <IP>/24 dev $ARAYUZ (kalıcı için netplan)"
    fi
fi

# ---------------------------- 2. Ağ geçidi -----------------------------------
baslik "2. Varsayılan ağ geçidi (ip route)"
GW=$(ip -4 route show default | awk '{print $3; exit}')
ip -4 route | sed 's/^/            /'
if [[ -z $GW ]]; then
    uyari "Varsayılan ağ geçidi yok (yalnızca yerel ağ erişilebilir)"
    oner "İnternet gerekiyorsa: sudo ip route add default via <GW_IP>"
elif ping -c 2 -W 1 "$GW" >/dev/null 2>&1; then
    gecti "Ağ geçidi $GW yanıt veriyor"
else
    hata "Ağ geçidi $GW yanıt vermiyor"
    oner "Ağ geçidi IP'sini ve alt ağ maskesini kontrol edin (ip route, ip addr)."
fi

# ---------------------------- 3. Hedef erişimi -------------------------------
baslik "3. Hedef erişimi (ping / ip neigh)"
ping_cikti=$(ping -c 3 -W 1 "$HEDEF" 2>&1)
if [[ $? -eq 0 ]]; then
    gecti "$HEDEF ping'e yanıt veriyor"
    bilgi "$(echo "$ping_cikti" | tail -1)"
else
    hata "$HEDEF ping'e yanıt vermiyor"
    echo "$ping_cikti" | tail -3 | sed 's/^/            /'
    if grep -qi "unreachable" <<<"$ping_cikti" || ip neigh show "$HEDEF" 2>/dev/null | grep -q "FAILED\|INCOMPLETE"; then
        oner "'Destination Host Unreachable': ARP çözülemiyor. Hedef IP yanlış ya da farklı alt ağda olabilir. Her iki makinede 'ip -br addr' karşılaştırın."
    elif grep -qi "Name or service not known\|Temporary failure" <<<"$ping_cikti"; then
        oner "Hedef adı çözülemedi -> DNS / /etc/hosts sorunu (bölüm 4)."
    else
        oner "Hedef ICMP'yi engelliyor olabilir (güvenlik duvarı) veya kapalı."
    fi
fi
if ip_mi "$HEDEF"; then
    komsu=$(ip neigh show "$HEDEF" 2>/dev/null)
    [[ -n $komsu ]] && bilgi "ARP kaydı: $komsu"
    if grep -q "FAILED\|INCOMPLETE" <<<"$komsu"; then
        hata "ARP kaydı başarısız -> hedef bu alt ağda yanıt vermiyor"
    fi
fi

# ---------------------------- 4. DNS -----------------------------------------
baslik "4. Ad çözümleme (DNS)"
# resolv.conf systemd-resolved'a (127.0.0.53) yönlendiriyorsa gerçek sunucular resolvectl'dedir
if grep -q '^nameserver 127.0.0.53' /etc/resolv.conf && var_mi resolvectl; then
    NS=$(resolvectl dns 2>/dev/null | awk -F': ' '{print $2}' | tr ' ' '\n' | grep -v '^$' | sort -u | tr '\n' ' ')
else
    NS=$(awk '/^nameserver/{print $2}' /etc/resolv.conf | tr '\n' ' ')
fi
bilgi "/etc/resolv.conf nameserver: $(awk '/^nameserver/{print $2}' /etc/resolv.conf | tr '\n' ' ')"
bilgi "Etkin DNS sunucuları       : ${NS:-bulunamadı}"

if [[ -z ${NS// /} ]]; then
    hata "Tanımlı DNS sunucusu yok"
    oner "DNS sunucusu tanımlayın (netplan 'nameservers' veya /etc/resolv.conf)."
fi

cozulen=$(getent ahostsv4 "$ALAN" 2>/dev/null | awk 'NR==1{print $1}')
if [[ -n $cozulen ]]; then
    gecti "$ALAN -> $cozulen"
else
    hata "$ALAN çözülemedi"
    # IP ile erişim varken ad ile yoksa sorun kesin DNS'tedir
    if ping -c 1 -W 1 8.8.8.8 >/dev/null 2>&1; then
        bilgi "8.8.8.8'e IP ile erişim VAR ama ad çözülmüyor -> sorun DNS'te."
        oner "DNS sunucusu hatalı/erişilemez. /etc/resolv.conf veya 'resolvectl dns' kontrol edin; test: dig @8.8.8.8 $ALAN"
    else
        oner "Ne DNS ne de internet var; önce ağ geçidini düzeltin."
    fi
fi
if var_mi dig && [[ -n ${NS// /} ]]; then
    ilk_ns=$(awk '{print $1}' <<<"$NS")
    sure=$(dig +tries=1 +time=2 "@$ilk_ns" "$ALAN" 2>/dev/null | awk '/Query time/{print $4" ms"}')
    [[ -n $sure ]] && bilgi "dig @$ilk_ns sorgu süresi: $sure" \
                   || uyari "dig @$ilk_ns yanıt vermedi (DNS sunucusuna erişilemiyor)"
fi
if ! ip_mi "$HEDEF"; then
    h=$(getent hosts "$HEDEF" | awk '{print $1}')
    [[ -n $h ]] && gecti "Hedef adı $HEDEF -> $h" || hata "Hedef adı $HEDEF çözülemedi"
    grep -q "$HEDEF" /etc/hosts && bilgi "/etc/hosts kaydı: $(grep "$HEDEF" /etc/hosts)"
fi

# ---------------------------- 5. Port ----------------------------------------
baslik "5. TCP port kontrolü ($HEDEF:$PORT)"
port_hata=$(timeout 4 bash -c "exec 3<>/dev/tcp/$HEDEF/$PORT" 2>&1); kod=$?
if [[ $kod -eq 0 ]]; then
    gecti "Port $PORT açık (TCP el sıkışması başarılı)"
elif [[ $kod -eq 124 ]]; then
    hata "Port $PORT zaman aşımı (paketler yanıtsız düşürülüyor)"
    oner "Zaman aşımı = genellikle güvenlik duvarı (ufw/iptables DROP) veya yanlış IP. Sunucuda: sudo ufw status"
elif grep -qi "refused" <<<"$port_hata"; then
    hata "Port $PORT bağlantı reddedildi (Connection refused / TCP RST)"
    oner "Sunucuya ulaşılıyor ama $PORT portunu dinleyen servis yok. Sunucuda: sudo ss -tlnp | grep :$PORT ; sudo systemctl status nginx ; sudo systemctl start nginx"
else
    hata "Port $PORT erişilemez: ${port_hata##*: }"
    grep -qi "No route" <<<"$port_hata" && \
        oner "'No route to host': hedefe katman 2/3'te ulaşılamıyor (hatalı IP, ARP yanıtı yok veya ICMP reject)."
fi

# Betik sunucunun kendisinde çalışıyorsa yerel dinleyen soketleri göster
baslik "5b. Bu makinede dinleyen TCP portları (ss -tlnp)"
ss -tln | sed 's/^/            /'
if ss -tln | awk '{print $4}' | grep -qE "[:.]$PORT$"; then
    bilgi "Bu makinede $PORT portu dinleniyor."
fi

# ---------------------------- 6. HTTP ----------------------------------------
baslik "6. HTTP servis kontrolü (curl)"
if var_mi curl; then
    sonuc=$(curl -s -o /dev/null -w "%{http_code} %{time_total}" --max-time 5 "http://$HEDEF:$PORT/" 2>/dev/null)
    kod=${sonuc%% *}; sure=${sonuc##* }
    if [[ $kod =~ ^[23] ]]; then
        gecti "HTTP $kod (${sure}s)"
    elif [[ $kod == 000 ]]; then
        hata "HTTP yanıtı alınamadı"
    else
        uyari "HTTP $kod döndü (servis çalışıyor ama hata veriyor)"
        oner "Sunucu loglarına bakın: sudo tail /var/log/nginx/error.log"
    fi
fi

# ---------------------------- 7. traceroute ----------------------------------
if (( TRACEROUTE )); then
    baslik "7. Yol izleme (traceroute)"
    if var_mi traceroute; then
        traceroute -n -w 1 -q 1 -m 15 "$HEDEF" 2>&1 | sed 's/^/            /'
    else
        uyari "traceroute kurulu değil"
    fi
fi

# ---------------------------- 8. tcpdump -------------------------------------
if (( YAKALAMA > 0 )); then
    baslik "8. Paket yakalama (tcpdump, ${YAKALAMA}s)"
    if [[ $EUID -ne 0 ]]; then
        uyari "tcpdump için root gerekli (sudo ile çalıştırın)"
    elif ! var_mi tcpdump; then
        uyari "tcpdump kurulu değil"
    else
        # Arka planda yakala, bu sırada trafiği üret
        timeout "$YAKALAMA" tcpdump -i "$ARAYUZ" -nn -c 30 "host $HEDEF or arp" > /tmp/ag_teshis_pcap.txt 2>/dev/null &
        dump_pid=$!
        sleep 1
        ping -c 1 -W 1 "$HEDEF" >/dev/null 2>&1
        curl -s -o /dev/null --max-time 2 "http://$HEDEF:$PORT/" 2>/dev/null
        # Yalnızca tcpdump'ı bekle: argümansız 'wait' tee sürecini de bekler ve kilitlenir
        wait "$dump_pid"
        sed 's/^/            /' /tmp/ag_teshis_pcap.txt
        grep -q "Flags \[R" /tmp/ag_teshis_pcap.txt && bilgi "-> RST paketi görüldü: port kapalı (servis çalışmıyor)."
        grep -q "ARP, Request" /tmp/ag_teshis_pcap.txt && ! grep -q "ARP, Reply" /tmp/ag_teshis_pcap.txt \
            && bilgi "-> ARP istekleri yanıtsız: hedef IP bu ağda yok (hatalı IP)."
    fi
fi

# ---------------------------- Özet -------------------------------------------
baslik "ÖZET"
echo "  Geçti: $GECTI   Uyarı: $UYARI   Hata: $HATA"
if (( ${#ONERILER[@]} )); then
    echo
    echo "  Çözüm önerileri:"
    for i in "${!ONERILER[@]}"; do echo "   $((i+1)). ${ONERILER[$i]}"; done
fi
echo
echo "Rapor kaydedildi: $RAPOR"

# Çıkış kodu: hata yoksa 0. Çıktıyı kapatıp tee'nin rapor dosyasını bitirmesini bekle.
sonuc=$(( HATA == 0 ? 0 : 1 ))
exec 1>&- 2>&-
wait
exit "$sonuc"
