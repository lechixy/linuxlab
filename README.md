# Linux Ağ Sorunlarını Teşhis Etme

İki sanal makine (VirtualBox, Ubuntu 24.04) arasında örnek bir web servisi çalıştırılır; **hatalı IP**, **DNS sorunu** ve **kapalı servis** arızaları oluşturulup `ip`, `ss`, `ping`, `traceroute` ve `tcpdump` ile teşhis edilir. Ağ ve servis kontrollerini raporlayan bir Bash betiği (`ag_teshis.sh`) teşhisi otomatikleştirir.

## Klasörler

| Yol | İçerik |
|---|---|
| `scripts/ag_teshis.sh` | Teşhis betiği: arayüz, ağ geçidi, ping/ARP, DNS, TCP port, HTTP, isteğe bağlı traceroute ve tcpdump; GEÇTİ / UYARI / HATA özeti, çözüm önerileri ve rapor dosyası |
| `scripts/sunum.sh` | Etkileşimli gösterim: kılavuz adımlarını tek pencerede, açıklamalı çalıştırır |
| `scripts/ariza.sh` | Arıza oluşturma / düzeltme: `sudo ./ariza.sh <olustur\|duzelt> <ip\|dns\|servis>` |
| `scripts/kurulum.sh` | VM içi kurulum: paketler, netplan ile statik IP, `/etc/hosts`, sunucuda nginx |
| `lab/vm_olustur.ps1` | İki VM'i VirtualBox'ta sıfırdan kurar ve betikleri yükler |
| `lab/cloud-init/user-data.sablon` | VM'lerin ilk açılış yapılandırması (kullanıcı, SSH anahtarı) |
| `KILAVUZ.md` | Adım adım uygulama: normal durum, üç senaryo, raporları alma |
| `ornek-ciktilar/` | `ag_teshis.sh` ile alınmış gerçek rapor örnekleri (normal + üç arıza) |

## Gereksinimler

- Windows 10/11, en az 8 GB RAM (VM'ler 2 × 2 GB kullanır), ~12 GB boş disk
- [VirtualBox 7.x](https://www.virtualbox.org/wiki/Downloads)
- OpenSSH İstemcisi (Windows 10/11'de varsayılan olarak gelir; `ssh -V` ile kontrol edin)
- Kurulum sırasında internet: ~600 MB imaj + ~100–200 MB paket

## Kurulum

PowerShell'i açın, projeyi Masaüstüne indirin veya klonlayın (`Desktop\linux-ag-teshis`) ve klasörde çalıştırın:

```powershell
cd $HOME\Desktop\linux-ag-teshis
powershell -ExecutionPolicy Bypass -File .\lab\vm_olustur.ps1
```

Betik şunları yapar (toplam 10–20 dk):

1. Ubuntu 24.04 bulut imajını indirir ve SHA256 ile doğrular. İmaj `%USERPROFILE%\VirtualBox VMs\lab-images\noble.ova` yolunda zaten varsa indirmez.
2. Bu bilgisayara özel SSH anahtarı (`lab\lab_anahtar`) ve rastgele şifre üretir. Şifre `lab\olusan\erisim.txt` dosyasına yazılır. Bunlar git'e girmez.
3. `lab-sunucu` ve `lab-istemci` VM'lerini oluşturup açar.
4. SSH açılınca betikleri VM'lere kopyalar ve `kurulum.sh` ile kurulumu yapar.

Şifreyi kendiniz belirlemek için: `... vm_olustur.ps1 -Parola 12345678`. Kurulu VM'lerde şifre değiştirmek için her VM'de: `echo 'ogrenci:YENI_SIFRE' | sudo chpasswd`.

Bağlanma: proje klasöründeki **`baglan_istemci.cmd`** / **`baglan_sunucu.cmd`** dosyalarına çift tıklayın (klasör nerede olursa olsun çalışır). Ya da PowerShell'de:

```powershell
ssh -i $HOME\Desktop\linux-ag-teshis\lab\lab_anahtar -p 2210 ogrenci@127.0.0.1   # sunucu
ssh -i $HOME\Desktop\linux-ag-teshis\lab\lab_anahtar -p 2220 ogrenci@127.0.0.1   # istemci
```

Ardından [KILAVUZ.md](KILAVUZ.md) adımlarını izleyin.

## Etkileşimli gösterim: `sunum.sh`

**Tek tıkla başlatma:** kök klasördeki **`sunum_baslat.cmd`** dosyasına çift tıklayın. VM'leri arka planda açar, SSH ile erişilebilir olmalarını bekler ve önceki denemeden kalan bir arıza varsa düzeltir. Ardından istemciye bağlanıp `sunum.sh` menüsünü açar. Gösterim bitince VM'leri kapatmayı sorar. Senaryo vermek için: `sunum_baslat.cmd -Senaryo hepsi` (ayrıntılı mod için `-Tam` ekleyin).

Kılavuzdaki adımları elle, üç terminal arasında kopyala-yapıştır yaparak uygulamak hem uzun sürer hem de çıktılardaki kısaltma ve sayılar ilk bakışta anlamsızdır. `sunum.sh` aynı adımları kılavuz sırasıyla tek pencerede çalıştırır. Her adımda gösterilenler:

- ne yapıldığı ve hangi makinede (💻 istemci / 🖥️ sunucu) hangi komutun çalıştığı,
- komutun gerçek çıktısı (tcpdump çıktısı Türkçe açıklamalarla: “istemci → sunucu:80 bağlantı isteği (SYN)”),
- çıktının ne anlama geldiği (✅ / ❌ / 👉).

İstemcide:

```bash
~/scripts/sunum.sh            # menü: normal durum, üç arıza, hepsi
~/scripts/sunum.sh dns        # yalnızca bir senaryo (normal | ip | dns | servis | hepsi)
~/scripts/sunum.sh hepsi -t   # tam mod: ayrıntı adımlarıyla (ARP tablosu, traceroute, teşhis betiği…)
```

Her adımdan sonra `Enter` ile devam edilir, `q` ile çıkılır. Betik yarıda kesilirse açık kalan arızayı kendisi düzeltir. Sunucudaki komutlar, laboratuvar ağından bağımsız bir yönetim yolundan (NAT, `10.0.2.2:2210`) SSH ile çalıştırılır; böylece “hatalı IP” arızasında da sunucuya erişim kopmaz. Bu bağlantıyı `vm_olustur.ps1` hazırlar.

## Hızlı kullanım

İstemcide:

```bash
sudo ~/scripts/ag_teshis.sh -t web.lab.local -T -c 4
```

| Seçenek | Anlamı |
|---|---|
| `-t HEDEF` | Hedef ad veya IP (zorunlu) |
| `-p PORT` | Kontrol edilecek TCP port (varsayılan 80) |
| `-n AD` | DNS testi için ad (varsayılan google.com) |
| `-i ARAYÜZ` | Arayüz (varsayılan: hedefe giden rota) |
| `-o DOSYA` | Rapor dosyası (varsayılan `./ag_rapor_TARIH.txt`) |
| `-T` | traceroute çalıştır |
| `-c N` | N saniye tcpdump yakalaması (root gerekir) |

Arızalar:

| Senaryo | Nerede | Oluştur | Belirti | Teşhis ipucu |
|---|---|---|---|---|
| Hatalı IP | sunucu | `sudo ~/scripts/ariza.sh olustur ip` | `Destination Host Unreachable`, `No route to host` | tcpdump: yanıtsız `ARP who-has`; `ip neigh`: FAILED |
| DNS sorunu | istemci | `sudo ~/scripts/ariza.sh olustur dns` | `Temporary failure in name resolution` | IP ile ping çalışır, ad çözülmez; `dig @8.8.8.8` yanıt verir |
| Kapalı servis | sunucu | `sudo ~/scripts/ariza.sh olustur servis` | `Connection refused` | tcpdump: SYN → RST; `ss -tlnp`'de :80 yok |

Düzeltmek için `olustur` yerine `duzelt`.

## Var olan VM'ler ve ağ ayarları

- Betik yalnızca **`lab-sunucu`** ve **`lab-istemci`** adlı VM'lere dokunur. `-Yeniden` seçeneği de yalnızca bu iki VM'i silip yeniden kurar. Başka VM'ler değişmez.
- Bilgisayarda bir Host-Only ağ kartı varsa onu **ayarlarını değiştirmeden** kullanır. Hiç yoksa `192.168.56.1/24` ile yeni bir kart oluşturur.
- Aynı Host-Only karta bağlı başka bir VM `192.168.56.10`, `.20` veya `.53` adresini kullanıyorsa çakışma olur. Laboratuvar çalışırken o VM'i kapatın.
- Windows'ta `127.0.0.1:2210` ve `2220` portları SSH yönlendirmesi için kullanılır.

## Sorun giderme

| Durum | Çözüm |
|---|---|
| `Connection reset` / SSH uzun bekliyor | VM hâlâ açılıyor; 1–2 dk bekleyin |
| `REMOTE HOST IDENTIFICATION HAS CHANGED` | VM yeniden kurulmuştur: `ssh-keygen -R "[127.0.0.1]:2210"` (veya 2220) |
| `Identity file ... not accessible` | Anahtar yolunu tam yol olarak yazın (yukarıdaki komutlar) |
| VM açılışta takılıyor | Hyper-V/WSL açıksa VirtualBox yavaş modda (NEM) çalışır; VM'ler bu yüzden 1 CPU ile kurulur, açılış birkaç dakika sürebilir |
| `traceroute 8.8.8.8` hep `* * *` | Arıza değil: VirtualBox NAT ara yönlendiricileri gizler |
| Betik çalışmıyor (`ExecutionPolicy`) | `powershell -ExecutionPolicy Bypass -File ...` ile çalıştırın |

Her şeyi sıfırdan kurmak için:

```powershell
powershell -ExecutionPolicy Bypass -File .\lab\vm_olustur.ps1 -Yeniden
```
