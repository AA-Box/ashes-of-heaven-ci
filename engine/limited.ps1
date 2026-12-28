# Runs a build and stops it when its time is over. Shows how far it is, not what it prints: the log
# of this repository is public. Ends with 0 when the build is finished, 3 when its time was over and
# 1 when it failed. On Windows, a drive that is nearly full is squeezed (squeeze.ps1) and the build
# goes on. When that does not help, it counts as a failure, while there is still room to put the
# pieces away. On a Mac, Unreal's build accelerator crashes or stands still once in a few
# thousand steps: then the build is started again and goes on from there, from the second time on with
# the other command, if there is one. Which programs were running is noted in the log.
param(
  [Parameter(Mandatory)] [string] $Command,
  [Parameter(Mandatory)] [double] $Minutes,
  [Parameter(Mandatory)] [string] $Log,
  [string] $Root = '',
  [double] $KeepFree = 6,
  [double] $Enough = 30,
  [double] $AtLeast = 4,
  [double] $EveryMinutes = 5,
  [int] $Again = 5,
  [string] $Otherwise = '',
  [double] $StillMinutes = 30
)
$ErrorActionPreference = 'Stop'
$end = (Get-Date).AddMinutes($Minutes)
Remove-Item $Log -Force -ErrorAction SilentlyContinue
function Start-Build {
  $script:from = @(Read-Log).Count
  $script:size = -1
  if ($IsWindows) {
    $script:process = Start-Process -FilePath $env:ComSpec -ArgumentList "/d /s /c `"$Command >> `"$Log`" 2>&1`"" -PassThru -NoNewWindow
  } else {
    Set-Content "$Log.sh" "exec >> '$Log' 2>&1`n$Command"
    $script:process = Start-Process -FilePath /bin/bash -ArgumentList "$Log.sh" -PassThru
  }
  $null = $process.Handle # without this the exit code is lost
}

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
  $free = (Get-FreeRoom | ForEach-Object { '{0}: {1:N0} GB' -f $_.Name, $_.Free }) -join ', '
  $line = "{0:HH:mm} {1} {2} (free {3})" -f (Get-Date), $where, $(if ($step) { $step.Line.Trim() } else { '' }), $free
  $line
  # The log of a running job cannot be read from outside, the status of a commit can.
  if ($env:GH_TOKEN) {
    gh api "repos/$env:GITHUB_REPOSITORY/statuses/$env:GITHUB_SHA" -f state=pending -f "context=$(if ($IsWindows) { '' } else { 'mac ' })part $env:PART" `
      -f "description=$($line.Substring(0, [Math]::Min(139, $line.Length)))" *> $null
  }
}
function Get-FreeRoom {
  if (-not $IsWindows) { return [pscustomobject]@{ Name = 'disk'; Free = [IO.DriveInfo]::new('/').AvailableFreeSpace / 1GB } }
  Get-PSDrive C, D -ErrorAction SilentlyContinue | ForEach-Object { [pscustomobject]@{ Name = $_.Name; Free = $_.Free / 1GB } }
}
# Whether a compile step has printed nothing for a long time. Other steps, such as copying, may be quiet.
function Test-Still {
  $now = (Get-Item $Log -ErrorAction SilentlyContinue).Length
  if ($now -ne $script:size) { $script:size = $now; $script:since = Get-Date; return $false }
  if (((Get-Date) - $script:since).TotalMinutes -lt $StillMinutes) { return $false }
  $step = @(Read-Log) | Select-String -Pattern '\*{4,} \[\d+/\d+\]|^\[\d+/\d+\]' | Select-Object -Last 1
  return $step -and $step.Line -match 'Compile|Link|^\['
}
function Resume-Build {
  $script:Again--
  if ($Otherwise -and $script:tries++ -ge 1) { $script:Command = $Otherwise; 'It goes on with the other command.' }
  "The build goes on, $($script:Again) more tries are left."
  Start-Build
}
function Get-MoreRoom {
  if ($IsWindows -and $Root) { & "$PSScriptRoot/squeeze.ps1" -Root $Root -Enough $Enough }
}
function Stop-Build {
  $running = if ($IsWindows) {
    Get-CimInstance Win32_Process | Sort-Object CreationDate |
      ForEach-Object { '{0} {1} {2:HH:mm:ss} {3:N0} s {4:N0} MB {5}' -f $_.ProcessId, $_.ParentProcessId, $_.CreationDate, (($_.KernelModeTime + $_.UserModeTime) / 1e7), ($_.WorkingSetSize / 1MB), $_.CommandLine }
  } else { /bin/ps -axo pid,ppid,etime,time,rss,state,command }
  Add-Content "$Log.running" (@("--- $(Get-Date -Format HH:mm:ss) ---") + $running) -ErrorAction SilentlyContinue
  if ($IsWindows) {
    taskkill /T /F /PID $process.Id | Out-Null
  } else {
    $children = @{}
    /bin/ps -axo pid=,ppid= | ForEach-Object { $id, $parent = -split $_; $children[$parent] += @($id) }
    $tree = @("$($process.Id)")
    for ($i = 0; $i -lt $tree.Count; $i++) { if ($children[$tree[$i]]) { $tree += $children[$tree[$i]] } }
    /bin/kill -9 $tree 2>&1 | Out-Null
  }
  Remove-HalfWritten
}
function Remove-HalfWritten {
  Start-Sleep -Seconds 5
  # A file that was being written just now may be only half there.
  if ($Root) {
    $recent = (Get-Date).AddMinutes(-2)
    Get-ChildItem $Root -Recurse -File -Include *.obj, *.dll, *.exe, *.lib, *.pdb, *.pch, *.exp, *.res, *.o, *.a, *.dylib, *.gch -ErrorAction SilentlyContinue |
      Where-Object { $_.LastWriteTime -gt $recent } | Remove-Item -Force -ErrorAction SilentlyContinue
  }
}

$tries = 0
Get-MoreRoom
Start-Build
$next = (Get-Date).AddMinutes($EveryMinutes)
while ($true) {
  if ($process.HasExited) {
    $process.WaitForExit()
    Show-Progress
    if ($process.ExitCode -eq 0) { exit 0 }
    Remove-HalfWritten
    $lines = @(Read-Log) | Select-Object -Skip $from
    if ($Again -gt 0 -and ($lines -match '\(in libUba|Uba(Host|Detours)\.dll|NO MESSAGES RECEIVED BEFORE EXIT')) {
      "Unreal's build accelerator crashed."
      Resume-Build
      continue
    }
    "::error::The build failed ($($process.ExitCode))."
    $lines | Select-String -Pattern '(error [A-Z]+\d+|\berror:|ERROR:|Unhandled exception)' | Select-Object -First 25 |
      ForEach-Object { $_.Line.Trim().Substring(0, [Math]::Min(300, $_.Line.Trim().Length)) }
    exit 1
  }
  if ((Get-Date) -ge $end) {
    Show-Progress
    'The time is over. The next part goes on from here.'
    Stop-Build
    exit 3
  }
  if (Get-FreeRoom | Where-Object { $_.Free -lt $KeepFree }) {
    Show-Progress
    Stop-Build
    Get-MoreRoom
    # Without a good deal more room it would only stop again.
    if (-not (Get-FreeRoom | Where-Object { $_.Free -lt $KeepFree + $AtLeast })) {
      'There is more room now, so the build goes on.'
      Start-Build
      continue
    }
    "::error::Less than $KeepFree GB free, so the build was stopped."
    exit 1
  }
  if ($Again -gt 0 -and (Test-Still)) {
    Show-Progress
    "The build has stood still for $StillMinutes minutes."
    Stop-Build
    Resume-Build
    continue
  }
  if ((Get-Date) -ge $next) { Show-Progress; $next = (Get-Date).AddMinutes($EveryMinutes) }
  Start-Sleep -Milliseconds 500
}
