# elvs (16.5): alte Fernwartungs-Clients (RustDesk, alter Pro-Client) neben dem installierten
# Client stilllegen: Prozesse beenden, Dienste, Autostart-Eintraege, Startordner-Verknuepfungen
# und geplante Aufgaben entfernen. Dateien bleiben liegen. Der eigene Ordner ist ausgenommen.
param([string]$eigen)
$eigen = $eigen.Trim('"').TrimEnd('\').ToLower()
if (-not $eigen) { exit 1 }
# 16.7: Log im Dienstprofil (nur SYSTEM/Administratoren), nicht in ProgramData
$log = Join-Path $env:SystemRoot 'System32\config\systemprofile\AppData\Roaming\Elvs-IT-Support\aufraeumen.log'
New-Item -ItemType Directory -Force (Split-Path $log) | Out-Null
# 16.7 (Pruefung C7): nie ueber eine umgeleitete Stelle (Junction/Symlink) schreiben
foreach ($x in @((Split-Path $log), $log)) {
    $i = Get-Item -LiteralPath $x -Force -ErrorAction SilentlyContinue
    if ($i -and ($i.Attributes -band [IO.FileAttributes]::ReparsePoint)) { $log = $null }
}
function L($t) { if ($log) { Add-Content -LiteralPath $log -Value ((Get-Date -Format 'yyyy-MM-dd HH:mm:ss') + ' ' + $t) } }
function Fremd($pfad) {
    if (-not $pfad) { return $false }
    $p = ([string]$pfad).ToLower()
    return ($p -match '(rustdesk|elvs-it-support)[^\\/"]*\.exe') -and -not $p.Contains($eigen + '\')
}
Get-CimInstance Win32_Service -ErrorAction SilentlyContinue | Where-Object { Fremd $_.PathName } | ForEach-Object {
    L "Dienst $($_.Name): $($_.PathName)"
    Stop-Service -Name $_.Name -Force -ErrorAction SilentlyContinue
    sc.exe delete $_.Name | Out-Null
}
Get-CimInstance Win32_Process -ErrorAction SilentlyContinue | Where-Object { Fremd $_.ExecutablePath } | ForEach-Object {
    L "Prozess $($_.ProcessId): $($_.ExecutablePath)"
    Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue
}
$keys = @('HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Run', 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Run')
Get-ChildItem Registry::HKEY_USERS -ErrorAction SilentlyContinue | Where-Object { $_.PSChildName -match '^S-1-5-21-[\d-]+$' } | ForEach-Object {
    $keys += "Registry::HKEY_USERS\$($_.PSChildName)\Software\Microsoft\Windows\CurrentVersion\Run"
}
foreach ($k in $keys) {
    if (-not (Test-Path $k)) { continue }
    $it = Get-ItemProperty $k -ErrorAction SilentlyContinue
    foreach ($pr in $it.PSObject.Properties) {
        if ($pr.Name -like 'PS*') { continue }
        if (Fremd $pr.Value) {
            L "Autostart ${k}\$($pr.Name): $($pr.Value)"
            Remove-ItemProperty -Path $k -Name $pr.Name -ErrorAction SilentlyContinue
        }
    }
}
$ordner = @("$env:ProgramData\Microsoft\Windows\Start Menu\Programs\Startup")
Get-ChildItem "$env:SystemDrive\Users" -Directory -ErrorAction SilentlyContinue | ForEach-Object {
    $ordner += Join-Path $_.FullName 'AppData\Roaming\Microsoft\Windows\Start Menu\Programs\Startup'
}
$sh = New-Object -ComObject WScript.Shell
foreach ($o in $ordner) {
    if (-not (Test-Path $o)) { continue }
    Get-ChildItem $o -Filter *.lnk -ErrorAction SilentlyContinue | ForEach-Object {
        $z = $sh.CreateShortcut($_.FullName).TargetPath
        if (Fremd $z) {
            L "Startordner $($_.FullName): $z"
            Remove-Item $_.FullName -Force -ErrorAction SilentlyContinue
        }
    }
}
Get-ScheduledTask -ErrorAction SilentlyContinue | Where-Object { $_.Actions | Where-Object { Fremd $_.Execute } } | ForEach-Object {
    L "Aufgabe $($_.TaskPath)$($_.TaskName)"
    Unregister-ScheduledTask -TaskName $_.TaskName -TaskPath $_.TaskPath -Confirm:$false -ErrorAction SilentlyContinue
}
