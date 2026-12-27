# Semua tugas Mekatik Cleaner. Dipakai jendela (daftar) dan pekerja latar (eksekusi).
$ErrorActionPreference = 'Stop'
$Global:DataDir = "$env:ProgramData\MekatikCleaner"

function Info($m) {
    if ($sync) { $sync.Queue.Enqueue(@{ Type = 'log'; Text = $m }) }
    if ($Global:LogFile) { Add-Content $Global:LogFile ("{0}  {1}" -f (Get-Date -Format 's'), $m) -ErrorAction SilentlyContinue }
}

# ---- Hapus aman: tautan (junction/symlink) tidak pernah diikuti ----
function Test-Link($i) { [bool]($i.Attributes -band [IO.FileAttributes]::ReparsePoint) }

function Get-Files($folder) {
    if (-not (Test-Path -LiteralPath $folder) -or (Test-Link (Get-Item -LiteralPath $folder -Force))) { return }
    foreach ($i in Get-ChildItem -LiteralPath $folder -Force -ErrorAction SilentlyContinue) {
        if (Test-Link $i) { continue }
        if ($i.PSIsContainer) { Get-Files $i.FullName; $i } else { $i }
    }
}

# $hari > 0: hanya file yang lebih tua (file yang baru dibuat installer tidak disentuh)
function Clear-Folder($folder, $hari = 0) {
    $batas = (Get-Date).AddDays(-$hari)
    foreach ($i in Get-Files $folder) {
        try {
            if ($i.PSIsContainer) { [IO.Directory]::Delete($i.FullName, $false) }
            elseif (-not $hari -or $i.LastWriteTime -lt $batas) { $i.Delete() }
        } catch { }   # sedang dipakai atau folder belum kosong
    }
}

function Measure-Paths($paths, $hari = 0) {
    $batas = (Get-Date).AddDays(-$hari); [long]$n = 0
    foreach ($p in $paths) {
        foreach ($i in Get-Files $p) { if (-not $i.PSIsContainer -and (-not $hari -or $i.LastWriteTime -lt $batas)) { $n += $i.Length } }
    }
    $n
}

function Get-TempDirs { @($env:TEMP, "$env:SystemRoot\Temp", "$env:LOCALAPPDATA\Temp") | Sort-Object -Unique }
function Get-ReportDirs {
    "$env:LOCALAPPDATA\CrashDumps", "$env:LOCALAPPDATA\Microsoft\Windows\WER", "$env:SystemRoot\Minidump",
    "$env:ProgramData\Microsoft\Windows\WER\ReportQueue", "$env:ProgramData\Microsoft\Windows\WER\ReportArchive"
}
function Get-ShaderDirs { 'D3DSCache', 'NVIDIA\DXCache', 'NVIDIA\GLCache', 'AMD\DxCache', 'AMD\GLCache' | ForEach-Object { "$env:LOCALAPPDATA\$_" } }
function Get-AppDirs {
    "$env:LOCALAPPDATA\Packages\Microsoft.WindowsStore_8wekyb3d8bbwe\LocalCache", "$env:APPDATA\discord\Cache",
    "$env:APPDATA\discord\Code Cache", "$env:APPDATA\discord\GPUCache", "$env:LOCALAPPDATA\Spotify\Storage", "$env:APPDATA\Microsoft\Teams\Cache"
}
function Get-Profiles($b) { Get-ChildItem "$env:LOCALAPPDATA\$b\User Data" -Directory -ErrorAction SilentlyContinue | ForEach-Object { $_.FullName } }
function Get-BrowserDirs {
    foreach ($b in 'Google\Chrome', 'Microsoft\Edge', 'BraveSoftware\Brave-Browser') {
        foreach ($p in Get-Profiles $b) { "$p\Cache"; "$p\Code Cache"; "$p\GPUCache"; "$p\Service Worker\CacheStorage" }
    }
    Get-ChildItem "$env:LOCALAPPDATA\Mozilla\Firefox\Profiles" -Directory -ErrorAction SilentlyContinue | ForEach-Object { "$($_.FullName)\cache2" }
}
function Get-OldUpdateDirs {
    Get-ChildItem $env:SystemRoot, "$env:SystemRoot\System32" -Directory -Force -ErrorAction SilentlyContinue |
        Where-Object { $_.Name -match '^(SoftwareDistribution|catroot2)\.lama-\d{14}$' } | ForEach-Object { $_.FullName }
}

# ---- Peringanan: nilai asli disimpan dulu, lalu bisa dikembalikan persis ----
$exp = 'HKCU:\Software\Microsoft\Windows\CurrentVersion'
$Global:Tweaks = @{
    background = @(
        @('HKLM:\SOFTWARE\Policies\Microsoft\Windows\AppPrivacy', 'LetAppsRunInBackground', 2, 'DWord', $null),
        @("$exp\BackgroundAccessApplications", 'GlobalUserDisabled', 1, 'DWord', 0))
    widgets    = @(, @('HKLM:\SOFTWARE\Policies\Microsoft\Dsh', 'AllowNewsAndInterests', 0, 'DWord', $null))
    visual     = @(
        @("$exp\Themes\Personalize", 'EnableTransparency', 0, 'DWord', 1),
        @('HKCU:\Control Panel\Desktop\WindowMetrics', 'MinAnimate', '0', 'String', '1'),
        @("$exp\Explorer\Advanced", 'TaskbarAnimations', 0, 'DWord', 1))
}
$Global:Services = @{ telemetry = @('DiagTrack', 'dmwappushservice'); sysmain = @('SysMain') }
$Global:ServiceDefault = @{ DiagTrack = 'Automatic'; dmwappushservice = 'Manual'; SysMain = 'Automatic' }

function Get-RegValue($path, $name) { (Get-ItemProperty -Path $path -Name $name -ErrorAction SilentlyContinue).$name }
function Test-Tweak($id) {
    if ($Global:Services[$id]) {
        $s = @(Get-Service $Global:Services[$id] -ErrorAction SilentlyContinue)
        return @($s | Where-Object { $_.StartType -ne 'Disabled' }).Count -eq 0
    }
    foreach ($t in $Global:Tweaks[$id]) { if ("$(Get-RegValue $t[0] $t[1])" -ne "$($t[2])") { return $false } }
    $true
}
function Get-Backup {
    $h = @{}; $f = "$Global:DataDir\backup.json"
    if (Test-Path $f) { (Get-Content $f -Raw | ConvertFrom-Json).PSObject.Properties | ForEach-Object { $h[$_.Name] = $_.Value } }
    $h
}
function Save-Backup($h) {
    New-Item $Global:DataDir -ItemType Directory -Force | Out-Null
    $h | ConvertTo-Json | Set-Content "$Global:DataDir\backup.json"
}
function Enable-Tweak($id) {
    $b = Get-Backup
    foreach ($n in $Global:Services[$id]) {
        $s = Get-Service $n -ErrorAction SilentlyContinue
        if (-not $s) { continue }
        if (-not $b.ContainsKey("svc:$n") -and "$($s.StartType)" -ne 'Disabled') { $b["svc:$n"] = "$($s.StartType)"; Save-Backup $b }
        Stop-Service $n -Force -ErrorAction SilentlyContinue
        Set-Service $n -StartupType Disabled
    }
    foreach ($t in $Global:Tweaks[$id]) {
        $key = "reg:$($t[0])|$($t[1])"
        if (-not $b.ContainsKey($key)) { $b[$key] = Get-RegValue $t[0] $t[1]; Save-Backup $b }
        if (-not (Test-Path $t[0])) { New-Item $t[0] -Force | Out-Null }
        New-ItemProperty $t[0] -Name $t[1] -Value $t[2] -PropertyType $t[3] -Force | Out-Null
    }
}
function Restore-Tweak($id) {
    $b = Get-Backup
    foreach ($n in $Global:Services[$id]) {
        if (-not (Get-Service $n -ErrorAction SilentlyContinue)) { continue }
        $old = if ($b["svc:$n"]) { $b["svc:$n"] } else { $Global:ServiceDefault[$n] }
        Set-Service $n -StartupType $old
        if ($old -eq 'Automatic') { Start-Service $n -ErrorAction SilentlyContinue }
        $b.Remove("svc:$n")
    }
    foreach ($t in $Global:Tweaks[$id]) {
        $key = "reg:$($t[0])|$($t[1])"
        # ada cadangan: kembalikan persis. Tidak ada (dipasang .bat lama): bawaan Windows
        $old = if ($b.ContainsKey($key)) { $b[$key] } else { $t[4] }
        if ($null -eq $old) { Remove-ItemProperty $t[0] -Name $t[1] -ErrorAction SilentlyContinue }
        else { New-ItemProperty $t[0] -Name $t[1] -Value $old -PropertyType $t[3] -Force | Out-Null }
        $b.Remove($key)
    }
    Save-Backup $b
}

# ---- Daftar tugas ----
function T($id, $group, $title, $desc, $default, $run, $size = $null) {
    [pscustomobject]@{ Id = $id; Group = $group; Title = $title; Desc = $desc; Default = $default; Run = $run; Size = $size }
}

$Global:Tasks = @(
    T temp bersih 'File sementara' 'Hanya yang berumur lebih dari 1 hari.' $true { Get-TempDirs | ForEach-Object { Clear-Folder $_ 1 } } { Measure-Paths (Get-TempDirs) 1 }
    T report bersih 'Laporan error dan crash dump' 'Catatan crash lama.' $true {
        Get-ReportDirs | ForEach-Object { Clear-Folder $_ }; Remove-Item "$env:SystemRoot\MEMORY.DMP" -Force -ErrorAction SilentlyContinue } { Measure-Paths (Get-ReportDirs) }
    T shader bersih 'Cache grafis' 'DirectX, NVIDIA, AMD. Dibuat ulang otomatis.' $true { Get-ShaderDirs | ForEach-Object { Clear-Folder $_ } } { Measure-Paths (Get-ShaderDirs) }
    T appcache bersih 'Cache aplikasi' 'Store, Teams, Discord, Spotify.' $true { Get-AppDirs | ForEach-Object { Clear-Folder $_ } } { Measure-Paths (Get-AppDirs) }
    T wucache bersih 'Unduhan Windows Update' 'Cache update dan Delivery Optimization.' $true {
        try { Stop-Service wuauserv, bits -Force; Clear-Folder "$env:SystemRoot\SoftwareDistribution\Download" }
        finally { Start-Service bits, wuauserv -ErrorAction SilentlyContinue }
        if (Get-Command Delete-DeliveryOptimizationCache -ErrorAction SilentlyContinue) { Delete-DeliveryOptimizationCache -Force -ErrorAction SilentlyContinue }
    } { Measure-Paths @("$env:SystemRoot\SoftwareDistribution\Download") }
    T browser bersih 'Cache browser' 'Browser akan DITUTUP. Password, cookie, dan riwayat aman.' $false {
        Get-Process chrome, msedge, firefox, brave -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
        Start-Sleep 2; Get-BrowserDirs | ForEach-Object { Clear-Folder $_ } } { Measure-Paths (Get-BrowserDirs) }
    T edge bersih 'Riwayat dan sesi Edge' 'PERMANEN: riwayat serta tab tersimpan hilang.' $false {
        Get-Process msedge -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
        Start-Sleep 2
        foreach ($p in Get-Profiles 'Microsoft\Edge') {
            'History', 'History-journal', 'Visited Links', 'Top Sites', 'Top Sites-journal' | ForEach-Object { Remove-Item "$p\$_" -Force -ErrorAction SilentlyContinue }
            Clear-Folder "$p\Sessions" } }
    T recycle bersih 'Recycle Bin' 'PERMANEN: isi tempat sampah dihapus.' $false { Clear-RecycleBin -Force -ErrorAction SilentlyContinue } {
        [long]((New-Object -ComObject Shell.Application).NameSpace(10).Items() | Measure-Object Size -Sum).Sum }
    T oldupdate bersih 'Sisa reset Windows Update' 'Folder .lama-* dari reset sebelumnya.' $false {
        Get-OldUpdateDirs | ForEach-Object { Clear-Folder $_; Remove-Item -LiteralPath $_ -ErrorAction SilentlyContinue } } { Measure-Paths (Get-OldUpdateDirs) }
    T thumb bersih 'Cache thumbnail dan ikon' 'Explorer dimulai ulang, jendela folder tertutup.' $false {
        Stop-Process -Name explorer -Force -ErrorAction SilentlyContinue
        Remove-Item "$env:LOCALAPPDATA\Microsoft\Windows\Explorer\*cache_*.db", "$env:LOCALAPPDATA\IconCache.db" -Force -ErrorAction SilentlyContinue
        Start-Sleep 3
        if (-not (Get-Process explorer -ErrorAction SilentlyContinue)) { Start-Process explorer.exe } }
    T dns bersih 'Cache DNS' 'Membantu bila situs tertentu tidak terbuka.' $true { ipconfig.exe /flushdns | Out-Null }
    T component bersih 'Komponen update lama (DISM)' 'Bisa lama.' $false { dism.exe /Online /Cleanup-Image /StartComponentCleanup | Out-Null; Info "DISM kode $LASTEXITCODE" }

    T health periksa 'Laporan kesehatan PC' 'RAM, disk, 5 program terboros, program startup.' $true {
        $os = Get-CimInstance Win32_OperatingSystem
        Info ("RAM kosong {0} MB dari {1} MB" -f [math]::Round($os.FreePhysicalMemory / 1KB), [math]::Round($os.TotalVisibleMemorySize / 1KB))
        Get-PhysicalDisk | ForEach-Object { Info "Disk $($_.FriendlyName) ($($_.MediaType)): $($_.HealthStatus)" }
        Get-Process | Sort-Object WorkingSet64 -Descending | Select-Object -First 5 | ForEach-Object { Info ("Boros RAM: {0} {1} MB" -f $_.ProcessName, [math]::Round($_.WorkingSet64 / 1MB)) }
        Get-CimInstance Win32_StartupCommand | ForEach-Object { Info "Startup: $($_.Name)" } }
    T dismscan periksa 'Periksa komponen Windows' 'Hanya lapor, tanpa RestoreHealth (AI tidak kembali).' $false { Info "Kondisi: $((Repair-WindowsImage -Online -ScanHealth).ImageHealthState)" }
    T sfc periksa 'Periksa dan perbaiki file inti' 'SFC per file inti, bukan /scannow.' $false {
        $gagal = 0
        foreach ($f in 'ntoskrnl.exe', 'ntdll.dll', 'kernel32.dll', 'KernelBase.dll', 'user32.dll', 'gdi32.dll', 'advapi32.dll', 'rpcrt4.dll', 'combase.dll', 'ole32.dll', 'shell32.dll', 'services.exe', 'lsass.exe', 'svchost.exe', 'winlogon.exe', 'dwm.exe', 'cmd.exe') {
            sfc.exe "/scanfile=$env:SystemRoot\System32\$f" | Out-Null
            if ($LASTEXITCODE -ne 0) { $gagal++; Info "Perlu dicek: $f" } }
        Info "File perlu dicek: $gagal" }
    T wmi periksa 'Database WMI' 'Diperiksa, diperbaiki bila rusak.' $false {
        winmgmt.exe /verifyrepository | Out-Null
        if ($LASTEXITCODE -ne 0) { winmgmt.exe /salvagerepository | Out-Null; Info "Diperbaiki, kode $LASTEXITCODE" } else { Info 'WMI sehat' } }
    T disk periksa 'Periksa drive sistem' 'Scan, lalu SpotFix bila ada kesalahan.' $false {
        $d = $env:SystemDrive[0]; $r = Repair-Volume -DriveLetter $d -Scan; Info "Hasil: $r"
        if ("$r" -ne 'NoErrorsFound') { Info "SpotFix: $(Repair-Volume -DriveLetter $d -SpotFix)" } }
    T optimize periksa 'Optimasi drive' 'TRIM untuk SSD, defrag untuk HDD.' $false { Optimize-Volume -DriveLetter $env:SystemDrive[0] }
    T virus periksa 'Scan virus cepat' 'Microsoft Defender.' $false {
        try { Update-MpSignature } catch { Info 'Definisi tidak bisa diperbarui, pakai yang ada.' }
        Start-MpScan -ScanType QuickScan
        $a = @(Get-MpThreat | Where-Object { $_.IsActive })
        if ($a.Count) { $a | ForEach-Object { Info "Ancaman: $($_.ThreatName)" }; Remove-MpThreat; Info 'Penghapusan dijalankan. Restart lalu scan lagi.' }
        else { Info 'Tidak ada ancaman aktif.' } }
    T virusfull periksa 'Scan virus penuh' 'Bisa berjam-jam.' $false {
        Start-MpScan -ScanType FullScan
        $a = @(Get-MpThreat | Where-Object { $_.IsActive })
        if ($a.Count) { $a | ForEach-Object { Info "Ancaman: $($_.ThreatName)" }; Remove-MpThreat } else { Info 'Tidak ada ancaman aktif.' } }

    T telemetry ringan 'Matikan telemetri' 'Layanan DiagTrack dan dmwappushservice.' $false { Enable-Tweak telemetry }
    T sysmain ringan 'Matikan SysMain' 'Hanya ditawarkan untuk SSD.' $false { Enable-Tweak sysmain }
    T background ringan 'Matikan aplikasi latar belakang' 'Notifikasi aplikasi Store bisa terlambat.' $false { Enable-Tweak background }
    T widgets ringan 'Matikan Widgets' 'Panel berita di taskbar.' $false { Enable-Tweak widgets }
    T visual ringan 'Kurangi efek visual' 'Transparansi dan animasi.' $false { Enable-Tweak visual }

    T network perbaiki 'Reset jaringan' 'IP manual atau VPN mungkin perlu diatur ulang.' $false { netsh.exe winsock reset | Out-Null; netsh.exe int ip reset | Out-Null; ipconfig.exe /flushdns | Out-Null }
    T wureset perbaiki 'Reset Windows Update' 'Dipakai bila update macet.' $false {
        $s = 'wuauserv', 'bits', 'cryptsvc'
        try {
            Stop-Service $s -Force; $cap = Get-Date -Format 'yyyyMMddHHmmss'
            foreach ($d in "$env:SystemRoot\SoftwareDistribution", "$env:SystemRoot\System32\catroot2") {
                if (Test-Path $d) { Rename-Item $d "$(Split-Path $d -Leaf).lama-$cap" } }
        } finally { Start-Service $s -ErrorAction SilentlyContinue } }
)

function Get-AiParts {
    $a = @(Get-AppxPackage -AllUsers -ErrorAction SilentlyContinue | Where-Object { $_.Name -match 'Copilot|\.AIX|CoreAI' } | ForEach-Object { $_.Name })
    foreach ($f in 'Windows.AI.MachineLearning.dll', 'SettingsHandlers_Copilot.dll') { if (Test-Path "$env:SystemRoot\System32\$f") { $a += $f } }
    @($a | Sort-Object -Unique)
}

function New-SafePoint {
    Enable-ComputerRestore -Drive "$env:SystemDrive\"
    $p = 'HKLM:\Software\Microsoft\Windows NT\CurrentVersion\SystemRestore'; $n = 'SystemRestorePointCreationFrequency'
    $old = Get-RegValue $p $n
    try { Set-ItemProperty $p $n 0; Checkpoint-Computer -Description 'Sebelum Mekatik Cleaner' -RestorePointType MODIFY_SETTINGS }
    finally { if ($null -eq $old) { Remove-ItemProperty $p $n -ErrorAction SilentlyContinue } else { Set-ItemProperty $p $n $old } }
}

# ---- Dijalankan di pekerja latar ----
function Invoke-Scan {
    foreach ($t in $Global:Tasks) {
        $show = $true; $size = $null; $applied = $false
        try {
            if ($t.Size) { $size = [long](& $t.Size); $show = $size -ge 1MB }
            if ($t.Group -eq 'ringan') {
                $applied = Test-Tweak $t.Id; $show = -not $applied
                if ($t.Id -eq 'sysmain' -and -not $applied -and (Get-Partition -DriveLetter $env:SystemDrive[0] | Get-Disk | Get-PhysicalDisk).MediaType -ne 'SSD') { $show = $false }
            }
        } catch { $show = $true }   # gagal memeriksa = tetap tampilkan
        $sync.Queue.Enqueue(@{ Type = 'item'; Id = $t.Id; Show = $show; Size = $size; Applied = $applied })
    }
}

function Invoke-Tasks($ids, [bool]$restore, [bool]$point) {
    if ($point) {
        $sync.Queue.Enqueue(@{ Type = 'step'; Text = 'Membuat titik pemulihan...'; Value = 0 })
        New-SafePoint   # gagal = seluruh proses batal
    }
    $ai = @(Get-AiParts); $free = (Get-PSDrive $env:SystemDrive[0]).Free
    $sel = @($Global:Tasks | Where-Object { $ids -contains $_.Id }); $i = 0; $err = 0
    foreach ($t in $sel) {
        if ($sync.Cancel) { Info 'Dibatalkan.'; break }
        $sync.Queue.Enqueue(@{ Type = 'step'; Text = $t.Title; Value = [int](100 * $i++ / $sel.Count) })
        Info ">> $($t.Title)"
        try { if ($restore) { Restore-Tweak $t.Id } else { & $t.Run } }
        catch { $err++; Info "GAGAL: $($_.Exception.Message)" }
    }
    $new = @(Get-AiParts | Where-Object { $ai -notcontains $_ })
    if ($new.Count) { $new | ForEach-Object { Info "Komponen AI muncul lagi: $_" } }
    $mb = [math]::Max(0, [math]::Round(((Get-PSDrive $env:SystemDrive[0]).Free - $free) / 1MB))
    $title = if ($sync.Cancel) { 'Dibatalkan' } elseif ($err) { 'Selesai dengan catatan' } else { 'Selesai' }
    $sync.Queue.Enqueue(@{ Type = 'done'; Title = $title; Text = "Ruang dibebaskan: $mb MB. Langkah gagal: $err. Restart bila diminta." })
}
