# Writes the stream log. stream_log.lua starts it and writes the state file: the token, then
# "off" or "live|bytes sent|congestion 0-1|dropped|missed|skipped", then "end". One row every
# two seconds while live, one file per stream. It stops when OBS closes.
#   dropped  frames lost to the network       missed  frames lost to rendering lag
#   skipped  frames lost to encoding lag      all three count from the start of the stream
param([int]$ObsPid, [string]$StateFile, [string]$Token, [string]$Folder = "D:\Streams\Logs")

# A decimal comma would split a number into two columns.
[Threading.Thread]::CurrentThread.CurrentCulture = [Globalization.CultureInfo]::InvariantCulture
$obs = Get-Process -Id $ObsPid -ErrorAction SilentlyContinue
if (-not $obs) { exit }

function Counter($category, $name, $instance = "") {
    try {
        $counter = New-Object System.Diagnostics.PerformanceCounter $category, $name, $instance
        [void]$counter.NextValue()   # rates need a first reading to count from
        $counter
    } catch { $null }
}
function Read-Value($counter) { if ($counter) { try { $counter.NextValue() } catch { } } }

# Made when a stream first starts, so an idle OBS costs next to nothing.
function Open-Counters {
    $disks = (New-Object System.Diagnostics.PerformanceCounterCategory "PhysicalDisk").GetInstanceNames()
    # The adapter the internet goes through; counters spell its brackets differently.
    $route = Get-NetRoute -DestinationPrefix "0.0.0.0/0" -ErrorAction SilentlyContinue |
        Sort-Object RouteMetric | Select-Object -First 1
    $adapter = if ($route) { (Get-NetAdapter -InterfaceIndex $route.ifIndex).InterfaceDescription }
    @{
        cpu   = Counter "Processor" "% Processor Time" "_Total"
        queue = Counter "System" "Processor Queue Length"
        free  = Counter "Memory" "Available MBytes"
        pages = Counter "Memory" "Pages/sec"
        c     = Counter "PhysicalDisk" "% Idle Time" ($disks -like "*C:*" | Select-Object -First 1)
        d     = Counter "PhysicalDisk" "% Idle Time" ($disks -like "*D:*" | Select-Object -First 1)
        nic   = Counter "Network Interface" "Bytes Sent/sec" ($adapter -replace "\(", "[" -replace "\)", "]")
        tcp   = Counter "TCPv4" "Segments Retransmitted/sec"
    }
}

$header = "time,cpu_pct,cpu_queue,mem_free_mb,pages_sec,wsl_mb,c_busy_pct,d_busy_pct," +
          "nic_up_mbps,tcp_resent_sec,gpu_pct,encoder_pct,video_clock_mhz," +
          "obs_up_mbps,congestion,dropped,missed,skipped"
$counters = $null
$log = $null
$bytes = 0.0
$at = Get-Date
$turn = Get-Date

while (-not $obs.HasExited) {
    # Two seconds from turn to turn, however long the readings took.
    Start-Sleep -Milliseconds ([int][Math]::Max(100.0, 2000 - ((Get-Date) - $turn).TotalMilliseconds))
    $turn = Get-Date
    # The file may be half written; try again on the next turn.
    try { $lines = @([IO.File]::ReadAllLines($StateFile)) } catch { continue }
    if ($lines.Count -lt 3 -or $lines[-1] -ne "end") { continue }
    if ($lines[0] -ne $Token) { break }
    if ($lines[1] -notlike "live|*") { $log = $null; continue }
    $part = $lines[1].Split("|")

    if (-not $log) {
        if (-not $counters) { $counters = Open-Counters }
        New-Item -ItemType Directory -Force $Folder | Out-Null
        $log = Join-Path $Folder "$(Get-Date -Format 'yyyy-MM-dd HH-mm-ss').csv"
        Set-Content $log $header
        $bytes = [double]$part[1]
        $at = $turn   # when they were read: opening the counters takes seconds
        continue   # the first row has nothing to compare the bytes with
    }

    $upload = ([double]$part[1] - $bytes) * 8 / 1e6 / ($turn - $at).TotalSeconds
    $bytes = [double]$part[1]
    $at = $turn
    $wsl = Get-Process vmmemWSL, vmmem -ErrorAction SilentlyContinue | Select-Object -First 1
    $gpu = @("", "", "")
    $smi = & nvidia-smi.exe --query-gpu=utilization.gpu,utilization.encoder,clocks.video --format=csv,noheader,nounits 2>$null
    if ($smi) { $gpu = @($smi)[0].Split(",") | ForEach-Object { $_.Trim() } }
    $c = Read-Value $counters.c
    $d = Read-Value $counters.d
    $nic = Read-Value $counters.nic

    # Every column needs a value, or the ones after it shift.
    $row = @(
        $turn.ToString("yyyy-MM-dd HH:mm:ss")
        [int](Read-Value $counters.cpu)
        [int](Read-Value $counters.queue)
        [int](Read-Value $counters.free)
        [int](Read-Value $counters.pages)
        $(if ($wsl) { [int]($wsl.WorkingSet64 / 1MB) } else { "" })
        $(if ($c -ne $null) { [int][Math]::Max(0.0, 100.0 - $c) } else { "" })
        $(if ($d -ne $null) { [int][Math]::Max(0.0, 100.0 - $d) } else { "" })
        $(if ($nic -ne $null) { [Math]::Round($nic * 8 / 1e6, 1) } else { "" })
        [int](Read-Value $counters.tcp)
        $gpu
        [Math]::Round($upload, 1)
        $part[2]
        $part[3]
        $part[4]
        $part[5]
    )
    # Open in another program, the file may refuse a row; keep logging.
    try { Add-Content $log ($row -join ",") -ErrorAction Stop } catch { }
}
