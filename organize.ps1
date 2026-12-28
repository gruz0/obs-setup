# Tidies up after OBS closes: that session's recordings move into a folder of their own,
# named by date and stream title, with the thumbnail, settings and announcement posts copied
# beside them.
# Nothing is deleted or overwritten. launch.sh starts it; it says what it did in
# %TEMP%\obs_organize.log.
#   -Settings   the folder or JSON file from broadcast.py, if the stream had one
param(
    [Parameter(Mandatory = $true)][int]$ObsPid,
    [string]$Settings = '',
    [string]$LogDir = "$env:APPDATA\obs-studio\logs",
    [string]$Report = "$env:TEMP\obs_organize.log"
)
$ErrorActionPreference = 'Stop'

function Say($text) { Add-Content -LiteralPath $Report -Value "$(Get-Date -Format s) $text" -Encoding UTF8 }

# A player or antivirus may hold a file for a moment, so try for a while.
function Move-File($from, $to) {
    for ($try = 1; ; $try++) {
        try { [IO.File]::Move($from, $to); return }
        catch {
            if ($try -ge 30) { Say "Left in place: $from ($($_.Exception.Message))"; return }
            Start-Sleep -Seconds 1
        }
    }
}

try {
    $obs = Get-Process -Id $ObsPid -ErrorAction SilentlyContinue
    if (-not $obs) { Say "OBS was already closed; nothing moved."; exit 1 }
    $started = $obs.StartTime
    $obs.WaitForExit()

    # OBS's log of this session names every recording it wrote.
    $log = Get-ChildItem -LiteralPath $LogDir -Filter *.txt |
        Where-Object { $_.CreationTime -ge $started.AddSeconds(-30) } |
        Sort-Object CreationTime | Select-Object -First 1
    if (-not $log) { Say "No OBS log for this session; nothing moved."; exit 1 }
    $videos = @(Select-String -LiteralPath $log.FullName -Encoding UTF8 -Pattern "Writing file '(.+)'\.\.\." |
        ForEach-Object { $_.Matches[0].Groups[1].Value.Replace('/', '\') } |
        Where-Object { Test-Path -LiteralPath $_ })
    if (-not $videos) { exit }

    $json = ''
    $broadcast = $null
    if ($Settings) {
        try {
            $json = if (Test-Path -LiteralPath $Settings -PathType Container) { Join-Path $Settings 'broadcast.json' } else { $Settings }
            $broadcast = Get-Content -LiteralPath $json -Raw -Encoding UTF8 | ConvertFrom-Json
        } catch { Say "Could not read the stream settings: $($_.Exception.Message)" }
    }

    # "2026-01-31 My title", or the recording's own name when there is no title.
    $first = [IO.Path]::GetFileNameWithoutExtension($videos[0])
    $title = ("$($broadcast.title)" -replace '[<>:"/\\|?*\x00-\x1f]', ' ' -replace '\s+', ' ').Trim(' .')
    if ($title.Length -gt 80) { $title = $title.Substring(0, 80).Trim(' .') }
    $name = $first
    if ($title -and $first -match '^\d{4}-\d\d-\d\d') { $name = "$($Matches[0]) $title" }

    $root = Split-Path -Parent $videos[0]
    $target = Join-Path $root $name
    for ($n = 2; Test-Path -LiteralPath $target; $n++) { $target = Join-Path $root "$name ($n)" }
    [void][IO.Directory]::CreateDirectory($target)

    $base = if ($title) { $title } else { $first }
    $part = 0
    foreach ($video in $videos) {
        $part++
        $suffix = if ($part -gt 1) { " part $part" } else { '' }
        $stem = $video -replace '\.[^.\\]+$', ''
        # The recording, its MP4 copy and the Ctrl+Alt+B marks.
        foreach ($pair in @(
                @($video, "$base$suffix$([IO.Path]::GetExtension($video))"),
                @("$stem.mp4", "$base$suffix.mp4"),
                @("$stem.markers.txt", "chapters$suffix.txt"))) {
            if (Test-Path -LiteralPath $pair[0]) { Move-File $pair[0] (Join-Path $target $pair[1]) }
        }
    }

    if ($broadcast) {
        [IO.File]::Copy($json, (Join-Path $target 'broadcast.json'))
        $posts = Join-Path (Split-Path -Parent $json) 'posts.md'
        if (Test-Path -LiteralPath $posts) { [IO.File]::Copy($posts, (Join-Path $target 'posts.md')) }
        if ($broadcast.thumbnail) {
            $picture = $broadcast.thumbnail
            if (-not [IO.Path]::IsPathRooted($picture)) { $picture = Join-Path (Split-Path -Parent $json) $picture }
            if (Test-Path -LiteralPath $picture) {
                [IO.File]::Copy($picture, (Join-Path $target "thumbnail$([IO.Path]::GetExtension($picture))"))
            }
        }
    }
    Say "Organized $part recording(s) into $target"
} catch {
    Say "Stopped: $($_.Exception.Message)"
    exit 1
}
