#!/usr/bin/env bash
# =============================================================================
#  sunum.sh — Kılavuzdaki adımları sırayla, açıklamalı ve etkileşimli çalıştırır
#
#  İSTEMCİ'de çalışır. Sunucudaki komutlar SSH ile, laboratuvar ağından
#  bağımsız bir yönetim yolundan (NAT, 10.0.2.2:2210) çalıştırılır; böylece
#  "hatalı IP" arızasında da sunucuya erişim kopmaz.
#
#  Her adımda: ne yapıldığı, hangi makinede hangi komutun çalıştığı, gerçek
#  çıktı ve çıktının ne anlama geldiği gösterilir. tcpdump çıktısı Türkçe
#  açıklamalarla okunur hâle getirilir.
#
#  Kullanım:
#    ./sunum.sh                 menü
#    ./sunum.sh hepsi           normal durum + üç arıza sırayla
#    ./sunum.sh normal|ip|dns|servis
#  Seçenekler:
#    -t   tam mod: ayrıntı adımlarını da göster (varsayılan: kısa mod)
#    -y   beklemeden çalıştır (test için)
#
#  Betik yarıda kesilirse (q / Ctrl+C) açık kalan arıza otomatik düzeltilir.
# =============================================================================
set -uo pipefail

TAM=0; OTO=0; SECIM=""
for a in "$@"; do
    case $a in
        -t) TAM=1 ;;
        -y) OTO=1 ;;
        normal|ip|dns|servis|hepsi) SECIM=$a ;;
        *) sed -n '2,22p' "$0" | sed 's/^# \{0,1\}//'; exit 1 ;;
    esac
done

BETIK=~/scripts
SUNUCU_SSH=sunucu-yonetim          # ~/.ssh/config içindeki ad (vm_olustur.ps1 hazırlar)
AKTIF_ARIZA=""
ADIM_NO=0
KURU=0                 # 1: senaryo yalnızca adım başlıklarını toplamak için "kuru" çalışır
ADIMLAR=()             # bölümdeki adım başlıkları (ilerleme listesi için)
BOLUM_AD=""; BOLUM_ACK=""; BOLUM_NO=0; BOLUM_TOPLAM=1

# ---------------------------------------------------------------- görünüm
if [[ -t 1 ]]; then
    K=$'\e[1m'; S=$'\e[2m'; R=$'\e[0m'
    MAVI=$'\e[36m'; YESIL=$'\e[32m'; KIRMIZI=$'\e[31m'; SARI=$'\e[33m'; MOR=$'\e[35m'
else K= S= R= MAVI= YESIL= KIRMIZI= SARI= MOR=; fi
CIZGI="────────────────────────────────────────────────────────────────"

# Ekranın üstü: hangi bölümdeyiz, kaçıncı adımdayız, bölümün tüm adımları
ust_bilgi() {
    clear 2>/dev/null || printf '\n\n'
    local konum="" i
    (( BOLUM_TOPLAM > 1 )) && konum="Bölüm $BOLUM_NO/$BOLUM_TOPLAM"
    (( ADIM_NO > 0 )) && konum="${konum:+$konum  ·  }Adım $ADIM_NO/${#ADIMLAR[@]}"
    printf '%s━━━ %s ━━━%s   %s%s%s\n' "$K$MAVI" "$BOLUM_AD" "$R" "$K" "$konum" "$R"
    printf '%s%s%s\n\n' "$S" "$BOLUM_ACK" "$R"
    for i in "${!ADIMLAR[@]}"; do
        if   (( i + 1 <  ADIM_NO )); then printf '  %s✔ %d. %s%s\n' "$S$YESIL" $((i+1)) "${ADIMLAR[i]}" "$R"
        elif (( i + 1 == ADIM_NO )); then printf '  %s▶ %d. %s%s\n' "$K$SARI" $((i+1)) "${ADIMLAR[i]}" "$R"
        else printf '  %s· %d. %s%s\n' "$S" $((i+1)) "${ADIMLAR[i]}" "$R"; fi
    done
}

bolum() {   # bölüm başlangıcı: başlık, açıklama ve yapılacak adımların listesi
    BOLUM_AD=$1; BOLUM_ACK=${2:-}
    (( KURU )) && return 0
    ADIM_NO=0
    ust_bilgi
    bekle
}

# Senaryoyu önce kuru çalıştırıp adım listesini çıkarır, sonra gerçekten çalıştırır
calistir() {
    BOLUM_NO=$((BOLUM_NO + 1))
    KURU=1; ADIMLAR=(); "$1"
    KURU=0; AKTIF_ARIZA=""; "$1"
}

bekle() {
    (( OTO )) && return 0
    local tus
    printf '\n%s[Enter] devam  ·  [q] çık%s ' "$S" "$R"
    read -rsn1 tus </dev/tty || true
    printf '\n'
    [[ $tus == q || $tus == Q ]] && exit 0
    return 0
}

iyi()   { printf '  ✅ %s\n' "$*"; }
kotu()  { printf '  ❌ %s\n' "$*"; }
bilgi() { printf '  👉 %s\n' "$*"; }

# ---------------------------------------------------------------- tcpdump çevirici
ad() {
    case $1 in
        192.168.56.10) echo "sunucu" ;;
        192.168.56.20) echo "istemci" ;;
        192.168.56.53) echo "sahte-DNS" ;;
        *) echo "$1" ;;
    esac
}

# tcpdump -nn -t satırlarını "kim → kime: ne oldu" biçimine çevirir
tcpdump_cevir() {
    local s re
    while IFS= read -r s; do
        case $s in
            *"listening on"*|*"verbose output suppressed"*|*"packets received by filter"*|*"packets dropped by kernel"*|"") continue ;;
        esac
        if [[ $s =~ ^([0-9]+)\ packets\ captured ]]; then
            printf '%s  (tcpdump: %s paket yakalandı)%s\n' "$S" "${BASH_REMATCH[1]}" "$R"; continue
        fi
        re='^ARP, Request who-has ([0-9.]+) tell ([0-9.]+)'
        if [[ $s =~ $re ]]; then
            printf '  📣 %-22s ARP soru: “%s kimde?”\n' "$(ad "${BASH_REMATCH[2]}") → herkese" "${BASH_REMATCH[1]}"; continue
        fi
        re='^ARP, Reply ([0-9.]+) is-at ([0-9a-f:]+)'
        if [[ $s =~ $re ]]; then
            printf '  📣 %-22s ARP cevap: “%s bende” (kart adresi %s)\n' "$(ad "${BASH_REMATCH[1]}")" "${BASH_REMATCH[1]}" "${BASH_REMATCH[2]}"; continue
        fi
        re='^IP ([0-9.]+) > ([0-9.]+): ICMP echo (request|reply)'
        if [[ $s =~ $re ]]; then
            local yon="$(ad "${BASH_REMATCH[1]}") → $(ad "${BASH_REMATCH[2]}")"
            if [[ ${BASH_REMATCH[3]} == request ]]; then printf '  %-25s ping: “orada mısın?”\n' "$yon"
            else printf '  %-25s ping cevabı: “buradayım”\n' "$yon"; fi
            continue
        fi
        re='^IP ([0-9.]+)\.([0-9]+) > ([0-9.]+)\.([0-9]+): Flags \[([^]]*)\](.*)$'
        if [[ $s =~ $re ]]; then
            local kaynak=${BASH_REMATCH[1]} kport=${BASH_REMATCH[2]} hedef=${BASH_REMATCH[3]} hport=${BASH_REMATCH[4]}
            local bayrak=${BASH_REMATCH[5]} kalan=${BASH_REMATCH[6]} yon ne
            yon="$(ad "$kaynak")$([[ $kport == 80 ]] && echo ":80") → $(ad "$hedef")$([[ $hport == 80 ]] && echo ":80")"
            case $bayrak in
                S)   ne="bağlantı isteği (SYN)" ;;
                S.)  ne="bağlantı kabul edildi (SYN-ACK)" ;;
                R|R.) ne="${KIRMIZI}${K}REDDEDİLDİ: bu port kapalı (RST)${R}" ;;
                F.)  ne="bağlantıyı kapatıyor (FIN)" ;;
                P.)  if [[ $kalan == *"HTTP: GET"* ]]; then ne="${K}web sayfası istendi (HTTP GET)${R}"
                     elif [[ $kalan =~ HTTP:\ HTTP/1\.[01]\ ([0-9]+) ]]; then ne="${K}cevap geldi: HTTP ${BASH_REMATCH[1]}${R}"
                     else ne="veri gönderiliyor"; fi ;;
                .)   ne="${S}alındı onayı (ACK)${R}" ;;
                *)   ne="TCP [$bayrak]" ;;
            esac
            printf '  %-25s %s\n' "$yon" "$ne"; continue
        fi
        re='^IP ([0-9.]+)\.[0-9]+ > ([0-9.]+)\.53: .* A+\? ([^ ]+) '
        if [[ $s =~ $re ]]; then
            printf '  📒 %-22s DNS soru: “%s adresi ne?”\n' "$(ad "${BASH_REMATCH[1]}") → $(ad "${BASH_REMATCH[2]}")" "${BASH_REMATCH[3]%.}"; continue
        fi
        re='^IP ([0-9.]+)\.53 > ([0-9.]+)\.[0-9]+: '
        if [[ $s =~ $re ]]; then
            printf '  📒 %-22s DNS cevap\n' "$(ad "${BASH_REMATCH[1]}") → $(ad "${BASH_REMATCH[2]}")"; continue
        fi
        printf '  %s\n' "$s"
    done
}

# ---------------------------------------------------------------- parametre açıklamaları
# Komuttaki araçları ve seçenekleri izleyicinin anlayacağı dille açıklar
pa() { printf '      %s%-22s%s %s\n' "$SARI" "$1" "$R" "$2"; }
parametreler() {
    local k=$1 f
    printf '    %sParametreler:%s\n' "$S" "$R"
    [[ $k == sudo* ]]               && pa "sudo" "yönetici (root) yetkisiyle çalıştır"
    # ip
    [[ $k == *"ip -br addr"* ]]     && pa "ip -br addr show" "ağ kartlarının adreslerini kısa (özet) biçimde göster"
    [[ $k == *"ip route"* ]]        && pa "ip route" "yönlendirme tablosu: paket hangi yoldan gidecek"
    [[ $k == *"grep default"* ]]    && pa "grep default" "yalnızca varsayılan yol (ağ geçidi) satırını al"
    [[ $k == *"ip neigh show"* ]]   && pa "ip neigh show" "ARP tablosu: IP adresi → kart (MAC) adresi eşleşmesi"
    [[ $k == *"enp0s8"* && $k != *tcpdump* && $k != *flush* ]] && pa "enp0s8" "laboratuvar ağına bağlı ağ kartı"
    # ping
    if [[ $k == ping* ]]; then
        pa "ping" "hedefe “orada mısın?” paketi (ICMP) gönderir"
        [[ $k =~ -c\ ([0-9]+) ]]    && pa "-c ${BASH_REMATCH[1]}" "${BASH_REMATCH[1]} paket gönder, sonra dur"
        [[ $k == *"-W 1"* ]]        && pa "-W 1" "her cevap için en çok 1 saniye bekle"
        [[ $k == *"web.lab.local"* ]] && pa "web.lab.local" "sunucunun adı (DNS ile 192.168.56.10'a çevrilir)"
        [[ $k == *"8.8.8.8"* ]]     && pa "8.8.8.8" "internette hep açık bir adres (Google DNS): adla değil adresle deniyoruz"
        [[ $k == *"google.com"* ]]  && pa "google.com" "adla deniyoruz: önce DNS'in bu adı adrese çevirmesi gerekir"
    fi
    # ss
    if [[ $k == *"ss -tlnp"* ]]; then
        pa "ss -tlnp" "açık portları listeler: -t TCP · -l yalnızca dinleyenler · -n port numarası · -p hangi program"
        pa "grep ':80 '" "yalnızca 80 numaralı port (web) satırını al"
    fi
    # tcpdump
    if [[ $k == *tcpdump* ]]; then
        pa "tcpdump" "ağ kartından geçen paketleri yakalar"
        pa "timeout 6" "6 saniye sonra kendiliğinden durur"
        pa "-i enp0s8" "laboratuvar ağ kartını dinle"
        pa "-nn -t -l" "adları/portları çevirme · saati yazma · satır satır yaz"
        if [[ $k =~ -l\ \'([^\']+)\' ]] || [[ $k =~ -l\ ([a-z]+)\  ]]; then
            f=${BASH_REMATCH[1]}
            case $f in
                "tcp port 80")        pa "'$f'" "filtre: yalnızca web (TCP 80) paketleri" ;;
                arp)                  pa "$f" "filtre: yalnızca ARP (“bu IP kimde?”) paketleri" ;;
                "arp or udp port 53") pa "'$f'" "filtre: ARP ve DNS (UDP 53) paketleri" ;;
                *)                    pa "'$f'" "filtre" ;;
            esac
        fi
        pa "& ... ; wait" "yakalama arka planda sürerken isteği gönder, bitmesini bekle"
    fi
    # curl
    [[ $k == *"curl -s -o /dev/null"* ]] && pa "curl -s -o /dev/null" "web sayfasını iste; sessiz çalış, içeriği ekrana basma"
    [[ $k == *"curl -sS"* ]]        && pa "curl -sS" "web sayfasını iste; -s ilerleme çubuğu yok · -S hata olursa göster"
    [[ $k == *"curl -sI"* ]]        && pa "curl -sI" "yalnızca cevabın başlığını iste (-I)"
    [[ $k == *"head -1"* ]]         && pa "head -1" "yalnızca ilk satır: durum kodu (200 = başarılı)"
    # nc
    [[ $k == *"nc -zv -w 3"* ]]     && pa "nc -zv -w 3 IP 80" "80 numaralı porta bağlanmayı dene: -z veri gönderme · -v sonucu yaz · -w 3 en çok 3 sn bekle"
    # traceroute
    [[ $k == *traceroute* ]]        && pa "traceroute -n -w 1" "paketin geçtiği durakları göster: -n adları çevirme · -w 1 durak başına 1 sn bekle"
    # dig
    if [[ $k == *dig* ]]; then
        pa "dig" "DNS sunucusuna doğrudan “bu adın adresi ne?” diye sorar"
        [[ $k == *"@8.8.8.8"* ]]    && pa "@8.8.8.8" "ayarlı DNS yerine bu sunucuya (Google DNS) sor"
        [[ $k == *"+short"* ]]      && pa "+short" "yalnızca cevabı (IP adresini) yaz"
        [[ $k == *"+tries=1"* ]]    && pa "+tries=1 +time=2" "1 kez dene, 2 saniye bekle"
        [[ $k == *"grep"*"status"* ]] && pa "grep status" "yalnızca sonuç satırı (NOERROR = başarılı)"
    fi
    [[ $k == *resolv.conf* ]]       && pa "/etc/resolv.conf" "sistemin kullandığı DNS sunucusu ayarı"
    [[ $k == *"systemctl is-active"* ]] && pa "systemctl is-active" "nginx servisi çalışıyor mu? (active / inactive)"
    # kendi betiklerimiz
    [[ $k == *ag_teshis.sh* ]]      && pa "ag_teshis.sh -t HEDEF" "kendi teşhis betiğimiz; -t: kontrol edilecek hedef"
    if [[ $k =~ ariza\.sh\ (olustur|duzelt)\ ([a-z]+) ]]; then
        pa "ariza.sh ${BASH_REMATCH[1]} ${BASH_REMATCH[2]}" "kendi betiğimiz: $([[ ${BASH_REMATCH[1]} == olustur ]] && echo "arızayı oluştur" || echo "arızayı geri al") (${BASH_REMATCH[2]} senaryosu)"
    fi
    return 0
}

# ---------------------------------------------------------------- adım çalıştırıcı
# adim <istemci|sunucu> <ne yapıyoruz> <komut> <yorum-fonksiyonu> [gösterim: ham|tcpdump|teshis]
CIKTI=""; KOD=0
adim() {
    local rol=$1 ne=$2 komut=$3 yorum=$4 gosterim=${5:-ham} simge
    if (( KURU )); then ADIMLAR+=("$ne"); return 0; fi
    ADIM_NO=$((ADIM_NO + 1))
    ust_bilgi
    [[ $rol == sunucu ]] && simge="🖥️  sunucu" || simge="💻 istemci"
    printf '\n%s%s%s\n' "$S" "$CIZGI" "$R"
    printf '%s[%d] %s%s\n' "$K" "$ADIM_NO" "$ne" "$R"
    printf '    Makine : %s\n' "$simge"
    printf '    Komut  : %s%s%s\n' "$SARI" "$komut" "$R"
    parametreler "$komut"
    printf '%s%s%s\n' "$S" "$CIZGI" "$R"
    if [[ $rol == sunucu ]]; then
        CIKTI=$(ssh -n "$SUNUCU_SSH" "$komut" 2>&1); KOD=$?
    else
        CIKTI=$(bash -c "$komut" 2>&1); KOD=$?
    fi
    CIKTI=$(sed 's/\x1b\[[0-9;]*m//g' <<<"$CIKTI")
    case $gosterim in
        tcpdump) tcpdump_cevir <<<"$CIKTI" ;;
        teshis)  grep -E '\[(HATA|UYARI)|Geçti:|Çözüm önerileri|^ +[0-9]+\. ' <<<"$CIKTI" | sed 's/^/  /' ;;
        *)       [[ -n $CIKTI ]] && sed 's/^/  /' <<<"$CIKTI" || printf '  %s(çıktı yok)%s\n' "$S" "$R" ;;
    esac
    printf '%s%s%s\n' "$S" "$CIZGI" "$R"
    printf '%sNe anlama geliyor?%s\n' "$K$MOR" "$R"
    "$yorum"
    bekle
}
detay() { (( TAM )); }      # yalnızca tam modda gösterilen adımlar: detay && adim ...

var()  { grep -q -- "$1" <<<"$CIKTI"; }
kayip() { grep -o '[0-9]*% packet loss' <<<"$CIKTI" | grep -o '^[0-9]*'; }

# ---------------------------------------------------------------- arıza yönetimi
ariza() {   # ariza <olustur|duzelt> <ip|dns|servis>
    if [[ $2 == dns ]]; then sudo "$BETIK/ariza.sh" "$1" "$2"
    else ssh -n "$SUNUCU_SSH" "sudo ~/scripts/ariza.sh $1 $2"; fi
}
temizle() {
    if [[ -n $AKTIF_ARIZA ]]; then
        printf '\n%s🩹 Açık kalan arıza düzeltiliyor: %s%s\n' "$SARI" "$AKTIF_ARIZA" "$R"
        ariza duzelt "$AKTIF_ARIZA" >/dev/null 2>&1 && AKTIF_ARIZA=""
    fi
}
trap temizle EXIT
trap 'exit 130' INT TERM

# ---------------------------------------------------------------- yorumlar
y_adres()   { var "192.168.56.20/24" && iyi "İstemcinin laboratuvar ağındaki adresi 192.168.56.20." ;
              bilgi "/24: adresi 192.168.56 ile başlayan her cihaz aynı ağda, birbirine doğrudan ulaşır."; }
y_rota()    { var "default via 10.0.2.2" && iyi "Ağ geçidi 10.0.2.2: başka ağa (internete) giden her şey buradan çıkar."; }
y_ping_ok() { local k; k=$(kayip)
              if [[ $k == 0 ]]; then iyi "Gönderilen her pakete cevap geldi (%0 kayıp): hedef ulaşılabilir."
                  bilgi "“time=” değeri gidiş-dönüş süresi (milisaniye)."
              else kotu "Paketlerin %$k'i kayboldu."; fi; }
y_arp_ok()  { if var "REACHABLE\|STALE\|DELAY"; then iyi "ARP tablosunda sunucunun kart (MAC) adresi var: “192.168.56.10 kimde?” sorusu cevaplanmış."
                  bilgi "STALE görünmesi normal: kayıt birkaç saniye sonra “eski” sayılır ama geçerlidir."
              else kotu "ARP kaydı yok."; fi; }
y_ss_ok()   { if var ":80 "; then iyi "Sunucuda 80 numaralı portu nginx dinliyor (LISTEN): web servisi çalışıyor."
              else kotu "80 numaralı portu dinleyen program yok."; fi; }
y_http_ok() { iyi "Önce 3 adımlı tanışma: SYN → SYN-ACK → ACK. Sonra sayfa istendi (GET) ve 200 (başarılı) cevabı geldi."
              bilgi "Son satırlardaki FIN: iş bitince bağlantı düzgünce kapatılıyor."; }
y_trace()   { iyi "Tek durak var: sunucu aynı ağda, arada yönlendirici yok."; }
y_teshis()  { if var "Hata: 0"; then iyi "Teşhis betiği tüm kontrolleri geçti: ağ ve servis sağlıklı."
              else bilgi "Teşhis betiği sorunu buldu ve yukarıda çözüm önerisi verdi."; fi; }

y_ip_olustur() { bilgi "Sunucunun adresi 192.168.56.10 yerine 192.168.65.10 yapıldı: sunucu başka bir ağa “taşındı”."; }
y_ip_ping()    { if var "Unreachable" || [[ $(kayip) == 100 ]]; then kotu "Hiç cevap yok (%100 kayıp): 192.168.56.10 adresine ulaşılamıyor."
                     var "Unreachable" && bilgi "“Destination Host Unreachable”: istemci bu adresin sahibini ağda bulamadı."
                 else bilgi "Beklenmedik sonuç."; fi; }
y_ip_arp()     { kotu "İstemci “192.168.56.10 kimde?” diye soruyor ama kimse “bende” demiyor."
                 var "No route to host" && bilgi "“No route to host”: bu adreste cihaz bulunamadığı için bağlantı hiç başlayamadı."
                 bilgi "Sonuç: bu IP adresine sahip bir cihaz ağda yok → adres hatası."; }
y_ip_neigh()   { if var "FAILED\|INCOMPLETE"; then kotu "ARP kaydı FAILED: “192.168.56.10 kimde?” sorusuna cevap gelmedi, adresin sahibi yok."
                 else bilgi "ARP kaydı henüz düşmemiş olabilir; birkaç saniye sonra FAILED olur."; fi; }
y_ip_sunucu()  { if var "192.168.65.10"; then kotu "Sunucunun adresi 192.168.65.10: istemciyle (192.168.56.x) aynı ağda değil. Sorun bulundu!"
                 else bilgi "Beklenmedik sonuç."; fi; }
y_ip_duzelt()  { iyi "Doğru adres kalıcı ayardan (netplan) geri yüklendi."; }

y_dns_olustur(){ bilgi "İstemcinin DNS sunucusu, ağda olmayan 192.168.56.53 adresine çevrildi (rehber kayboldu)."; }
y_dns_isim()   { var "Temporary failure in name resolution" && kotu "“google.com” adı IP adresine çevrilemedi: isim çözümleme başarısız."; }
y_dns_ip()     { if [[ $(kayip) == 0 ]]; then iyi "Adresle (8.8.8.8) ping çalışıyor: internet bağlantısı sağlam."
                     bilgi "Adresle oluyor, isimle olmuyor → sorun DNS'te."
                 else kotu "Adresle de erişim yok: sorun DNS'ten önce, internet bağlantısında."; fi; }
y_dns_conf()   { var "192.168.56.53" && kotu "Ayarlı DNS sunucusu 192.168.56.53: bu adreste bir DNS sunucusu yok."; }
y_dns_dig()    { var "no servers could be reached" && kotu "Ayarlı DNS sunucusuna hiç ulaşılamadı."; }
y_dns_dig8()   { if [[ $CIKTI =~ [0-9]+\.[0-9]+\.[0-9]+\.[0-9]+ ]]; then iyi "Başka bir DNS'e (8.8.8.8) sorunca cevap geldi: sorun bizim DNS ayarımızda."
                 else bilgi "Cevap gelmedi."; fi; }
y_dns_paket()  { kotu "İstemci DNS sunucusunu (192.168.56.53) arıyor ama ağda böyle bir cihaz yok: soru hiç gönderilemiyor."; }
y_dns_duzelt() { var "NOERROR" && iyi "DNS ayarı geri yüklendi: isimler yeniden çözülüyor (NOERROR = başarılı)."; }

y_srv_olustur(){ bilgi "Sunucudaki web servisi (nginx) durduruldu. Makine ve ağ çalışmaya devam ediyor."; }
y_srv_ping()   { [[ $(kayip) == 0 ]] && iyi "Ping çalışıyor: sunucu açık ve ağdan ulaşılabilir."
                 bilgi "Ama ping'in çalışması web sitesinin çalıştığını göstermez."; }
y_srv_curl()   { var "Couldn't connect" && kotu "Web sitesine bağlanılamadı."
                 bilgi "curl'ün mesajı nedeni söylemiyor; nc ile asıl nedene bakacağız."; }
y_srv_nc()     { var "refused" && kotu "“Connection refused”: sunucu cevap verdi ama bağlantıyı reddetti → port kapalı."; }
y_srv_paket()  { kotu "Bağlantı isteğine (SYN) anında “port kapalı” (RST) cevabı geldi."
                 bilgi "Makine ayakta (hemen cevap veriyor) ama 80 numaralı portu dinleyen program yok."; }
y_srv_ss()     { if var ":80 "; then bilgi "Port açık görünüyor."
                 else kotu "80 numaralı portu dinleyen program yok: web servisi çalışmıyor."; fi; }
y_srv_durum()  { var "inactive" && kotu "nginx durmuş (inactive). Sorun bulundu!"; }
y_srv_duzelt() { iyi "nginx yeniden başlatıldı."; }
y_srv_dogrula(){ var "200 OK" && iyi "Web sitesi yeniden açılıyor: HTTP 200 OK."; }

# ---------------------------------------------------------------- senaryolar
TCPDUMP="sudo timeout 6 tcpdump -i enp0s8 -nn -t -l"

normal() {
    bolum "Normal durum" "Önce her şey çalışırken ağ nasıl görünüyor, ona bakıyoruz."
    adim istemci "İstemcinin IP adresi" "ip -br addr show enp0s8" y_adres
    detay && adim istemci "İnternete çıkış kapısı (ağ geçidi)" "ip route | grep default" y_rota
    adim istemci "Sunucuya ulaşabiliyor muyuz?" "ping -c 3 web.lab.local" y_ping_ok
    detay && adim istemci "ARP tablosu: sunucunun kart adresi biliniyor mu?" "ip neigh show 192.168.56.10" y_arp_ok
    adim sunucu "Sunucuda web servisi portu dinliyor mu?" "sudo ss -tlnp | grep ':80 '" y_ss_ok
    adim istemci "Web sayfası isterken ağda neler oluyor? (tcpdump)" \
        "$TCPDUMP 'tcp port 80' & sleep 2; curl -s -o /dev/null http://web.lab.local; wait" y_http_ok tcpdump
    detay && adim istemci "Sunucuya giden yol (traceroute)" "traceroute -n -w 1 192.168.56.10" y_trace
    adim istemci "Teşhis betiği: tüm kontroller" "sudo $BETIK/ag_teshis.sh -t web.lab.local" y_teshis teshis
}

senaryo_ip() {
    bolum "Arıza 1: Hatalı IP adresi" "Sunucunun adresini yanlış yazıyoruz ve istemciden ne göründüğüne bakıyoruz."
    adim sunucu "🔧 Arızayı oluştur" "sudo ~/scripts/ariza.sh olustur ip" y_ip_olustur && AKTIF_ARIZA=ip
    # İstemci sunucunun kart adresini birkaç saniye önbellekte (ARP) tutar; gerçek hayatta bu kayıt
    # kendiliğinden düşer. Gösterimde beklememek için önbellekteki kaydı siliyoruz.
    (( KURU )) || sudo ip neigh flush to 192.168.56.10 dev enp0s8 2>/dev/null || true
    adim istemci "Belirti: sunucuya ping" "ping -c 3 -W 1 192.168.56.10" y_ip_ping
    adim istemci "Paketlere bakalım (tcpdump, ARP)" \
        "$TCPDUMP arp & sleep 2; nc -zv -w 3 192.168.56.10 80; wait" y_ip_arp tcpdump
    detay && adim istemci "ARP tablosu" "ip neigh show 192.168.56.10" y_ip_neigh
    adim sunucu "Sunucunun adresi ne?" "ip -br addr show enp0s8" y_ip_sunucu
    detay && adim istemci "Teşhis betiği" "sudo $BETIK/ag_teshis.sh -t 192.168.56.10" y_teshis teshis
    adim sunucu "🩹 Çözüm: doğru adresi geri yükle" "sudo ~/scripts/ariza.sh duzelt ip" y_ip_duzelt && AKTIF_ARIZA=""
    adim istemci "Doğrulama" "ping -c 2 192.168.56.10" y_ping_ok
}

senaryo_dns() {
    bolum "Arıza 2: DNS sorunu" "İstemcinin DNS ayarını bozuyoruz: isimler adrese çevrilemeyecek."
    adim istemci "🔧 Arızayı oluştur" "sudo $BETIK/ariza.sh olustur dns" y_dns_olustur && AKTIF_ARIZA=dns
    adim istemci "Belirti: isimle ping" "ping -c 2 google.com" y_dns_isim
    adim istemci "Adresle ping: internet var mı?" "ping -c 2 8.8.8.8" y_dns_ip
    detay && adim istemci "DNS ayarı" "cat /etc/resolv.conf" y_dns_conf
    adim istemci "Ayarlı DNS sunucusuna sor" "dig google.com | grep -E 'status|no servers'" y_dns_dig
    adim istemci "Başka bir DNS sunucusuna sor" "dig @8.8.8.8 google.com +short" y_dns_dig8
    detay && adim istemci "Paketlere bakalım (tcpdump)" \
        "$TCPDUMP 'arp or udp port 53' & sleep 2; dig +tries=1 +time=2 google.com >/dev/null; wait" y_dns_paket tcpdump
    detay && adim istemci "Teşhis betiği" "sudo $BETIK/ag_teshis.sh -t web.lab.local" y_teshis teshis
    adim istemci "🩹 Çözüm ve doğrulama" "sudo $BETIK/ariza.sh duzelt dns >/dev/null; dig google.com | grep status" y_dns_duzelt && AKTIF_ARIZA=""
}

senaryo_servis() {
    bolum "Arıza 3: Kapalı servis" "Sunucu açık, ağ sağlam; ama web servisini durduruyoruz."
    adim sunucu "🔧 Arızayı oluştur" "sudo ~/scripts/ariza.sh olustur servis" y_srv_olustur && AKTIF_ARIZA=servis
    adim istemci "Belirti: ping çalışıyor mu?" "ping -c 2 web.lab.local" y_srv_ping
    adim istemci "Belirti: web sitesi" "curl -sS http://web.lab.local" y_srv_curl
    detay && adim istemci "Asıl neden ne? (nc)" "nc -zv -w 3 192.168.56.10 80" y_srv_nc
    adim istemci "Paketlere bakalım (tcpdump)" \
        "$TCPDUMP 'tcp port 80' & sleep 2; nc -zv -w 3 192.168.56.10 80; wait" y_srv_paket tcpdump
    adim sunucu "Sunucuda 80 numaralı portu dinleyen var mı?" "sudo ss -tlnp | grep ':80 '" y_srv_ss
    detay && adim sunucu "Servisin durumu" "systemctl is-active nginx" y_srv_durum
    detay && adim istemci "Teşhis betiği" "sudo $BETIK/ag_teshis.sh -t web.lab.local" y_teshis teshis
    adim sunucu "🩹 Çözüm: servisi başlat" "sudo ~/scripts/ariza.sh duzelt servis" y_srv_duzelt && AKTIF_ARIZA=""
    adim istemci "Doğrulama" "curl -sI http://web.lab.local | head -1" y_srv_dogrula
}

# ---------------------------------------------------------------- başlangıç
if ! ssh -n -o ConnectTimeout=5 "$SUNUCU_SSH" true 2>/dev/null; then
    echo "❌ Sunucuya yönetim yolundan ($SUNUCU_SSH) bağlanılamadı."
    echo "   README'deki kurulumu (vm_olustur.ps1) yapın veya KILAVUZ.md'deki 'sunum.sh hazırlığı' adımına bakın."
    exit 1
fi
sudo -n true 2>/dev/null || { echo "❌ sudo şifresiz çalışmıyor (ogrenci için NOPASSWD gerekli)."; exit 1; }

if [[ -z $SECIM ]]; then
    clear 2>/dev/null || true
    printf '%s🧭 Linux Ağ Sorunlarını Teşhis Etme — etkileşimli gösterim%s  (%s mod)\n\n' "$K" "$R" "$( ((TAM)) && echo tam || echo kısa)"
    printf '  1) Normal durum\n  2) Arıza 1: Hatalı IP\n  3) Arıza 2: DNS sorunu\n  4) Arıza 3: Kapalı servis\n  5) Hepsi sırayla\n  q) Çıkış\n\nSeçim: '
    read -rn1 s </dev/tty; echo
    case $s in 1) SECIM=normal ;; 2) SECIM=ip ;; 3) SECIM=dns ;; 4) SECIM=servis ;; 5) SECIM=hepsi ;; *) exit 0 ;; esac
fi

case $SECIM in
    normal) calistir normal ;;
    ip)     calistir senaryo_ip ;;
    dns)    calistir senaryo_dns ;;
    servis) calistir senaryo_servis ;;
    hepsi)  BOLUM_TOPLAM=4
            calistir normal; calistir senaryo_ip; calistir senaryo_dns; calistir senaryo_servis ;;
esac
printf '\n%s✅ Gösterim bitti. Laboratuvar normal durumda.%s\n' "$K$YESIL" "$R"
