# Mekatik Cleaner - jendela utama. Dibuat oleh Mekatik.
$root = Split-Path $PSScriptRoot
$title = 'Mekatik Cleaner'
$admin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $admin) {
    if ($args -contains 'elevated') {
        Add-Type -AssemblyName PresentationFramework
        [void][Windows.MessageBox]::Show('Hak Administrator tidak didapat. Klik kanan aplikasi, pilih Run as administrator.', $title)
        exit
    }
    try { Start-Process powershell.exe -Verb RunAs -ArgumentList '-NoProfile', '-ExecutionPolicy', 'Bypass', '-WindowStyle', 'Hidden', '-File', "`"$PSCommandPath`"", 'elevated' } catch { }
    exit
}
Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase
try {
    . "$PSScriptRoot\Engine.ps1"
    $w = [Windows.Markup.XamlReader]::Parse([IO.File]::ReadAllText("$PSScriptRoot\MainWindow.xaml"))
    $ui = @{}
    'List', 'Status', 'BtnRefresh', 'BtnAll', 'TglRestore', 'TglPoint', 'BtnCancel', 'BtnApply', 'Overlay', 'OverlayTitle', 'OverlayStep', 'Progress', 'LogBox', 'BtnBack', 'BtnStop', 'BtnMin', 'BtnClose' |
        ForEach-Object { $ui[$_] = $w.FindName($_) }
    if (Test-Path "$root\assets\icon.ico") { $w.Icon = [Windows.Media.Imaging.BitmapFrame]::Create([Uri]"$root\assets\icon.ico") }

    $rows = @{}; $heads = @{}; $info = @{}
    $names = [ordered]@{ bersih = 'Pembersihan'; periksa = 'Periksa dan scan'; ringan = 'Ringankan Windows'; perbaiki = 'Perbaikan' }
    foreach ($g in $names.Keys) {
        $h = New-Object Windows.Controls.TextBlock -Property @{ Text = $names[$g]; FontSize = 14; FontWeight = 'Bold'; Margin = '2,8,0,8' }
        $heads[$g] = $h; [void]$ui.List.Children.Add($h)
        foreach ($t in $Global:Tasks | Where-Object Group -eq $g) {
            $p = New-Object Windows.Controls.StackPanel
            foreach ($pair in @(@($t.Title, 'RowTitle'), @($t.Desc, 'RowDesc'))) {
                [void]$p.Children.Add((New-Object Windows.Controls.TextBlock -Property @{ Text = $pair[0]; Style = $w.FindResource($pair[1]) }))
            }
            $r = New-Object Windows.Controls.Primitives.ToggleButton -Property @{ Style = $w.FindResource('OptionRow'); Content = $p; IsChecked = $t.Default; Visibility = 'Collapsed' }
            $rows[$t.Id] = $r; [void]$ui.List.Children.Add($r)
        }
    }

    $script:busy = $false; $script:job = $null
    $sync = [hashtable]::Synchronized(@{ Queue = New-Object 'System.Collections.Concurrent.ConcurrentQueue[object]'; Cancel = $false })

    function Update-View {
        $restore = [bool]$ui.TglRestore.IsChecked
        foreach ($t in $Global:Tasks) {
            $i = $info[$t.Id]
            $show = $i -and $(if ($restore) { $t.Group -eq 'ringan' -and $i.Applied } else { $i.Show })
            $rows[$t.Id].Visibility = if ($show) { 'Visible' } else { 'Collapsed' }
        }
        foreach ($g in $heads.Keys) {
            $n = @($Global:Tasks | Where-Object { $_.Group -eq $g -and $rows[$_.Id].Visibility -eq 'Visible' }).Count
            $heads[$g].Visibility = if ($n) { 'Visible' } else { 'Collapsed' }
        }
        foreach ($c in 'BtnApply', 'BtnRefresh', 'BtnAll', 'TglRestore') { $ui[$c].IsEnabled = -not $script:busy }
    }

    # pekerjaan berat dijalankan di runspace terpisah supaya jendela tidak membeku
    function Start-Work($code, $arg) {
        $script:busy = $true; $sync.Cancel = $false
        $rs = [runspacefactory]::CreateRunspace(); $rs.ApartmentState = 'STA'; $rs.Open()
        $rs.SessionStateProxy.SetVariable('sync', $sync)
        $ps = [powershell]::Create(); $ps.Runspace = $rs
        [void]$ps.AddScript({
                param($engine, $log, $code, $arg)
                try {
                    . $engine; $Global:LogFile = $log
                    if ($code -eq 'scan') { Invoke-Scan } else { Invoke-Tasks $arg.Ids $arg.Restore $arg.Point }
                }
                catch { $sync.Queue.Enqueue(@{ Type = 'done'; Title = 'Terjadi kesalahan'; Text = $_.Exception.Message }) }
            }).AddArgument("$PSScriptRoot\Engine.ps1").AddArgument("$root\Mekatik_Cleaner.log").AddArgument($code).AddArgument($arg)
        $script:job = @{ Ps = $ps; Rs = $rs; Handle = $ps.BeginInvoke(); Code = $code }
        Update-View
    }

    function Start-Scan {
        $info.Clear(); $ui.Status.Text = 'Memeriksa komputer...'
        Start-Work 'scan' $null
    }

    $timer = New-Object Windows.Threading.DispatcherTimer
    $timer.Interval = [TimeSpan]::FromMilliseconds(150)
    $timer.Add_Tick({
            $m = $null; $changed = $false
            $finished = $script:job -and $script:job.Handle.IsCompleted
            while ($sync.Queue.TryDequeue([ref]$m)) {
                switch ($m.Type) {
                    'item' {
                        $info[$m.Id] = $m; $changed = $true
                        if ($null -ne $m.Size) {
                            $t = $Global:Tasks | Where-Object Id -eq $m.Id
                            $rows[$m.Id].Content.Children[0].Text = "{0}  ({1:N0} MB)" -f $t.Title, ($m.Size / 1MB)
                        }
                    }
                    'log' { $ui.LogBox.AppendText($m.Text + "`r`n"); $ui.LogBox.ScrollToEnd() }
                    'step' { $ui.OverlayStep.Text = $m.Text; $ui.Progress.Value = $m.Value }
                    'done' {
                        $ui.OverlayTitle.Text = $m.Title; $ui.OverlayStep.Text = $m.Text; $ui.Progress.Value = 100
                        $ui.Overlay.Visibility = 'Visible'; $ui.BtnBack.Visibility = 'Visible'; $ui.BtnStop.Visibility = 'Collapsed'
                    }
                }
            }
            if ($finished) {
                $script:job.Ps.Dispose(); $script:job.Rs.Dispose()
                if ($script:job.Code -eq 'scan') { $ui.Status.Text = 'Hanya yang perlu dikerjakan yang ditampilkan.' }
                $script:job = $null; $script:busy = $false; $changed = $true
            }
            if ($changed) { Update-View }
        })

    $ui.BtnRefresh.Add_Click({ Start-Scan })
    $ui.TglRestore.Add_Click({ $ui.BtnApply.Content = $(if ($ui.TglRestore.IsChecked) { "Kembalikan" } else { "Bersihkan" }); Update-View })
    $ui.BtnAll.Add_Click({
            $v = @($rows.Values | Where-Object Visibility -eq 'Visible')
            $on = @($v | Where-Object { -not $_.IsChecked }).Count -gt 0
            foreach ($r in $v) { $r.IsChecked = $on }
        })
    $ui.BtnApply.Add_Click({
            $restore = [bool]$ui.TglRestore.IsChecked
            $sel = @($Global:Tasks | Where-Object { $rows[$_.Id].Visibility -eq 'Visible' -and $rows[$_.Id].IsChecked })
            if (-not $sel.Count) { [void][Windows.MessageBox]::Show('Belum ada yang dipilih.', $title); return }
            $risk = @($sel | Where-Object { $_.Id -in 'browser', 'edge', 'recycle', 'thumb', 'network' } | ForEach-Object { "- $($_.Title): $($_.Desc)" })
            if ($risk -and -not $restore) {
                if ([Windows.MessageBox]::Show("Perhatikan:`n`n$($risk -join "`n")`n`nSimpan pekerjaanmu dulu. Lanjutkan?", $title, 'YesNo', 'Warning') -ne 'Yes') { return }
            }
            $ui.LogBox.Clear(); $ui.OverlayTitle.Text = 'Sedang diproses'; $ui.OverlayStep.Text = 'Menyiapkan...'
            $ui.Overlay.Visibility = 'Visible'; $ui.BtnBack.Visibility = 'Collapsed'; $ui.BtnStop.Visibility = 'Visible'
            Start-Work 'run' @{ Ids = @($sel.Id); Restore = $restore; Point = [bool]$ui.TglPoint.IsChecked }
        })
    $ui.BtnStop.Add_Click({ $sync.Cancel = $true; $ui.OverlayStep.Text = 'Berhenti setelah langkah ini selesai...' })
    $ui.BtnBack.Add_Click({ $ui.Overlay.Visibility = 'Collapsed'; Start-Scan })
    $ui.BtnMin.Add_Click({ $w.WindowState = 'Minimized' })
    $ui.BtnClose.Add_Click({ $w.Close() })
    $ui.BtnCancel.Add_Click({ $w.Close() })
    $w.Add_Closing({ param($s, $e) if ($script:busy -and $script:job.Code -ne 'scan') { $e.Cancel = $true } })
    $w.Add_ContentRendered({ $timer.Start(); Start-Scan })
    [void]$w.ShowDialog()
}
catch { [void][Windows.MessageBox]::Show("Terjadi kesalahan:`n`n$($_.Exception.Message)", $title) }
