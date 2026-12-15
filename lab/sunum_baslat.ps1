# sunum_baslat.ps1 — Canlı gösterim için laboratuvarı açar ve sunum.sh'ı başlatır.
#
#   1. lab-sunucu ve lab-istemci VM'lerini arka planda (pencere açmadan) başlatır
#   2. İkisinin de SSH ile erişilebilir olmasını bekler
#   3. Ön kontrol: web sayfası istemciden açılıyor mu? Açılmıyorsa önceki
#      denemelerden kalmış olabilecek arızaları düzeltir
#   4. İstemciye bağlanıp sunum.sh'ı çalıştırır
#   5. Gösterim bitince isterseniz VM'leri kapatır
#
# Kullanım (çift tık için kök klasördeki sunum_baslat.cmd):
#   .\lab\sunum_baslat.ps1                 menü ile başlar
#   .\lab\sunum_baslat.ps1 -Senaryo hepsi  normal + üç arıza sırayla
#   .\lab\sunum_baslat.ps1 -Senaryo dns -Tam
#
# Yalnızca lab-sunucu ve lab-istemci VM'lerine dokunur.

param(
    [ValidateSet('menu','normal','ip','dns','servis','hepsi')]
    [string]$Senaryo = 'menu',
    [switch]$Tam
)

$ErrorActionPreference = 'Continue'
try { [Console]::OutputEncoding = [Text.Encoding]::UTF8 } catch {}

$vb      = "$env:ProgramFiles\Oracle\VirtualBox\VBoxManage.exe"
$anahtar = Join-Path $PSScriptRoot 'lab_anahtar'
$sshOps  = @('-i', $anahtar, '-o', 'StrictHostKeyChecking=no', '-o', 'UserKnownHostsFile=NUL',
             '-o', 'LogLevel=ERROR', '-o', 'ConnectTimeout=4')
$vmler   = @(
    @{ Ad = 'lab-sunucu';  Port = 2210 },
    @{ Ad = 'lab-istemci'; Port = 2220 }
)

function Yaz($renk, $metin) { Write-Host $metin -ForegroundColor $renk }
function Dur($metin) { Yaz Red $metin; Read-Host 'Kapatmak için Enter'; exit 1 }

if (-not (Test-Path $vb))      { Dur "VirtualBox bulunamadı: $vb" }
if (-not (Test-Path $anahtar)) { Dur "SSH anahtarı yok: $anahtar  (önce lab\vm_olustur.ps1 ile kurulum yapın)" }
& icacls.exe $anahtar /inheritance:r /grant:r "$($env:USERDOMAIN)\$($env:USERNAME):F" *> $null   # ssh.exe herkese açık anahtarı reddeder

# ---------------------------------------------------------------- 1. VM'leri başlat
Yaz Cyan "`n[1/4] Sanal makineler başlatılıyor..."
$calisan = & $vb list runningvms 2>$null
$kayitli = & $vb list vms 2>$null
foreach ($v in $vmler) {
    if (-not ($kayitli -match "`"$($v.Ad)`"")) { Dur "  $($v.Ad) bulunamadı. Önce lab\vm_olustur.ps1 ile kurun." }
    if ($calisan -match "`"$($v.Ad)`"") {
        Yaz Green "  $($v.Ad) zaten çalışıyor"
    } else {
        & $vb startvm $v.Ad --type headless *> $null
        if ($LASTEXITCODE -ne 0) { Dur "  $($v.Ad) başlatılamadı (VirtualBox'ta açık bir hata penceresi olabilir)." }
        Yaz Green "  $($v.Ad) başlatıldı"
    }
}

# ---------------------------------------------------------------- 2. SSH bekle
Yaz Cyan "`n[2/4] Makinelerin açılması bekleniyor (genelde 30-60 sn)..."
foreach ($v in $vmler) {
    $bitis = (Get-Date).AddMinutes(4); $hazir = $false
    Write-Host -NoNewline "  $($v.Ad) "
    while ((Get-Date) -lt $bitis) {
        & ssh.exe @sshOps -o BatchMode=yes -p $v.Port ogrenci@127.0.0.1 true 2>$null
        if ($LASTEXITCODE -eq 0) { $hazir = $true; break }
        Write-Host -NoNewline '.'; Start-Sleep 3
    }
    if (-not $hazir) { Write-Host ''; Dur "  $($v.Ad) 4 dakikada açılmadı. VirtualBox'tan durumuna bakın." }
    Yaz Green ' hazır'
}

# ---------------------------------------------------------------- 3. Ön kontrol
Yaz Cyan "`n[3/4] Ön kontrol: istemci web sayfasını açabiliyor mu?"
$kontrol = 'curl -s -o /dev/null -m 5 -w "%{http_code}" http://web.lab.local'
$kod = & ssh.exe @sshOps -p 2220 ogrenci@127.0.0.1 $kontrol 2>$null
if ($kod -ne '200') {
    Yaz Yellow "  Cevap: '$kod'. Önceki denemeden kalan arızalar düzeltiliyor..."
    & ssh.exe @sshOps -p 2210 ogrenci@127.0.0.1 'sudo ~/scripts/ariza.sh duzelt ip; sudo ~/scripts/ariza.sh duzelt servis' *> $null
    & ssh.exe @sshOps -p 2220 ogrenci@127.0.0.1 'sudo ~/scripts/ariza.sh duzelt dns' *> $null
    Start-Sleep 2
    $kod = & ssh.exe @sshOps -p 2220 ogrenci@127.0.0.1 $kontrol 2>$null
}
if ($kod -eq '200') { Yaz Green '  Web sayfası açılıyor (HTTP 200). Laboratuvar hazır.' }
else { Yaz Yellow "  Uyarı: web sayfası hâlâ açılmıyor ('$kod'). Gösterim yine de başlatılıyor." }

# ---------------------------------------------------------------- 4. sunum.sh
Yaz Cyan "`n[4/4] İstemciye bağlanılıyor, sunum.sh başlıyor..."
Yaz DarkGray '  (Adımlar arasında Enter ile ilerleyin; q ile çıkın. Çıkışta açık arıza otomatik düzelir.)'
Start-Sleep 2
$komut = 'cd ~/scripts && ./sunum.sh'
if ($Senaryo -ne 'menu') { $komut += " $Senaryo" }
if ($Tam) { $komut += ' -t' }
& ssh.exe @sshOps -t -p 2220 ogrenci@127.0.0.1 $komut

# ---------------------------------------------------------------- kapatma
Write-Host ''
$cevap = Read-Host 'Gösterim bitti. Sanal makineler kapatılsın mı? (E/H)'
if ($cevap -match '^[eEyY]') {
    foreach ($v in $vmler) { & $vb controlvm $v.Ad acpipowerbutton *> $null }
    Yaz Green 'Kapatma komutu gönderildi; makineler birkaç saniyede kapanır.'
    Start-Sleep 2
}
