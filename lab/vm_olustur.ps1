# vm_olustur.ps1 — Laboratuvar VM'lerini (lab-sunucu, lab-istemci) VirtualBox'ta kurar.
#
# Yaptıkları:
#   1. Ubuntu 24.04 bulut imajını (OVA) indirir ve SHA256 ile doğrular (dosya zaten varsa atlar).
#   2. Bu bilgisayara özel bir SSH anahtarı (lab\lab_anahtar) ve rastgele bir şifre üretir.
#   3. cloud-init yapılandırmasını bir "seed" ISO ile VM'lere verir (Windows'un IMAPI2 bileşeniyle).
#   4. İki VM'i oluşturur, açar; SSH açılınca betikleri kopyalayıp kurulum.sh'yi çalıştırır.
#
# Yalnızca "lab-sunucu" ve "lab-istemci" adlı VM'lere dokunur. Başka VM'leri ve var olan
# Host-Only ağ kartlarının ayarlarını değiştirmez.
#
# Kullanım (proje klasöründe):
#   powershell -ExecutionPolicy Bypass -File .\lab\vm_olustur.ps1            # kur
#   powershell -ExecutionPolicy Bypass -File .\lab\vm_olustur.ps1 -Yeniden   # iki lab VM'ini silip yeniden kur
param(
    [string]$Ova = "$env:USERPROFILE\VirtualBox VMs\lab-images\noble.ova",
    [int]$DiskMB = 10240,
    [int]$RamMB = 2048,
    [switch]$Yeniden,      # var olan iki lab VM'ini silip yeniden oluştur
    [switch]$KurulumYok,   # yalnızca VM'leri oluştur, betikleri kurma
    [string]$Parola        # ogrenci kullanıcısının şifresi (verilmezse rastgele üretilir)
)
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'

$vb = "$env:ProgramFiles\Oracle\VirtualBox\VBoxManage.exe"
if (-not (Test-Path $vb)) { throw "VirtualBox bulunamadı: $vb  (VirtualBox 7.x kurun)" }
if (-not (Get-Command ssh.exe -ErrorAction SilentlyContinue)) {
    throw "ssh.exe bulunamadı. Ayarlar > Sistem > İsteğe bağlı özellikler > 'OpenSSH İstemcisi' ekleyin."
}

$labKok   = $PSScriptRoot
$projeKok = Split-Path $labKok -Parent
$olusan   = Join-Path $labKok 'olusan'          # üretilen dosyalar (git'e girmez)
$anahtar  = Join-Path $labKok 'lab_anahtar'
$utf8     = New-Object System.Text.UTF8Encoding($false)
# Windows PowerShell 5.1'de, Stop modunda "2>$null" ile susturulan native stderr çıktısı hata sayılıp
# betiği durdurur. Bu yardımcı komutu yerel "Continue" modunda çalıştırır; sonucu $LASTEXITCODE'dan okunur.
function Invoke-Sessiz([scriptblock]$Komut) { $ErrorActionPreference = 'Continue'; & $Komut 2>$null | Out-Null }
function Write-Lf([string]$Yol, [string]$Metin) { [IO.File]::WriteAllText($Yol, ($Metin -replace "`r`n", "`n"), $utf8) }

$vms = @(
    @{ Ad = 'lab-sunucu';  Rol = 'sunucu';  SshPort = 2210 },
    @{ Ad = 'lab-istemci'; Rol = 'istemci'; SshPort = 2220 }
)

# ---------------------------------------------------------------- 1. OVA
$ovaUrl = 'https://cloud-images.ubuntu.com/noble/current/noble-server-cloudimg-amd64.ova'
if (-not (Test-Path $Ova)) {
    New-Item -ItemType Directory -Force (Split-Path $Ova) | Out-Null
    Write-Host ">> Ubuntu 24.04 bulut imajı indiriliyor (~600 MB)..."
    & curl.exe -L --fail -o $Ova $ovaUrl
    if ($LASTEXITCODE -ne 0) { Remove-Item $Ova -ErrorAction SilentlyContinue; throw "İndirme başarısız." }
    $toplamlar = (& curl.exe -sL --fail 'https://cloud-images.ubuntu.com/noble/current/SHA256SUMS') -join "`n"
    $beklenen = ([regex]::Match($toplamlar, '([0-9a-f]{64}) \*?noble-server-cloudimg-amd64\.ova')).Groups[1].Value
    $gercek = (Get-FileHash $Ova -Algorithm SHA256).Hash.ToLower()
    if ($beklenen -and $beklenen -ne $gercek) { Remove-Item $Ova; throw "SHA256 uyuşmuyor, dosya silindi. Tekrar deneyin." }
    Write-Host "   SHA256 doğrulandı."
} else { Write-Host ">> OVA mevcut: $Ova" }

# ---------------------------------------------------------------- 2. Anahtar ve şifre
if (-not (Test-Path $anahtar)) {
    Write-Host ">> SSH anahtarı üretiliyor: $anahtar"
    # Tek metin olarak verilir: -N "" hem Windows PowerShell 5.1'de hem PowerShell 7'de boş parola olur
    Start-Process ssh-keygen.exe -ArgumentList "-q -t ed25519 -N `"`" -C lab -f `"$anahtar`"" -Wait -NoNewWindow
    if (-not (Test-Path $anahtar)) { throw "ssh-keygen anahtar üretemedi." }
}
& icacls.exe $anahtar /inheritance:r /grant:r "$($env:USERDOMAIN)\$($env:USERNAME):F" *> $null   # ssh.exe herkese açık anahtarı reddeder
$acik = (Get-Content "$anahtar.pub" -Raw).Trim()

New-Item -ItemType Directory -Force $olusan | Out-Null
$erisim = Join-Path $olusan 'erisim.txt'
if (Test-Path $erisim) {
    $sifre = ((Get-Content $erisim | Select-String '^Sifre:').Line -split ':\s*', 2)[1]
}
if ($Parola) { $sifre = $Parola }
if (-not $sifre) {
    $harfler = 'abcdefghijkmnpqrstuvwxyz23456789'.ToCharArray()
    $sifre = -join (1..12 | ForEach-Object { $harfler | Get-Random })
}
Write-Lf $erisim @"
Laboratuvar erişim bilgileri (bu dosya git'e eklenmez)
Kullanıcı: ogrenci
Sifre: $sifre
SSH sunucu : ssh -i "$anahtar" -p 2210 ogrenci@127.0.0.1
SSH istemci: ssh -i "$anahtar" -p 2220 ogrenci@127.0.0.1
"@

# ---------------------------------------------------------------- 3. Host-Only ağ kartı
$hostOnly = ((& $vb list hostonlyifs) | Select-String '^Name:\s+(.+)$' | Select-Object -First 1)
if ($hostOnly) {
    $hostOnly = $hostOnly.Matches[0].Groups[1].Value.Trim()
    Write-Host ">> Var olan Host-Only kart kullanılacak (ayarları değiştirilmez): $hostOnly"
} else {
    Write-Host ">> Host-Only kart yok, oluşturuluyor"
    $cikti = (& $vb hostonlyif create) -join "`n"
    $hostOnly = ([regex]::Match($cikti, "'(.+?)'")).Groups[1].Value
    & $vb hostonlyif ipconfig $hostOnly --ip 192.168.56.1 --netmask 255.255.255.0
}

# ---------------------------------------------------------------- seed ISO
function New-SeedIso([string]$Rol, [string]$Hedef) {
    $klasor = Join-Path $olusan $Rol
    New-Item -ItemType Directory -Force $klasor | Out-Null
    $sablon = Get-Content (Join-Path $labKok 'cloud-init\user-data.sablon') -Raw -Encoding UTF8
    $ud = $sablon.Replace('__HOSTNAME__', $Rol).Replace('__SIFRE__', $sifre).Replace('__ANAHTAR__', $acik)
    Write-Lf "$klasor\user-data" $ud
    Write-Lf "$klasor\meta-data" "instance-id: lab-$Rol`nlocal-hostname: $Rol`n"
    Write-Lf "$klasor\vendor-data" "#cloud-config`n{}`n"
    $ud64 = [Convert]::ToBase64String($utf8.GetBytes(($ud -replace "`r`n", "`n")))
    Write-Lf "$klasor\ovf-env.xml" @"
<?xml version="1.0" encoding="UTF-8"?>
<Environment xmlns="http://schemas.dmtf.org/ovf/environment/1"
             xmlns:oe="http://schemas.dmtf.org/ovf/environment/1">
  <PropertySection>
    <Property oe:key="instance-id" oe:value="lab-$Rol"/>
    <Property oe:key="hostname" oe:value="$Rol"/>
    <Property oe:key="user-data" oe:value="$ud64"/>
  </PropertySection>
</Environment>
"@

    $fs = New-Object -ComObject IMAPI2FS.MsftFileSystemImage
    $fs.FileSystemsToCreate = 3          # ISO9660 + Joliet
    $fs.VolumeName = 'cidata'
    foreach ($f in 'user-data', 'meta-data', 'vendor-data', 'ovf-env.xml') { $fs.Root.AddTree("$klasor\$f", $false) }
    $akis = $fs.CreateResultImage().ImageStream
    if (-not ('IsoYazici' -as [type])) {
        Add-Type -TypeDefinition @'
using System; using System.IO; using System.Runtime.InteropServices;
using System.Runtime.InteropServices.ComTypes;
public static class IsoYazici {
    public static void Yaz(object akis, string yol) {
        IStream s = (IStream)akis; byte[] b = new byte[65536];
        IntPtr p = Marshal.AllocHGlobal(4);
        try { using (FileStream f = File.Create(yol)) {
            while (true) { s.Read(b, b.Length, p); int n = Marshal.ReadInt32(p);
                           if (n <= 0) break; f.Write(b, 0, n); } } }
        finally { Marshal.FreeHGlobal(p); }
    }
}
'@
    }
    [IsoYazici]::Yaz($akis, $Hedef)
}

# ---------------------------------------------------------------- 4. VM'ler
$yeniKurulan = @()
foreach ($v in $vms) {
    $ad = $v.Ad
    $var = (& $vb list vms) -match "^`"$ad`" "
    if ($var -and $Yeniden) {
        Write-Host ">> $ad siliniyor (yeniden oluşturma)"
        Invoke-Sessiz { & $vb controlvm $ad poweroff }
        Start-Sleep 3
        & $vb unregistervm $ad --delete-all
    } elseif ($var) { Write-Host ">> $ad zaten var, atlanıyor (-Yeniden ile yeniden kurulur)."; continue }

    $klasor = "$env:USERPROFILE\VirtualBox VMs\$ad"
    Write-Host ">> $ad içe aktarılıyor"
    # 1 CPU: Hyper-V/WSL açık bilgisayarlarda VirtualBox (NEM modu) 2 CPU'lu VM'de açılışta takılabiliyor
    & $vb import $Ova --vsys 0 --vmname $ad --memory $RamMB --cpus 1 `
        --unit 9 --ignore --unit 14 --disk "$klasor\$ad.vmdk" | Out-Null

    # Akış-VMDK büyütülemez: VDI'ye çevir, büyüt, onu bağla
    $vdi = "$klasor\$ad.vdi"
    & $vb clonemedium disk "$klasor\$ad.vmdk" $vdi --format VDI | Out-Null
    & $vb modifymedium disk $vdi --resize $DiskMB | Out-Null
    & $vb storageattach $ad --storagectl 'SCSI' --port 0 --device 0 --type hdd --medium $vdi
    & $vb closemedium disk "$klasor\$ad.vmdk" --delete

    $iso = "$klasor\seed.iso"
    New-SeedIso -Rol $v.Rol -Hedef $iso
    $bilgi = & $vb showvminfo $ad --machinereadable
    $ide = ($bilgi | Select-String '^storagecontrollertype(\d+)="PIIX4"' | Select-Object -First 1).Matches[0].Groups[1].Value
    $ideAd = (($bilgi | Select-String "^storagecontrollername$ide=").Line -split '=', 2)[1].Trim('"')
    & $vb storageattach $ad --storagectl $ideAd --port 0 --device 0 --type dvddrive --medium $iso

    # 1. kart NAT (internet + SSH yönlendirme), 2. kart Host-Only (VM'ler arası laboratuvar ağı)
    & $vb modifyvm $ad --nic1 nat --nictype1 82540EM --cableconnected1 on `
        --natpf1 "ssh,tcp,127.0.0.1,$($v.SshPort),,22" --natlocalhostreachable1 on `
        --nic2 hostonly --hostonlyadapter2 $hostOnly --nictype2 82540EM --cableconnected2 on `
        --uart1 0x3F8 4 --uart-mode1 file "$klasor\seri_konsol.log" `
        --graphicscontroller vmsvga --audio-enabled off
    Write-Host ">> $ad hazır (SSH: 127.0.0.1:$($v.SshPort))"
    $yeniKurulan += $v
}

foreach ($v in $vms) {
    $durum = (& $vb showvminfo $v.Ad --machinereadable | Select-String '^VMState=').Line
    if ($durum -notmatch 'running') { & $vb startvm $v.Ad --type headless | Out-Null }
}

# ---------------------------------------------------------------- 5. Betikleri kur
if ($KurulumYok -or -not $yeniKurulan) {
    Write-Host "`nBitti. Erişim bilgileri: $erisim"
    return
}
$sshOps = @('-i', $anahtar, '-o', 'StrictHostKeyChecking=no', '-o', 'UserKnownHostsFile=NUL',
            '-o', 'ConnectTimeout=5', '-o', 'BatchMode=yes', '-o', 'LogLevel=ERROR')
$betikler = Get-ChildItem (Join-Path $projeKok 'scripts') -Filter *.sh | ForEach-Object FullName

foreach ($v in $yeniKurulan) {
    Write-Host ">> $($v.Ad): SSH bekleniyor (ilk açılış 2-5 dk sürebilir)"
    $bitis = (Get-Date).AddMinutes(15)
    while ($true) {
        Invoke-Sessiz { & ssh.exe @sshOps -p $v.SshPort ogrenci@127.0.0.1 'cloud-init status --wait >/dev/null 2>&1; true' }
        if ($LASTEXITCODE -eq 0) { break }
        if ((Get-Date) -gt $bitis) { throw "$($v.Ad) SSH ile 15 dakikada açılmadı. VirtualBox'ta VM ekranına bakın." }
        Start-Sleep 10
    }
    Write-Host ">> $($v.Ad): betikler kopyalanıyor ve kurulum.sh $($v.Rol) çalışıyor (internet gerekir)"
    & scp.exe @sshOps -P $v.SshPort @betikler ogrenci@127.0.0.1:
    if ($LASTEXITCODE -ne 0) { throw "scp başarısız: $($v.Ad)" }
    & ssh.exe @sshOps -p $v.SshPort ogrenci@127.0.0.1 "mkdir -p scripts && mv *.sh scripts/ && sed -i 's/\r`$//' scripts/*.sh && chmod +x scripts/*.sh && sudo scripts/kurulum.sh $($v.Rol)"
    if ($LASTEXITCODE -ne 0) { throw "kurulum.sh başarısız: $($v.Ad)" }

    if ($v.Rol -eq 'istemci') {
        # sunum.sh için: istemciden sunucuya, laboratuvar ağından bağımsız yönetim yolu
        # (NAT üzerinden 10.0.2.2:2210 → Windows'taki port yönlendirme → sunucu:22).
        # Böylece "hatalı IP" arızasında da istemci sunucuyu yönetebilir.
        Write-Host ">> $($v.Ad): sunucuya yönetim bağlantısı (sunum.sh) hazırlanıyor"
        & scp.exe @sshOps -P $v.SshPort $anahtar ogrenci@127.0.0.1:.ssh/lab_anahtar
        $sshConfig = "Host sunucu-yonetim\n  HostName 10.0.2.2\n  Port 2210\n  User ogrenci\n  IdentityFile ~/.ssh/lab_anahtar\n  StrictHostKeyChecking no\n  UserKnownHostsFile /dev/null\n  LogLevel ERROR\n"
        & ssh.exe @sshOps -p $v.SshPort ogrenci@127.0.0.1 "chmod 600 ~/.ssh/lab_anahtar && printf '$sshConfig' > ~/.ssh/config && chmod 600 ~/.ssh/config && ssh -n -o ConnectTimeout=5 sunucu-yonetim hostname"
        if ($LASTEXITCODE -ne 0) { throw "İstemciden sunucuya yönetim bağlantısı kurulamadı." }
    }
}
Write-Host "`nBitti. İki VM hazır. Erişim bilgileri: $erisim"
