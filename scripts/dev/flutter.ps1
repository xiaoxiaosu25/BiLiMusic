param(
  [Parameter(Mandatory=$true)][string]$FlutterExecutable,
  [Parameter(Mandatory=$true)][string]$EncodedFlutterArguments,
  [string]$BuildDirectory
)
$ErrorActionPreference = 'Stop'
$FlutterArguments = [string[]]([Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($EncodedFlutterArguments)) | ConvertFrom-Json -NoEnumerate)

function Stop-OrphanedSqliteTesters {
  $biliBuildLink = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\..\build'))
  $biliDllPaths = @($biliBuildLink, $BuildDirectory) | ForEach-Object {
    Join-Path $_ 'native_assets\windows\sqlite3.dll'
  }
  $biliStopped = $false
  $biliActive = $false
  foreach ($biliTester in Get-CimInstance Win32_Process -Filter "Name = 'flutter_tester.exe'") {
    $biliProcess = Get-Process -Id $biliTester.ProcessId -ErrorAction SilentlyContinue
    if (-not $biliProcess -or -not $biliTester.CreationDate -or $biliProcess.ProcessName -ne 'flutter_tester') { continue }

    # CIM rounds the creation timestamp to microseconds. Check for PID reuse.
    if ([Math]::Abs(($biliProcess.StartTime - $biliTester.CreationDate).Ticks) -ge 10) { continue }
    if (-not ($biliProcess.Modules | Where-Object { $_.FileName -in $biliDllPaths })) { continue }

    $biliParent = Get-CimInstance Win32_Process -Filter "ProcessId = $($biliTester.ParentProcessId)"
    if ($biliParent -and (-not $biliParent.CreationDate -or $biliParent.CreationDate -le $biliTester.CreationDate)) {
      [Console]::Error.WriteLine("BiLiMusic Flutter tests are still using sqlite3.dll (PID $($biliProcess.Id)). Wait for them to finish and try again.")
      $biliActive = $true
      continue
    }

    $biliProcess.Kill()
    if (-not $biliProcess.WaitForExit(5000)) { throw "Flutter test process $($biliProcess.Id) did not exit." }
    [Console]::Error.WriteLine("Stopped orphaned BiLiMusic Flutter test process $($biliProcess.Id).")
    $biliStopped = $true
  }
  return $biliStopped -and -not $biliActive
}

$biliRetryPluginLinks = $true
$biliRetrySqlite = [bool]$BuildDirectory
while ($true) {
  $biliNeedsPluginLinks = $false
  $biliSqliteInstallFailed = $false
  & $FlutterExecutable @FlutterArguments 2>&1 | ForEach-Object {
    if ("$_" -match 'Developer Mode|ERROR_PRIVILEGE_NOT_HELD|symlink support') { $biliNeedsPluginLinks = $true }
    if ("$_" -match 'Flutter failed to delete file at "[^"\r\n]*[\\/]native_assets[\\/]windows[\\/]sqlite3\.dll"') {
      $biliSqliteInstallFailed = $true
    }
    $_
  }
  $biliFlutterExitCode = $LASTEXITCODE
  if ($biliFlutterExitCode -eq 0) { break }
  if ($biliRetryPluginLinks -and $biliNeedsPluginLinks) {
    $biliRetryPluginLinks = $false
    & (Join-Path $PSScriptRoot 'plugin-links.ps1')
    continue
  }
  if ($biliRetrySqlite -and $biliSqliteInstallFailed) {
    $biliRetrySqlite = $false
    try {
      if (Stop-OrphanedSqliteTesters) {
        [Console]::Error.WriteLine('Retrying Flutter after releasing the sqlite3.dll lock.')
        continue
      }
    } catch {
      [Console]::Error.WriteLine("Cannot release the sqlite3.dll lock: $($_.Exception.Message)")
    }
  }
  break
}
exit $biliFlutterExitCode
