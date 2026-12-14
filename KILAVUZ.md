# Uygulama Kılavuzu — Adım Adım

Önce [README.md](README.md)'deki kurulumu yapın. Sonra iki VM VirtualBox'ta kurulu olur:

| VM | Ana makine adı | Host-only IP | SSH (Windows'tan) |
|---|---|---|---|
| `lab-sunucu` | sunucu | 192.168.56.10 | `127.0.0.1:2210` |
| `lab-istemci` | istemci | 192.168.56.20 | `127.0.0.1:2220` |

Kullanıcı adı `ogrenci`. Şifre `lab\olusan\erisim.txt` dosyasında (VirtualBox penceresinden giriş için). SSH için şifre gerekmez, `lab\lab_anahtar` kullanılır.
Betikler her iki VM'de `~/scripts/` klasöründe.

Her adımda ekran görüntüsü almanız önerilir.

---

> **Kısa yol:** Aşağıdaki adımların hepsi, açıklamalarıyla birlikte `~/scripts/sunum.sh` ile tek pencerede çalıştırılabilir (istemcide; ayrıntı için README). Bu kılavuz, komutları elle tek tek uygulamak isteyenler içindir.

## Adım 0 — VM'leri açma / kapatma

VirtualBox Yöneticisi'nde `lab-sunucu` ve `lab-istemci` görünür. Ekranlarını görmek için VM'e sağ tıklayıp **Göster** deyin.

Komutla (PowerShell):
```powershell
& "$env:ProgramFiles\Oracle\VirtualBox\VBoxManage.exe" startvm lab-sunucu --type headless
& "$env:ProgramFiles\Oracle\VirtualBox\VBoxManage.exe" startvm lab-istemci --type headless
```
Kapatmak için VM içinde `sudo poweroff`.
Açılış (özellikle Hyper-V/WSL açıksa) 1–3 dakika sürebilir.

## Adım 1 — VM'lere bağlanma: 3 sekme

Windows Terminal'de **3 sekme** açın ve her birine aşağıdaki komutu yazın. Kılavuzun geri kalanında sekmeler bu adlarla geçer:

| Sekme adı | Nereye bağlı | Ne için |
|---|---|---|
| **[SUNUCU]** | sunucu VM | arıza oluşturma / düzeltme, sunucu tarafı kontroller |
| **[İSTEMCİ]** | istemci VM | belirtileri görme (ping, curl, dig...), teşhis betiği |
| **[İSTEMCİ-TCPDUMP]** | istemci VM | yalnızca `tcpdump` çalıştırmak (paketleri canlı izlemek) |

**[İSTEMCİ]** ve **[İSTEMCİ-TCPDUMP]** aynı makineye bağlı iki ayrı oturumdur. Neden iki tane? `tcpdump` çalışırken o sekmeyi meşgul eder; trafiği üretecek komutu (ping/curl) başka bir sekmeden yazmanız gerekir.

[SUNUCU] sekmesi:
```powershell
ssh -i $HOME\Desktop\linux-ag-teshis\lab\lab_anahtar -p 2210 ogrenci@127.0.0.1
```
[İSTEMCİ] ve [İSTEMCİ-TCPDUMP] sekmeleri (ikisi de aynı komut):
```powershell
ssh -i $HOME\Desktop\linux-ag-teshis\lab\lab_anahtar -p 2220 ogrenci@127.0.0.1
```
- Anahtar yolu **tam yol** olarak yazıldı; terminal hangi klasörde açılırsa açılsın çalışır. `Identity file lab\lab_anahtar not accessible` hatası, komutu proje klasörü dışında çalıştırınca çıkar; ardından SSH anahtarsız denediği için şifre sorar.
- İlk bağlantıda "Are you sure you want to continue connecting" sorusuna `yes` yazın.
- `Connection reset by 127.0.0.1` veya uzun bekleme: VM henüz açılıyor. 1–2 dakika bekleyip tekrar deneyin.
- Doğru sekmede olduğunuzu komut isteminden anlayın: `ogrenci@sunucu:~$` veya `ogrenci@istemci:~$`.

## Adım 2 — Normal durumu belgeleme (araçların kullanımı)

> **Not:** Komutlardaki `#` işaretinden sonraki kısım açıklamadır; yazmanıza gerek yok. Açıklama, çıktıda **neye bakmanız gerektiğini** söyler, çıktının birebir kopyası değildir (IP'ler, süreler, PID'ler farklı olabilir).

**[İSTEMCİ]** sekmesinde sırayla çalıştırın:
```bash
ip -br addr              # IP adresleri
ip route                 # ağ geçidi (default via 10.0.2.2)
ping -c 4 192.168.56.10  # sunucuya erişim
ip neigh                 # ARP tablosu: 192.168.56.10 ... REACHABLE (ping'den hemen sonra; birkaç sn sonra STALE olur, bu normal)
traceroute -n 192.168.56.10                 # tek atlama: 1  192.168.56.10  (aynı alt ağ, yönlendirici yok)
traceroute -n -w 2 -m 10 8.8.8.8            # 1  10.0.2.2, sonra hep * * *  (aşağıdaki nota bakın)
curl http://web.lab.local                   # <h1>Grup 12 — Örnek Web Servisi</h1>
resolvectl status | grep -A2 "DNS Servers" # DNS Servers: 1.1.1.1 1.0.0.1 ...
```
> **traceroute 8.8.8.8 neden `* * *` veriyor?** VM internete VirtualBox NAT (10.0.2.2) üzerinden çıkıyor. VirtualBox NAT, TTL'i dolan paketler için ara yönlendiricilerin ICMP yanıtlarını VM'e iletmez; bu yüzden 1. atlamadan sonrası görünmez. Bu bir arıza değildir, sunumda böyle açıklayın. `sudo traceroute -I -n 8.8.8.8` denerseniz hedef doğrudan 1. atlamada görünür: NAT gerçek yolu gizliyor demektir.
**[SUNUCU]** sekmesinde:
```bash
sudo ss -tlnp            # 0.0.0.0:80 ... users:(("nginx",...)) — sudo olmadan süreç adı (users:) görünmez
systemctl status nginx --no-pager
```
**tcpdump** — önce **[İSTEMCİ-TCPDUMP]** sekmesinde yakalamayı başlatın, sonra **[İSTEMCİ]** sekmesinde trafiği üretin:
```bash
sudo tcpdump -i enp0s8 -nn 'tcp port 80 or icmp'     # [İSTEMCİ-TCPDUMP]
curl -s http://web.lab.local > /dev/null              # [İSTEMCİ]
```
SYN → SYN-ACK → ACK → HTTP GET → 200 OK → FIN akışını görün. `Ctrl+C` ile durdurun.

Son olarak **[İSTEMCİ]** sekmesinde teşhis betiği (hepsi GEÇTİ olmalı):
```bash
cd ~/scripts
sudo ./ag_teshis.sh -t web.lab.local -T -c 4
```

## Adım 3 — Senaryo 1: Hatalı IP

1. **[SUNUCU]** sekmesinde arızayı oluşturun:
   ```bash
   sudo ~/scripts/ariza.sh olustur ip
   ```
2. **[İSTEMCİ-TCPDUMP]** sekmesinde ARP'yi izlemeye başlayın (açık bırakın):
   ```bash
   sudo tcpdump -i enp0s8 -nn arp
   ```
3. **[İSTEMCİ]** sekmesinde belirtileri görün (bu sırada [İSTEMCİ-TCPDUMP]'a ARP satırları düşer):
   ```bash
   ping -c 4 192.168.56.10      # Destination Host Unreachable
   ip neigh show 192.168.56.10  # FAILED
   curl http://web.lab.local    # curl: (7) ... Couldn't connect to server
   nc -zv -w 5 192.168.56.10 80 # ... failed: No route to host   (asıl neden)
   ```
   curl'ün yeni sürümleri yalnızca "Couldn't connect to server" der; nedeni görmek için `nc -zv` veya `curl -v` kullanın.
   tcpdump'ta yalnızca `ARP, Request who-has 192.168.56.10` görünür, Reply gelmez.
4. [İSTEMCİ-TCPDUMP]'ta `Ctrl+C` ile tcpdump'ı durdurun. **[İSTEMCİ]** sekmesinde teşhis betiğini çalıştırın:
   ```bash
   sudo ~/scripts/ag_teshis.sh -t 192.168.56.10 -c 3
   ```
5. **[SUNUCU]** sekmesinde nedeni görün ve düzeltin:
   ```bash
   ip -br addr show enp0s8      # 192.168.65.10/24 — yanlış alt ağ
   sudo ~/scripts/ariza.sh duzelt ip
   ```
6. **[İSTEMCİ]** sekmesinde doğrulayın: `ping -c 2 192.168.56.10`.

## Adım 4 — Senaryo 2: DNS sorunu

1. **[İSTEMCİ]** sekmesinde arızayı oluşturun (bu arıza istemcide oluşturulur):
   ```bash
   sudo ~/scripts/ariza.sh olustur dns
   ```
2. **[İSTEMCİ]** sekmesinde belirtiler:
   ```bash
   ping -c 2 google.com          # Temporary failure in name resolution
   ping -c 2 8.8.8.8             # ÇALIŞIR: internet var, sorun DNS'te
   curl http://web.lab.local     # ÇALIŞIR: ad /etc/hosts'tan geliyor
   ```
3. **[İSTEMCİ]** sekmesinde teşhis:
   ```bash
   cat /etc/resolv.conf          # nameserver 192.168.56.53
   dig google.com                # no servers could be reached
   dig @8.8.8.8 google.com       # yanıt gelir
   ```
   **[İSTEMCİ-TCPDUMP]** sekmesinde `sudo tcpdump -i enp0s8 -nn 'udp port 53 or arp'` başlatın, sonra **[İSTEMCİ]** sekmesinde `dig google.com` → yanıtsız ARP istekleri (DNS sunucusu ağda yok).
4. **[İSTEMCİ]** sekmesinde teşhis betiği:
   ```bash
   sudo ~/scripts/ag_teshis.sh -t web.lab.local
   ```
   "8.8.8.8'e IP ile erişim VAR ama ad çözülmüyor → sorun DNS'te" yazmalı.
5. **[İSTEMCİ]** sekmesinde düzeltin ve doğrulayın:
   ```bash
   sudo ~/scripts/ariza.sh duzelt dns
   dig google.com | grep status  # NOERROR
   ```

## Adım 5 — Senaryo 3: Kapalı servis

1. **[SUNUCU]** sekmesinde:
   ```bash
   sudo ~/scripts/ariza.sh olustur servis
   ```
2. **[İSTEMCİ-TCPDUMP]** sekmesinde: `sudo tcpdump -i enp0s8 -nn tcp port 80` (açık bırakın)
3. **[İSTEMCİ]** sekmesinde belirtiler:
   ```bash
   ping -c 2 web.lab.local       # ÇALIŞIR
   curl http://web.lab.local     # curl: (7) ... Couldn't connect to server  (hemen, birkaç ms içinde)
   nc -zv 192.168.56.10 80       # ... failed: Connection refused   (asıl neden)
   ```
   tcpdump'ta `Flags [S]` sonrası `Flags [R.]` (RST) görünür.
4. tcpdump'ı `Ctrl+C` ile durdurun. **[İSTEMCİ]** sekmesinde teşhis betiği: `sudo ~/scripts/ag_teshis.sh -t web.lab.local -c 3` → "RST paketi görüldü".
5. **[SUNUCU]** sekmesinde nedeni görün ve düzeltin:
   ```bash
   sudo ss -tlnp | grep :80      # çıktı yok (boş) = 80'i dinleyen yok
   systemctl status nginx --no-pager   # inactive (dead)
   sudo ~/scripts/ariza.sh duzelt servis
   ```
6. **[İSTEMCİ]** sekmesinde doğrulayın: `curl -I http://web.lab.local` → `HTTP/1.1 200 OK`.

## Adım 6 — Raporları Windows'a alma

Teşhis betiği her çalışmada `~/scripts/ag_rapor_TARIH.txt` dosyası üretir.

**Dikkat:** Bu komutlar VM'in içinde (`ogrenci@istemci:~$`) değil, **Windows'ta** çalışır. Terminalde **yeni bir sekme** açın; istem `PS C:\Users\...>` gibi görünmeli. Komutu SSH oturumuna yapıştırırsanız sondaki `\` yüzünden bash `>` ile devam satırı bekler (çıkmak için `Ctrl+C`).

Klasörleri oluştur:
```powershell
mkdir $HOME\Desktop\linux-ag-teshis\raporlar\istemci, $HOME\Desktop\linux-ag-teshis\raporlar\sunucu -Force
```
İstemcideki raporları al:
```powershell
scp -i $HOME\Desktop\linux-ag-teshis\lab\lab_anahtar -P 2220 "ogrenci@127.0.0.1:scripts/ag_rapor_*.txt" $HOME\Desktop\linux-ag-teshis\raporlar\istemci\
```
Sunucudaki raporları al:
```powershell
scp -i $HOME\Desktop\linux-ag-teshis\lab\lab_anahtar -P 2210 "ogrenci@127.0.0.1:scripts/ag_rapor_*.txt" $HOME\Desktop\linux-ag-teshis\raporlar\sunucu\
```
Not: `scp`'de port büyük harf `-P` ile verilir (`ssh`'de küçük `-p`).

---

## Laboratuvarı sıfırdan yeniden kurmak

Bir şey bozulursa (PowerShell, proje klasöründe):
```powershell
powershell -ExecutionPolicy Bypass -File .\lab\vm_olustur.ps1 -Yeniden
```
Betik iki lab VM'ini silip yeniden kurar ve betikleri yeniden yükler. Sonra SSH'de `REMOTE HOST IDENTIFICATION HAS CHANGED` hatası çıkarsa:
```powershell
ssh-keygen -R "[127.0.0.1]:2210"
ssh-keygen -R "[127.0.0.1]:2220"
```

## Bilinen notlar

- Hyper-V/WSL açık bilgisayarlarda VirtualBox yavaş modda (NEM) çalışır. VM'ler 1 CPU ile ayarlandı; 2 CPU'da açılışta takılma görüldü.
- DNS arızası için internetteki bir adres değil, host-only ağda olmayan `192.168.56.53` kullanılıyor; bazı ağlar 53. porta giden DNS trafiğini yakalayıp kendisi yanıtladığı için dış bir adresle arıza her ağda oluşmaz.
