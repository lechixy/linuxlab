# Grup 12 — Linux Ağ Sorunlarını Teşhis Etme

**Kazanımlar:** Ağ yapılandırması, paket inceleme, sorun giderme, teşhis otomasyonu
**İlgili alanlar:** Ağ mühendisliği, Linux teknik destek, altyapı operasyonları

> Bu rapordaki tüm komut çıktıları, 14.12.2026 tarihinde kurulan laboratuvardaki iki sanal makineden alınmış gerçek çıktılardır.

---

## 1. Temel Kavramlar

| Kavram | Tanım | Linux'ta görme |
|---|---|---|
| **IP adresi** | Ağdaki bir arayüzün mantıksal adresi. IPv4: 32 bit, 4 sekizli (`192.168.56.10`). | `ip addr` |
| **Alt ağ (subnet) / maske** | IP'nin hangi kısmının *ağ*, hangisinin *ana makine* olduğunu belirler. `/24` = `255.255.255.0` → ilk 3 sekizli ağ, 254 kullanılabilir adres. Aynı alt ağdaki makineler yönlendiriciye gerek duymadan (ARP ile) doğrudan konuşur. | `ip -br addr` |
| **Ağ geçidi (gateway)** | Başka bir alt ağa giden paketlerin gönderildiği yönlendirici. "Varsayılan rota" ile tanımlanır. | `ip route` |
| **DNS** | Alan adlarını IP'ye çeviren sistem (`google.com → 142.250.x.x`). Linux önce `/etc/hosts`'a, sonra `/etc/resolv.conf`'taki DNS sunucusuna bakar (`/etc/nsswitch.conf` sırası). | `resolvectl status`, `dig`, `getent hosts` |
| **Port** | Bir makinedeki hangi servise gidileceğini belirten 16 bitlik numara (0–65535). HTTP=80, HTTPS=443, SSH=22, DNS=53. | `ss -tlnp` |
| **ARP** | Aynı alt ağda IP → MAC adresi eşlemesi. | `ip neigh` |
| **TCP el sıkışması** | `SYN → SYN/ACK → ACK`. Port kapalıysa sunucu `RST` döner (*Connection refused*); güvenlik duvarı paketi düşürürse yanıt gelmez (*timeout*). | `tcpdump` |

### OSI'ye göre teşhis sırası (aşağıdan yukarı)

```
7 Uygulama   curl http://...            → servis yanıt veriyor mu?
4 Taşıma     ss -tlnp, /dev/tcp, nc     → port açık mı?
  (DNS)      dig, getent                → ad çözülüyor mu?
3 Ağ         ping, ip route, traceroute → IP erişimi ve yol var mı?
2 Veri bağı  ip neigh (ARP)             → MAC çözülüyor mu?
1 Fiziksel   ip link                    → arayüz UP mı?
```
Alt katman bozuksa üst katman testleri anlamsızdır; bu yüzden teşhis betiği de bu sırayla ilerler.

---

## 2. Laboratuvar Ortamı

```
          ┌──────────────── Host-Only Ağ 192.168.56.0/24 ───────────────┐
          │                                                              │
 ┌────────┴─────────┐                                        ┌───────────┴──────┐
 │ VM1: sunucu      │   enp0s8                      enp0s8   │ VM2: istemci     │
 │ 192.168.56.10/24 │ ◄────────── HTTP :80 ────────────────► │ 192.168.56.20/24 │
 │ nginx            │                                        │ ag_teshis.sh     │
 └────────┬─────────┘                                        └───────────┬──────┘
          │ enp0s3 (NAT, DHCP 10.0.2.15, GW 10.0.2.2) → İnternet / DNS   │
          └──────────────────────────────────────────────────────────────┘
```

| Özellik | Değer |
|---|---|
| Sanallaştırma | Oracle VirtualBox 7.2 (Windows 11 ana makine) |
| İşletim sistemi | Ubuntu Server 24.04.5 LTS (resmi bulut imajı) |
| Kaynaklar (her VM) | 1 vCPU, 2 GB RAM, 10 GB disk |
| Adaptör 1 (`enp0s3`) | NAT — internet ve DNS, DHCP ile `10.0.2.15/24`, ağ geçidi `10.0.2.2` |
| Adaptör 2 (`enp0s8`) | Host-Only — VM'ler arası, sabit IP (sunucu `.10`, istemci `.20`) |
| Web servisi | nginx, sunucuda TCP 80 |
| Ad kaydı | `/etc/hosts`: `192.168.56.10  web.lab.local sunucu` |

### Kurulum

```bash
sudo ./kurulum.sh sunucu     # VM1'de
sudo ./kurulum.sh istemci    # VM2'de
```

`kurulum.sh` şunları yapar: araçları kurar (`iproute2`, `traceroute`, `tcpdump`, `dnsutils`, `curl`, `netcat`), netplan ile sabit IP verir, `/etc/hosts`'a `web.lab.local` kaydı ekler, sunucuda nginx'i kurup örnek sayfa yayınlar.

Netplan dosyası (`/etc/netplan/60-lab.yaml`, sunucu):
```yaml
network:
  version: 2
  ethernets:
    enp0s8:
      dhcp4: false
      addresses: [192.168.56.10/24]
```

---

## 3. Araçların Kullanımı ve Normal Durum

Aşağıdaki çıktılar her şey çalışırken istemciden alınmıştır.

![İstemcide ip, ping, traceroute, curl ve resolvectl çıktıları](gorseller/normal_istemci_komutlar.webp)

### `ip` — arayüz, adres, rota, ARP
```
ogrenci@istemci:~$ ip -br addr
lo               UNKNOWN        127.0.0.1/8 ::1/128
enp0s3           UP             10.0.2.15/24 metric 100 fd17:625c:f037:2:a00:27ff:fe4f:243b/64 ...
enp0s8           UP             192.168.56.20/24 fe80::a00:27ff:fedc:da0e/64

ogrenci@istemci:~$ ip route
default via 10.0.2.2 dev enp0s3 proto dhcp src 10.0.2.15 metric 100
10.0.2.0/24 dev enp0s3 proto kernel scope link src 10.0.2.15 metric 100
192.168.56.0/24 dev enp0s8 proto kernel scope link src 192.168.56.20

ogrenci@istemci:~$ ip neigh
10.0.2.2 dev enp0s3 lladdr 52:54:00:12:35:00 REACHABLE
192.168.56.10 dev enp0s8 lladdr 08:00:27:0a:6a:36 REACHABLE
```
`default via 10.0.2.2` varsayılan ağ geçididir. `192.168.56.0/24` satırı, sunucunun aynı alt ağda olduğunu ve ona ağ geçidi olmadan doğrudan gidildiğini gösterir.

### `ss` — dinleyen soketler (sunucu)
```
ogrenci@sunucu:~$ sudo ss -tlnp | grep :80
LISTEN 0      511          0.0.0.0:80        0.0.0.0:*    users:(("nginx",pid=807,fd=5),("nginx",pid=806,fd=5))
LISTEN 0      511             [::]:80           [::]:*    users:(("nginx",pid=807,fd=6),("nginx",pid=806,fd=6))
```
`-t` TCP, `-l` dinleyen, `-n` sayısal, `-p` süreç. Süreç adı (`users:`) yalnızca `sudo` ile görünür.

### `ping` — ICMP erişilebilirlik
```
ogrenci@istemci:~$ ping -c 4 192.168.56.10
64 bytes from 192.168.56.10: icmp_seq=1 ttl=64 time=2.74 ms
...
4 packets transmitted, 4 received, 0% packet loss, time 3006ms
rtt min/avg/max/mdev = 2.057/2.843/3.427/0.515 ms
```

### `traceroute` — paketin yolu
```
ogrenci@istemci:~$ traceroute -n 192.168.56.10
 1  192.168.56.10  3.206 ms  2.201 ms  1.573 ms

ogrenci@istemci:~$ traceroute -n -w 2 -m 10 8.8.8.8
 1  10.0.2.2  0.852 ms  1.717 ms  1.798 ms
 2  * * *
 ...
10  * * *
```
Sunucuya tek atlamada ulaşılır (aynı alt ağ). İnternete giden yolda 1. atlama VirtualBox NAT ağ geçididir (`10.0.2.2`); VirtualBox NAT, ara yönlendiricilerin "TTL exceeded" yanıtlarını VM'e iletmediği için sonraki atlamalar `* * *` görünür. Bu bir arıza değil, NAT'ın gerçek yolu gizlemesidir.

### `tcpdump` — paket yakalama
Normal bir HTTP isteğinin paketleri (sunucuda `sudo tcpdump -i enp0s8 -nn 'tcp port 80 or icmp'`):

![tcpdump ile HTTP isteğinin yakalanması](gorseller/normal_tcpdump_http.webp)

```
192.168.56.20.41618 > 192.168.56.10.80: Flags [S]    ← SYN
192.168.56.10.80 > 192.168.56.20.41618: Flags [S.]   ← SYN-ACK
192.168.56.20.41618 > 192.168.56.10.80: Flags [.]    ← ACK (bağlantı kuruldu)
192.168.56.20.41618 > 192.168.56.10.80: Flags [P.], length 76: HTTP: GET / HTTP/1.1
192.168.56.10.80 > 192.168.56.20.41618: Flags [P.], length 434: HTTP: HTTP/1.1 200 OK
192.168.56.20.41618 > 192.168.56.10.80: Flags [F.]   ← FIN (kapanış)
192.168.56.10.80 > 192.168.56.20.41618: Flags [F.]
192.168.56.20.41618 > 192.168.56.10.80: Flags [.]
```
TCP bayrakları: `[S]` SYN, `[S.]` SYN-ACK, `[.]` ACK, `[P.]` veri, `[R.]` RST, `[F.]` FIN.

Diğer kullanışlı filtreler:
```bash
sudo tcpdump -i enp0s8 -nn arp                   # ARP istek/yanıtları
sudo tcpdump -i enp0s8 -nn 'udp port 53 or arp'  # DNS sorguları
sudo tcpdump -i enp0s8 -nn -w yakalama.pcap      # dosyaya (Wireshark ile açılır)
```

---

## 4. Arıza Senaryoları

Arızalar `scripts/ariza.sh` ile oluşturulur ve düzeltilir:
```bash
sudo ./ariza.sh olustur <ip|dns|servis>
sudo ./ariza.sh duzelt  <ip|dns|servis>
```

### Senaryo 1 — Hatalı IP Adresi

**Oluşturma (sunucu):** `sudo ./ariza.sh olustur ip` → sunucunun IP'si `192.168.56.10/24` yerine `192.168.65.10/24` yapılır (yazım hatası simülasyonu: 56 → 65).

**Belirtiler (istemci):**
```
ogrenci@istemci:~$ ping -c 4 192.168.56.10
PING 192.168.56.10 (192.168.56.10) 56(84) bytes of data.
From 192.168.56.20 icmp_seq=1 Destination Host Unreachable
From 192.168.56.20 icmp_seq=2 Destination Host Unreachable
From 192.168.56.20 icmp_seq=3 Destination Host Unreachable
From 192.168.56.20 icmp_seq=4 Destination Host Unreachable
--- 192.168.56.10 ping statistics ---
4 packets transmitted, 0 received, +4 errors, 100% packet loss, time 3158ms

ogrenci@istemci:~$ curl -sS http://web.lab.local
curl: (7) Failed to connect to web.lab.local port 80 after 5526 ms: Couldn't connect to server

ogrenci@istemci:~$ nc -zv -w 5 192.168.56.10 80
nc: connect to 192.168.56.10 port 80 (tcp) failed: No route to host
```
Hata mesajı istemcinin kendi adresinden (`From 192.168.56.20`) geliyor: paket ağa hiç çıkamamış.

**Teşhis adımları:**
1. `ip -br addr` → istemcinin `enp0s8` arayüzü `UP` ve `192.168.56.20/24` adresli; istemci tarafı sağlam.
2. ARP tablosu:
   ```
   ogrenci@istemci:~$ ip neigh show 192.168.56.10
   192.168.56.10 dev enp0s8 FAILED
   ```
   MAC adresi alınamıyor.
3. Paket yakalama (`sudo tcpdump -i enp0s8 -nn arp`):
   ```
   14:20:41.971322 ARP, Request who-has 192.168.56.10 tell 192.168.56.20, length 28
   14:20:43.037112 ARP, Request who-has 192.168.56.10 tell 192.168.56.20, length 28
   14:20:44.098228 ARP, Request who-has 192.168.56.10 tell 192.168.56.20, length 28
   14:20:45.129699 ARP, Request who-has 192.168.56.10 tell 192.168.56.20, length 28
   ```
   İstekler gidiyor, **hiç Reply yok** → bu IP bu ağda kimsede değil.
4. Sunucuda adres kontrolü:
   ```
   ogrenci@sunucu:~$ ip -br addr show enp0s8
   enp0s8           UP             192.168.65.10/24 fe80::a00:27ff:fe0a:6a36/64
   ```
   Sunucu `192.168.65.0/24` ağında; istemcinin ağıyla (`192.168.56.0/24`) ortak değil.
5. Teşhis betiği (`sudo ./ag_teshis.sh -t 192.168.56.10 -c 3`) — bkz. Bölüm 5, Senaryo 1 çıktısı.

**Çözüm:**
```bash
sudo ./ariza.sh duzelt ip     # adresi temizler ve netplan apply ile kalıcı ayarı geri yükler
# Elle:
sudo ip addr del 192.168.65.10/24 dev enp0s8
sudo ip addr add 192.168.56.10/24 dev enp0s8
```
**Doğrulama:**
```
ogrenci@sunucu:~$ ip -br addr show enp0s8
enp0s8           UP             192.168.56.10/24
ogrenci@istemci:~$ ping -c 1 192.168.56.10
64 bytes from 192.168.56.10: icmp_seq=1 ttl=64 time=3.03 ms
1 packets transmitted, 1 received, 0% packet loss, time 0ms
```

**Ders:** IP ve maske her iki uçta aynı alt ağı tanımlamalı. Kalıcı ayar `ip` ile değil netplan ile yapılmalı (`ip` değişiklikleri yeniden başlatınca kaybolur).

---

### Senaryo 2 — DNS Sorunu

**Oluşturma (istemci):** `sudo ./ariza.sh olustur dns` → `/etc/resolv.conf` içindeki DNS sunucusu `192.168.56.53` yapılır (host-only ağda böyle bir makine yok).

> Not: İlk denemede internetteki bir test adresi (`192.0.2.53`) kullanıldı, ancak arıza oluşmadı: laboratuvarın bağlı olduğu ağ, 53. porta giden DNS trafiğini yakalayıp yine de yanıtlıyor. Bu yüzden ağda olmayan yerel bir adres seçildi.

**Belirtiler:**
```
ogrenci@istemci:~$ ping -c 2 google.com
ping: google.com: Temporary failure in name resolution

ogrenci@istemci:~$ ping -c 2 8.8.8.8
2 packets transmitted, 2 received, 0% packet loss, time 1001ms     ← IP ile internet ÇALIŞIYOR
rtt min/avg/max/mdev = 22.571/23.065/23.560/0.494 ms
```
İlginç nokta: `curl http://web.lab.local` **çalışmaya devam eder**, çünkü bu ad `/etc/hosts`'tan çözülür, DNS'e gidilmez.

**Teşhis adımları:**
1. `ping 8.8.8.8` başarılı → ağ katmanı ve ağ geçidi sağlam; sorun ad çözümlemede.
2. Yapılandırılmış DNS sunucusu:
   ```
   ogrenci@istemci:~$ cat /etc/resolv.conf
   nameserver 192.168.56.53
   options timeout:1 attempts:1
   ```
3. Yapılandırılmış sunucuya ve bilinen iyi bir sunucuya sorgu:
   ```
   ogrenci@istemci:~$ dig google.com
   ;; communications error to 192.168.56.53#53: timed out
   ;; no servers could be reached

   ogrenci@istemci:~$ dig @8.8.8.8 google.com
   ;; ->>HEADER<<- opcode: QUERY, status: NOERROR, id: 21265
   google.com.		70	IN	A	172.253.130.101
   google.com.		70	IN	A	172.253.130.100
   ```
   Başka bir sunucu yanıt veriyor → sorun kesin olarak yapılandırılmış DNS sunucusunda.
4. Paket yakalama (`sudo tcpdump -i enp0s8 -nn 'udp port 53 or arp'`, ardından `dig google.com`):
   ```
   14:21:20.835999 ARP, Request who-has 192.168.56.53 tell 192.168.56.20, length 28
   14:21:21.854101 ARP, Request who-has 192.168.56.53 tell 192.168.56.20, length 28
   ```
   DNS sunucusunun MAC adresi bile bulunamıyor; UDP/53 sorgusu ağa hiç çıkamıyor → DNS sunucusu ağda yok.
5. Teşhis betiği (`sudo ./ag_teshis.sh -t web.lab.local`) — bkz. Bölüm 5, Senaryo 2 çıktısı: "8.8.8.8'e IP ile erişim VAR ama ad çözülmüyor → sorun DNS'te".

**Çözüm:**
```bash
sudo ./ariza.sh duzelt dns
# Elle: Ubuntu'da resolv.conf, systemd-resolved'a bağlı bir sembolik bağ olmalı
sudo ln -sf /run/systemd/resolve/stub-resolv.conf /etc/resolv.conf
sudo resolvectl flush-caches
# Kalıcı DNS ayarı netplan'da:
#   nameservers: { addresses: [1.1.1.1, 8.8.8.8] }
```
**Doğrulama:**
```
ogrenci@istemci:~$ ls -l /etc/resolv.conf
lrwxrwxrwx 1 root root 39 Dec 13 18:56 /etc/resolv.conf -> ../run/systemd/resolve/stub-resolv.conf
ogrenci@istemci:~$ dig google.com | grep status
;; ->>HEADER<<- opcode: QUERY, status: NOERROR, id: 47214
```

**Ders:** "İnternet yok" şikâyetinin büyük kısmı DNS'tir. Ayırt etmenin en hızlı yolu: **IP ile ping çalışıyor, ad ile çalışmıyor → DNS.**

---

### Senaryo 3 — Kapalı Servis

**Oluşturma (sunucu):** `sudo ./ariza.sh olustur servis` → `systemctl stop nginx`.

**Belirtiler (istemci):**
```
ogrenci@istemci:~$ ping -c 2 web.lab.local
2 packets transmitted, 2 received, 0% packet loss, time 1005ms     ← makine ayakta

ogrenci@istemci:~$ curl -sS http://web.lab.local
curl: (7) Failed to connect to web.lab.local port 80 after 4 ms: Couldn't connect to server

ogrenci@istemci:~$ nc -zv 192.168.56.10 80
nc: connect to 192.168.56.10 port 80 (tcp) failed: Connection refused
```
Hata 4 ms içinde geliyor: sunucu bağlantıyı anında reddediyor.

**Teşhis adımları:**
1. `ping` çalışıyor, ad çözülüyor → IP ve DNS sağlam; sorun taşıma/uygulama katmanında.
2. `nc -zv` → `Connection refused`. **Refused** (anında red) ile **timeout** (yanıtsız) farklıdır:
   - *Refused* → makineye ulaşıldı, portu dinleyen süreç yok.
   - *Timeout* → güvenlik duvarı paketi düşürüyor veya makine yok.
3. Paket yakalama (`sudo tcpdump -i enp0s8 -nn tcp port 80`):
   ```
   14:21:32.363464 IP 192.168.56.20.36666 > 192.168.56.10.80: Flags [S], seq 2812060228, win 64240, ...
   14:21:32.367067 IP 192.168.56.10.80 > 192.168.56.20.36666: Flags [R.], seq 0, ack 2812060229, win 0, length 0
   ```
   SYN'e **RST** dönüyor → sunucunun işletim sistemi "bu portta kimse yok" diyor.
4. Sunucuda:
   ```
   ogrenci@sunucu:~$ sudo ss -tlnp | grep :80
   (çıktı yok — 80 portunu dinleyen süreç yok)

   ogrenci@sunucu:~$ systemctl status nginx --no-pager
   ○ nginx.service - A high performance web server and a reverse proxy server
        Loaded: loaded (/usr/lib/systemd/system/nginx.service; enabled; preset: enabled)
        Active: inactive (dead) since Mon 2026-12-14 14:21:28 UTC; 8s ago
   ```
   Durma nedeni `journalctl -u nginx -n 20` ile incelenir.
5. Teşhis betiği (`sudo ./ag_teshis.sh -t web.lab.local -c 3`) — bkz. Bölüm 5, Senaryo 3 çıktısı.

**Çözüm:**
```bash
sudo systemctl start nginx
sudo systemctl enable nginx      # açılışta otomatik başlasın
```
**Doğrulama:**
```
ogrenci@sunucu:~$ sudo ss -tlnp | grep :80
LISTEN 0      511          0.0.0.0:80        0.0.0.0:*    users:(("nginx",pid=2784,fd=5),("nginx",pid=2782,fd=5))
ogrenci@istemci:~$ curl -sI http://web.lab.local | head -1
HTTP/1.1 200 OK
```
Servis başlamıyorsa: `sudo nginx -t` (yapılandırma sözdizimi), `journalctl -xeu nginx` (port başka bir süreçte mi?).

**Ders:** `ping`'in başarılı olması servisin çalıştığını göstermez; ICMP ile TCP/80 farklı şeylerdir.

**Ek varyasyon (güvenlik duvarı):** `sudo ufw deny 80/tcp` (ufw etkinken) → istemcide bağlantı **timeout** olur, tcpdump'ta SYN'e hiç yanıt gelmez. Bu fark, kapalı servisi güvenlik duvarından ayırmayı sağlar.

---

### Senaryoların Karşılaştırması

| | Hatalı IP | DNS sorunu | Kapalı servis |
|---|---|---|---|
| `ping <IP>` | ✗ Destination Host Unreachable | ✓ | ✓ |
| `ping <ad>` | ✗ | ✗ Temporary failure in name resolution | ✓ |
| `ip neigh` | FAILED | normal | REACHABLE |
| `dig` | — | no servers could be reached | — |
| `curl` | Couldn't connect (~3–5 sn) | Could not resolve host | Couldn't connect (4 ms) |
| `nc -zv` | No route to host | — | Connection refused |
| tcpdump | Yanıtsız ARP (sunucu için) | Yanıtsız ARP (DNS sunucusu için) | SYN → RST |
| Katman | 2–3 | 7 (ad çözümleme) | 4 |

---

## 5. Teşhis Otomasyonu — `ag_teshis.sh`

### Kullanım
```bash
sudo ./ag_teshis.sh -t web.lab.local -T -c 4      # tam kontrol: traceroute + 4 sn tcpdump
./ag_teshis.sh -t 192.168.56.10 -p 80 -n google.com
```

| Parametre | Anlamı | Varsayılan |
|---|---|---|
| `-t` | Hedef IP/ad (zorunlu) | — |
| `-p` | TCP port | 80 |
| `-n` | DNS testi için alan adı | google.com |
| `-i` | Arayüz | hedefe giden rotadan otomatik |
| `-o` | Rapor dosyası | `ag_rapor_TARİH.txt` |
| `-T` | traceroute çalıştır | kapalı |
| `-c N` | N saniye tcpdump (root) | kapalı |

### Yaptığı kontroller

| # | Kontrol | Kullanılan komut | Hata durumunda öneri |
|---|---|---|---|
| 0 | Araçlar kurulu mu | `command -v` | apt install |
| 1 | Arayüz UP, IPv4 var mı | `ip -br link/addr` | `ip link set up`, netplan |
| 2 | Ağ geçidi var ve yanıt veriyor mu | `ip route`, `ping` | rota/maske kontrolü |
| 3 | Hedefe ping, ARP durumu | `ping`, `ip neigh` | "Unreachable / ARP FAILED → hatalı IP" |
| 4 | DNS sunucusu tanımlı mı, ad çözülüyor mu | `resolvectl`, `getent`, `dig` | IP çalışıp ad çalışmıyorsa → DNS |
| 5 | Port açık mı (refused / timeout ayrımı) | bash `/dev/tcp`, `ss -tln` | refused → servis, timeout → güvenlik duvarı |
| 6 | HTTP yanıt kodu ve süresi | `curl -w %{http_code}` | log kontrolü |
| 7 | (ops.) Yol | `traceroute` | — |
| 8 | (ops.) Paket yakalama ve yorum | `tcpdump` | RST / yanıtsız ARP yorumları |

Sonunda **GEÇTİ / UYARI / HATA** sayıları ve numaralı **çözüm önerileri** listelenir. Çıktı renksiz olarak rapor dosyasına da kaydedilir. Çıkış kodu `0` (sorun yok) / `1` (hata var) olduğundan cron veya izleme sistemlerinde kullanılabilir:
```bash
*/5 * * * * /opt/ag_teshis.sh -t 192.168.56.10 -o /var/log/ag_teshis.txt || logger -t ag_teshis "Ağ hatası"
```

### Test sonuçları (istemciden, 14.12.2026)

| Durum | Komut | Geçti | Uyarı | Hata | Çıkış kodu |
|---|---|---|---|---|---|
| Normal | `-t web.lab.local -T -c 4` | 16 | 0 | 0 | 0 |
| Senaryo 1 — hatalı IP | `-t 192.168.56.10 -c 3` | 12 | 0 | 4 | 1 |
| Senaryo 2 — DNS | `-t web.lab.local` | 15 | 1 | 1 | 1 |
| Senaryo 3 — kapalı servis | `-t web.lab.local -c 3` | 14 | 0 | 2 | 1 |

### Normal durum (özet)
```
=== 3. Hedef erişimi (ping / ip neigh) ===
  [GEÇTİ] web.lab.local ping'e yanıt veriyor
=== 4. Ad çözümleme (DNS) ===
          /etc/resolv.conf nameserver: 127.0.0.53
          Etkin DNS sunucuları       : 1.0.0.1 1.1.1.1 fd17:625c:f037:2::3
  [GEÇTİ] google.com -> 142.250.150.139
  [GEÇTİ] Hedef adı web.lab.local -> 192.168.56.10
=== 5. TCP port kontrolü (web.lab.local:80) ===
  [GEÇTİ] Port 80 açık (TCP el sıkışması başarılı)
=== 6. HTTP servis kontrolü (curl) ===
  [GEÇTİ] HTTP 200 (0.007472s)
=== 7. Yol izleme (traceroute) ===
             1  192.168.56.10  0.980 ms
=== ÖZET ===
  Geçti: 16   Uyarı: 0   Hata: 0
```

### Senaryo 1 — hatalı IP
```
=== 3. Hedef erişimi (ping / ip neigh) ===
  [HATA ] 192.168.56.10 ping'e yanıt vermiyor
            3 packets transmitted, 0 received, 100% packet loss, time 2040ms
          ARP kaydı: 192.168.56.10 dev enp0s8 FAILED
  [HATA ] ARP kaydı başarısız -> hedef bu alt ağda yanıt vermiyor
=== 5. TCP port kontrolü (192.168.56.10:80) ===
  [HATA ] Port 80 erişilemez: No route to host
=== 6. HTTP servis kontrolü (curl) ===
  [HATA ] HTTP yanıtı alınamadı
=== 8. Paket yakalama (tcpdump, 3s) ===
            15:35:59.683364 ARP, Request who-has 192.168.56.10 tell 192.168.56.20, length 28
          -> ARP istekleri yanıtsız: hedef IP bu ağda yok (hatalı IP).
=== ÖZET ===
  Geçti: 12   Uyarı: 0   Hata: 4
  Çözüm önerileri:
   1. 'Destination Host Unreachable': ARP çözülemiyor. Hedef IP yanlış ya da farklı alt ağda
      olabilir. Her iki makinede 'ip -br addr' karşılaştırın.
   2. 'No route to host': hedefe katman 2/3'te ulaşılamıyor (hatalı IP, ARP yanıtı yok veya ICMP reject).
```

### Senaryo 2 — DNS sorunu
```
=== 3. Hedef erişimi (ping / ip neigh) ===
  [GEÇTİ] web.lab.local ping'e yanıt veriyor
=== 4. Ad çözümleme (DNS) ===
          /etc/resolv.conf nameserver: 192.168.56.53
          Etkin DNS sunucuları       : 192.168.56.53
  [HATA ] google.com çözülemedi
          8.8.8.8'e IP ile erişim VAR ama ad çözülmüyor -> sorun DNS'te.
  [UYARI] dig @192.168.56.53 yanıt vermedi (DNS sunucusuna erişilemiyor)
  [GEÇTİ] Hedef adı web.lab.local -> 192.168.56.10
          /etc/hosts kaydı: 192.168.56.10  web.lab.local sunucu
=== 5. TCP port kontrolü (web.lab.local:80) ===
  [GEÇTİ] Port 80 açık (TCP el sıkışması başarılı)
=== 6. HTTP servis kontrolü (curl) ===
  [GEÇTİ] HTTP 200 (0.010370s)
=== ÖZET ===
  Geçti: 15   Uyarı: 1   Hata: 1
  Çözüm önerileri:
   1. DNS sunucusu hatalı/erişilemez. /etc/resolv.conf veya 'resolvectl dns' kontrol edin;
      test: dig @8.8.8.8 google.com
```
Web sitesi hâlâ erişilebilir (HTTP 200), çünkü `web.lab.local` DNS'e değil `/etc/hosts`'a bağlı.

### Senaryo 3 — kapalı servis
```
=== 3. Hedef erişimi (ping / ip neigh) ===
  [GEÇTİ] web.lab.local ping'e yanıt veriyor
=== 4. Ad çözümleme (DNS) ===
  [GEÇTİ] google.com -> 74.125.131.101
  [GEÇTİ] Hedef adı web.lab.local -> 192.168.56.10
=== 5. TCP port kontrolü (web.lab.local:80) ===
  [HATA ] Port 80 bağlantı reddedildi (Connection refused / TCP RST)
=== 6. HTTP servis kontrolü (curl) ===
  [HATA ] HTTP yanıtı alınamadı
=== 8. Paket yakalama (tcpdump, 3s) ===
            15:41:12.725559 IP 192.168.56.20 > 192.168.56.10: ICMP echo request, id 1525, seq 1, length 64
            15:41:12.729408 IP 192.168.56.10 > 192.168.56.20: ICMP echo reply, id 1525, seq 1, length 64
            15:41:12.760466 IP 192.168.56.20.58852 > 192.168.56.10.80: Flags [S], seq 419639231, ...
            15:41:12.762084 IP 192.168.56.10.80 > 192.168.56.20.58852: Flags [R.], seq 0, ack 419639232, win 0, length 0
          -> RST paketi görüldü: port kapalı (servis çalışmıyor).
=== ÖZET ===
  Geçti: 14   Uyarı: 0   Hata: 2
  Çözüm önerileri:
   1. Sunucuya ulaşılıyor ama 80 portunu dinleyen servis yok. Sunucuda: sudo ss -tlnp | grep :80 ;
      sudo systemctl status nginx ; sudo systemctl start nginx
```
ICMP (ping) yanıt alırken TCP/80'e RST dönmesi, makinenin ayakta ama servisin kapalı olduğunu kanıtlıyor.

### Geliştirme sırasında bulunan ve düzeltilen hatalar
- **Kilitlenme:** Paket yakalama bölümünde argümansız `wait`, çıktıyı rapor dosyasına yazan `tee` sürecini de beklediği için betik bitmiyordu. `wait "$dump_pid"` ile yalnızca tcpdump beklenerek çözüldü.
- **Yanlış öneri:** Hatalı IP senaryosunda ping çıktısında "Unreachable" yazısı her zaman yer almadığından betik "ICMP engelleniyor olabilir" diyordu. ARP tablosundaki `FAILED` durumu da kontrol edilerek doğru öneri ("hedef IP yanlış") verilmesi sağlandı.
- **Yanıltıcı DNS bilgisi:** `resolv.conf` systemd-resolved'ı atladığında betik yine resolved'ın sunucularını gösteriyordu; artık hangisinin etkin olduğuna bakılıyor.

---

## 6. Sonuç

- Ağ sorunları **katman katman** (fiziksel → ARP → IP → DNS → port → uygulama) ele alındığında hızla daraltılabilir.
- Üç senaryo üç farklı katmanı temsil eder ve her biri tcpdump'ta farklı bir "imza" bırakır: hedef için yanıtsız ARP, DNS sunucusu için yanıtsız ARP, SYN'e RST.
- `tcpdump` belirtinin *neden* oluştuğunu kanıtlar; diğer araçlar *ne* olduğunu gösterir.
- `ag_teshis.sh` her üç arızayı da doğru katmanda yakalayıp doğru çözümü önerdi; normal durumda 16/16 kontrol geçti. Teknik destekte ilk müdahale süresini kısaltır ve tekrarlanabilir bir rapor üretir.

## Ekler — Dosyalar

| Dosya | Açıklama |
|---|---|
| `scripts/kurulum.sh` | VM'lerin ağ ve nginx kurulumu |
| `scripts/ariza.sh` | 3 arızayı oluşturma/düzeltme |
| `scripts/ag_teshis.sh` | Teşhis ve raporlama betiği |
| `raporlar/istemci/*.txt` | Betiğin bu rapordaki testlerde ürettiği tam rapor dosyaları |
