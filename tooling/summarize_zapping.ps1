param([Parameter(Mandatory=$true)][string]$LogPath, [switch]$Smarters)
$ErrorActionPreference = 'Stop'
$rows = @()
$releaseStart = $null
$released = $null
$open = $null
$pending = 0
$gateViolations = 0
foreach ($line in Get-Content -LiteralPath $LogPath) {
    if ($line -notmatch '^\d\d-\d\d (\d\d:\d\d:\d\d\.\d\d\d)') { continue }
    $time = [datetime]::ParseExact($Matches[1], 'HH:mm:ss.fff', [cultureinfo]::InvariantCulture)
    if ($Smarters) {
        if ($line -match 'IJKMEDIA: IjkMediaPlayer_release$') { $releaseStart=$time; $open=$null }
        if ($line -match 'IJKMEDIA: IjkMediaPlayer_setDataSourceAndHeaders$') { $open=$time }
        $frame = $line -match 'FFP_MSG_VIDEO_RENDERING_START:'
    } else {
        if ($line -match 'session native release scheduled') { $releaseStart=$time; $released=$null; $open=$null; $pending++ }
        if ($line -match 'session release finalized') { $released=$time; $pending=[Math]::Max(0,$pending-1) }
        if ($line -match 'live profile=NEXOVIDEO') { $open=$time; if($pending -gt 0){$gateViolations++} }
        $frame = $line -match 'first frame elapsed=.*live=true'
    }
    if ($frame -and $null -ne $open) {
        $rows += [pscustomobject]@{
            FirstFrameAt=$time.ToString('HH:mm:ss.fff')
            OpenToFrameMs=[int]($time-$open).TotalMilliseconds
            ReleaseToFrameMs=if($null -ne $releaseStart){[int]($time-$releaseStart).TotalMilliseconds}else{$null}
            ReleaseMs=if($null -ne $releaseStart -and $null -ne $released){[int]($released-$releaseStart).TotalMilliseconds}else{$null}
            IdleAfterReleaseMs=if($null -ne $released){[int]($open-$released).TotalMilliseconds}else{$null}
        }
        $releaseStart=$null; $released=$null; $open=$null
    }
}
function Stats($values) {
    $v=@($values | Where-Object { $null -ne $_ } | Sort-Object)
    if($v.Count -eq 0){return $null}
    [pscustomobject]@{Count=$v.Count;Min=$v[0];Median=$v[[int][Math]::Floor($v.Count/2)];Max=$v[-1];Mean=[int](($v | Measure-Object -Average).Average)}
}
[pscustomobject]@{
    Source=$LogPath
    ObservedOpenWhileReleasing=$gateViolations
    OpenToFrameMs=Stats $rows.OpenToFrameMs
    ReleaseToFrameMs=Stats $rows.ReleaseToFrameMs
    IdleAfterReleaseMs=Stats $rows.IdleAfterReleaseMs
    Rows=$rows
} | ConvertTo-Json -Depth 5
