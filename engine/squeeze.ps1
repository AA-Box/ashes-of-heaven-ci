# Lets Windows store big files of a build compressed: they stay the same files with the same dates,
# but take up less of the drive. The precompiled headers first, which are half a gigabyte each, then
# libraries and object files, until there is enough room. Nothing may be using the files meanwhile.
param(
  [Parameter(Mandatory)] [string] $Root,
  [double] $Enough = 30
)
$ErrorActionPreference = 'Stop'
$drive = [IO.DriveInfo]::new([IO.Path]::GetPathRoot((Resolve-Path $Root).Path))
$options = [IO.EnumerationOptions]@{ RecurseSubdirectories = $true; IgnoreInaccessible = $true; AttributesToSkip = 'ReparsePoint' }
# The part of Windows that does this looks after C: only, until it is told to look after others too.
fltmc.exe attach Wof $drive.Name.Substring(0, 2) *> $null
foreach ($kind in '*.pch', '*.lib', '*.obj') {
  if ($drive.AvailableFreeSpace / 1GB -ge $Enough) { break }
  $before = $drive.AvailableFreeSpace
  $clock = [Diagnostics.Stopwatch]::StartNew()
  $files = @([IO.DirectoryInfo]::new($Root).EnumerateFiles($kind, $options) | Where-Object { $_.Length -gt 1MB } | Sort-Object Length -Descending)
  $dates = @{}
  foreach ($file in $files) { $dates[$file.FullName] = $file.LastWriteTimeUtc }
  # Several files for one program, but not the big ones.
  $groups = @(); $group = @(); $size = 0
  foreach ($file in $files) {
    $group += $file.FullName; $size += $file.Length
    if ($size -gt 200MB -or $group.Count -ge 50) { $groups += , $group; $group = @(); $size = 0 }
  }
  if ($group) { $groups += , $group }
  $groups | ForEach-Object -ThrottleLimit 4 -Parallel {
    # Where the better way does not work, the older one does.
    if ((compact.exe /c /a /i /exe:xpress8k $_ 2>&1) -match '\[ERR\]') { compact.exe /c /a /i $_ *> $null }
  }
  foreach ($path in $dates.Keys) {
    if ([IO.File]::GetLastWriteTimeUtc($path) -ne $dates[$path]) { [IO.File]::SetLastWriteTimeUtc($path, $dates[$path]) }
  }
  '{0} files ({1}, {2:N1} GB) squeezed in {3:N0} s, {4:N1} GB more room' -f $files.Count, $kind, (($files | Measure-Object Length -Sum).Sum / 1GB), $clock.Elapsed.TotalSeconds, (($drive.AvailableFreeSpace - $before) / 1GB)
}
