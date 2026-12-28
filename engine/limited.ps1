# Runs a build and stops it when its time is over. Shows how far it is, not what it prints: the log
# of this repository is public. Ends with 0 when the build is finished, 3 when its time was over and
# 1 when it failed. A drive that is nearly full counts as a failure, while there is still room to
# put the pieces away. When Unreal's build accelerator crashes, which it does once in a few thousand
# steps on a Mac, the build is started again and goes on from there.
param(
  [Parameter(Mandatory)] [string] $Command,
  [Parameter(Mandatory)] [double] $Minutes,
  [Parameter(Mandatory)] [string] $Log,
  [string] $Root = '',
  [double] $KeepFree = 6,
  [double] $EveryMinutes = 5,
  [int] $Again = 5
)
$ErrorActionPreference = 'Stop'
$end = (Get-Date).AddMinutes($Minutes)
Remove-Item $Log -Force -ErrorAction SilentlyContinue
function Start-Build {
  $script:from = @(Read-Log).Count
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
function Stop-Build {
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

Start-Build
$next = (Get-Date).AddMinutes($EveryMinutes)
while ($true) {
  if ($process.HasExited) {
    $process.WaitForExit()
    Show-Progress
    if ($process.ExitCode -eq 0) { exit 0 }
    Remove-HalfWritten
    $lines = @(Read-Log) | Select-Object -Skip $from
    if ($Again -gt 0 -and ($lines -match 'libUbaHost|UbaHost\.dll')) {
      $Again--
      "Unreal's build accelerator crashed. The build goes on, $Again more tries are left."
      Start-Build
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
    "::error::Less than $KeepFree GB free, so the build was stopped."
    Stop-Build
    exit 1
  }
  if ((Get-Date) -ge $next) { Show-Progress; $next = (Get-Date).AddMinutes($EveryMinutes) }
  Start-Sleep -Milliseconds 500
}
