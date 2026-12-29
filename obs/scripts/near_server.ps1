# Started by near_server.lua when a stream starts. YouTube's DNS sometimes answers with a
# server far away, and OBS takes the first address of the answer unless it is slower than
# 200 ms to connect. While the stream is on, this asks again until the first address is near,
# and Windows keeps that answer for OBS to read, also when it reconnects. What it did goes to
# D:\Streams\Logs\server.log. It stops with the stream.
param([int]$ObsPid, [string]$StateFile, [string]$Token, [string]$ServerName,
      [string]$Log = "D:\Streams\Logs\server.log", [int]$FarMs = 50,
      [string]$ObsLogs = "$env:APPDATA\obs-studio\logs")

$obs = Get-Process -Id $ObsPid -ErrorAction SilentlyContinue
if (-not $obs) { exit }
$ping = New-Object Net.NetworkInformation.Ping

function Say($text) {
    try {
        New-Item -ItemType Directory -Force (Split-Path $Log) | Out-Null
        Add-Content $Log "$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss') $text" -ErrorAction Stop
    } catch { }
}

# The faster of two pings in ms, or nothing when neither is answered.
function Get-Ms($ip) {
    $times = 1..2 | ForEach-Object {
        try { $reply = $ping.Send($ip, 1000); if ($reply.Status -eq "Success") { $reply.RoundtripTime } } catch { }
    }
    ($times | Measure-Object -Minimum).Minimum
}

# The address OBS would connect to now.
function Get-First {
    try {
        [Net.Dns]::GetHostAddresses($ServerName) | Where-Object AddressFamily -eq "InterNetwork" |
            Select-Object -First 1 | ForEach-Object { $_.IPAddressToString }
    } catch { }
}

# The addresses OBS says it connected to, one for each time it did.
function Get-Connections {
    $file = Get-ChildItem $ObsLogs -Filter *.txt -ErrorAction SilentlyContinue |
        Sort-Object LastWriteTime | Select-Object -Last 1
    if ($file) {
        Get-Content $file.FullName -ErrorAction SilentlyContinue |
            ForEach-Object { if ($_ -match "Connection to rtmps?://\S+ \(([0-9a-f.:]+)\) successful") { $Matches[1] } }
    }
}

$connected = @(Get-Connections).Count   # earlier streams of this OBS session
$said = ""
$tries = 0
# A fresh answer is kept for five minutes, well past the stream delay.
ipconfig.exe /flushdns | Out-Null

while (-not $obs.HasExited) {
    # The file may be half written; try again on the next turn.
    try { $lines = @([IO.File]::ReadAllLines($StateFile)) } catch { $lines = @() }
    if ($lines.Count -ge 3 -and $lines[-1] -eq "end" -and ($lines[0] -ne $Token -or $lines[1] -ne "on")) { break }

    $all = @(Get-Connections)
    if ($all.Count -gt $connected) {
        foreach ($ip in $all[$connected..($all.Count - 1)]) {
            $ms = Get-Ms $ip
            Say "OBS connected to $ip, $(if ($null -ne $ms) { "$ms ms" } else { 'no ping answer' })"
        }
        $connected = $all.Count
    }

    $ip = Get-First
    if (-not $ip) { Start-Sleep 2; continue }
    $ms = Get-Ms $ip
    if ($null -ne $ms -and $ms -le $FarMs) {
        if ($ip -ne $said) { Say "next connection goes to $ip, $ms ms"; $said = $ip }
        $tries = 0
        Start-Sleep 2
        continue
    }
    $tries++
    if ($tries -le 10) { Say "far server $ip ($(if ($null -ne $ms) { "$ms ms" } else { 'no ping answer' })), asking again" }
    if ($tries -eq 10) { Say "no near server after 10 tries; still asking every 5 s" }
    ipconfig.exe /flushdns | Out-Null
    $said = ""
    Start-Sleep -Milliseconds $(if ($tries -lt 10) { 500 } else { 5000 })
}
