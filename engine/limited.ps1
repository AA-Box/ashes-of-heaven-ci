# Runs a build and stops it when its time is over. Shows how far it is, not what it prints: the log
# of this repository is public. Ends with 0 when the build is finished, 3 when its time was over.
param(
  [Parameter(Mandatory)] [string] $Command,
  [Parameter(Mandatory)] [double] $Minutes,
  [Parameter(Mandatory)] [string] $Log,
  [string] $Root = '',
  [double] $EveryMinutes = 5
)
$ErrorActionPreference = 'Stop'
$end = (Get-Date).AddMinutes($Minutes)
$process = Start-Process -FilePath $env:ComSpec -ArgumentList "/d /s /c `"$Command > `"$Log`" 2>&1`"" -PassThru -NoNewWindow
$null = $process.Handle # without this the exit code is lost

function Read-Log {
  if (-not (Test-Path $Log)) { return @() }
  $stream = [IO.File]::Open($Log, 'Open', 'Read', 'ReadWrite')
  try { $reader = [IO.StreamReader]::new($stream); return $reader.ReadToEnd() -split "`r?`n" } finally { $stream.Dispose() }
}
function Show-Progress {
  $lines = Read-Log
  $step = $lines | Select-String -Pattern '^\s*(BUILD: )?\*+ \[\d+/\d+\]|\*{4,} \[' | Select-Object -Last 1
  $count = $lines | Select-String -Pattern '\[(\d+)/(\d+)\]' | Select-Object -Last 1
  $where = if ($count) { $count.Matches[0].Value } else { 'starting' }
  "{0:HH:mm} {1} {2}" -f (Get-Date), $where, $(if ($step) { $step.Line.Trim() } else { '' })
}

$next = (Get-Date).AddMinutes($EveryMinutes)
while (-not $process.HasExited) {
  if ((Get-Date) -ge $end) {
    Show-Progress
    'The time is over. The next part goes on from here.'
    taskkill /T /F /PID $process.Id | Out-Null
    Start-Sleep -Seconds 5
    # A file that was being written just now may be only half there.
    if ($Root) {
      $recent = (Get-Date).AddMinutes(-2)
      Get-ChildItem $Root -Recurse -File -Include *.obj, *.dll, *.exe, *.lib, *.pdb, *.exp, *.res -ErrorAction SilentlyContinue |
        Where-Object { $_.LastWriteTime -gt $recent } | Remove-Item -Force -ErrorAction SilentlyContinue
    }
    exit 3
  }
  if ((Get-Date) -ge $next) { Show-Progress; $next = (Get-Date).AddMinutes($EveryMinutes) }
  Start-Sleep -Milliseconds 500
}
$process.WaitForExit()
Show-Progress
if ($process.ExitCode -ne 0) {
  "::error::The build failed ($($process.ExitCode))."
  Read-Log | Select-String -Pattern '(error [A-Z]+\d+|\berror:|ERROR:|Unhandled exception)' | Select-Object -First 25 |
    ForEach-Object { $_.Line.Trim().Substring(0, [Math]::Min(300, $_.Line.Trim().Length)) }
  exit 1
}
exit 0
