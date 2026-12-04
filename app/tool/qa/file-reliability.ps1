param(
  [Parameter(Mandatory = $true)][string]$Apk
)
$ErrorActionPreference = 'Stop'
$taskRoot = (Resolve-Path (Join-Path $PSScriptRoot '../..')).Path
$taskAdb = Join-Path $env:LOCALAPPDATA 'linkx-tools/android-sdk/platform-tools/adb.exe'
$taskAapt = Join-Path $env:LOCALAPPDATA 'linkx-tools/android-sdk/build-tools/36.0.0/aapt.exe'
$taskPackage = 'buzz.linkx.linkx_flutter.test'
$taskSerial = 'emulator-5554'
$taskRadioChanged = $false
$taskPort = $null
$taskWifi = $null
$taskData = $null

function Invoke-ProbeAdb([string[]]$Arguments) {
  $previousPreference = $ErrorActionPreference
  try {
    $ErrorActionPreference = 'Continue'
    $result = & $taskAdb -s $taskSerial @Arguments 2>&1
    $code = $LASTEXITCODE
  } finally { $ErrorActionPreference = $previousPreference }
  if ($code -ne 0) { throw 'Dedicated emulator operation failed.' }
  return $result
}
function Restore-ProbeNetwork {
  if ($taskRadioChanged) {
    if ($taskWifi -eq '1') { Invoke-ProbeAdb @('shell','svc','wifi','enable') | Out-Null }
    if ($taskData -eq '1') { Invoke-ProbeAdb @('shell','svc','data','enable') | Out-Null }
    Write-Output 'HOST: dedicated emulator network restored.'
  }
}

Push-Location $taskRoot
try {
  if ($env:LINKX_FILE_REAL_TEST -cne '1') { throw 'Explicit real test opt-in required.' }
  $accounts = @(Import-Clixml -LiteralPath (Join-Path $env:LOCALAPPDATA 'linkx-tools/test-accounts-0312/accounts.clixml'))
  foreach ($expected in @(
    @('flutter-test-0312-a','user_ec09888ce1786563'),
    @('flutter-test-0312-b','user_e3ad4446be1a8eec')
  )) {
    $matches = @($accounts | Where-Object { $_.Account -ceq $expected[0] -and $_.UserId -ceq $expected[1] -and $_.Created })
    if ($matches.Count -ne 1) { throw 'Dedicated account registry mismatch.' }
  }
  $accounts = $null
  $avd = (Invoke-ProbeAdb @('emu','avd','name')) -join "`n"
  if ($avd -notmatch '(?m)^LINKX_FILE_API35\s*$') { throw 'Not the dedicated file-test emulator.' }
  $apkPath = (Resolve-Path -LiteralPath $Apk).Path
  $badging = (& $taskAapt dump badging $apkPath 2>$null) -join "`n"
  if ($LASTEXITCODE -ne 0 -or $badging -notmatch "package: name='buzz.linkx.linkx_flutter.test' ") {
    throw 'APK is not the isolated test application.'
  }
  $taskWifi = ((Invoke-ProbeAdb @('shell','settings','get','global','wifi_on')) -join '').Trim()
  $taskData = ((Invoke-ProbeAdb @('shell','settings','get','global','mobile_data')) -join '').Trim()
  if ($taskWifi -ne '1' -or $taskData -ne '1') { throw 'Expected both original test radios enabled.' }

  # adb -r preserves credentials/drafts. Never use Flutter's failed-install
  # fallback, which uninstalls the target before retrying.
  $installed = (Invoke-ProbeAdb @('install','-r',$apkPath)) -join "`n"
  if ($installed -notmatch '(?m)^Success\s*$') { throw 'Overlay install did not succeed; no uninstall attempted.' }
  Invoke-ProbeAdb @('shell','am','force-stop',$taskPackage) | Out-Null
  Invoke-ProbeAdb @('shell','am','start','-n',"$taskPackage/buzz.linkx.linkx_flutter.MainActivity",'--ez','start-paused','true','--ez','enable-dart-profiling','true') | Out-Null
  $clock = [Diagnostics.Stopwatch]::StartNew()
  $deviceUrl = $null
  while ($clock.Elapsed.TotalSeconds -lt 45 -and -not $deviceUrl) {
    # pidof legitimately exits 1 during process startup; that is not an ADB
    # transport failure and must not abandon a paused, newly installed probe.
    $appPid = ((& $taskAdb -s $taskSerial shell pidof $taskPackage 2>$null) -join '').Trim()
    if ($appPid -match '^\d+$') {
      $lines = (Invoke-ProbeAdb @('logcat','-d','--pid',$appPid,'-v','raw','flutter:I','*:S')) -join "`n"
      $match = [regex]::Match($lines, 'Dart VM service is listening on (http://127\.0\.0\.1:\d+/[a-zA-Z0-9_=-]+/)')
      if ($match.Success) { $deviceUrl = [uri]$match.Groups[1].Value }
    }
    if (-not $deviceUrl) { Start-Sleep -Milliseconds 500 }
  }
  if (-not $deviceUrl) { throw 'No VM service found; credentials preserved.' }
  $taskPort = ((Invoke-ProbeAdb @('forward','tcp:0',"tcp:$($deviceUrl.Port)")) -join '').Trim()
  if ($taskPort -notmatch '^\d+$') { throw 'Invalid local VM forwarding port.' }
  $hostUrl = [UriBuilder]::new($deviceUrl)
  $hostUrl.Port = [int]$taskPort
  $taskEvidence = Join-Path $taskRoot 'build/qa-20261020/file-reliability'
  New-Item -ItemType Directory -Force -Path $taskEvidence | Out-Null
  $taskLog = Join-Path $taskEvidence ("events-" + [DateTime]::UtcNow.ToString('yyyyMMdd-HHmmss') + '.jsonl')
  $ErrorActionPreference = 'Continue'
  & ./tool/flutter.ps1 drive --no-pub --debug "--use-existing-app=$($hostUrl.Uri.AbsoluteUri)" --keep-app-running --driver=test_driver/file_upload_probe.dart --target=integration_test/file_upload_probe_test.dart 2>&1 |
    ForEach-Object {
      $line = "$_"
      $eventMatch = [regex]::Match($line, 'LINKX_FILE_PROBE (\{.*\})')
      if ($eventMatch.Success) {
        $json = $eventMatch.Groups[1].Value
        $event = $json | ConvertFrom-Json
        # The app probe constructs this fixed, redacted schema.
        Add-Content -LiteralPath $taskLog -Value $json -Encoding UTF8
        Write-Output $json
        if ($event.event -ceq 'offline_ready' -and -not $taskRadioChanged) {
          $taskRadioChanged = $true
          Invoke-ProbeAdb @('shell','svc','wifi','disable') | Out-Null
          Invoke-ProbeAdb @('shell','svc','data','disable') | Out-Null
          Write-Output 'HOST: dedicated emulator radios disabled for one induced failure.'
        }
        if ($event.event -in @('offline_send_failed','transient_retry_ready','batch_stopped','batch_completed')) {
          Restore-ProbeNetwork
        }
      } elseif ($line -match 'All tests passed|Some tests failed|test failed|Driver tests passed|Leaving the application|Connecting to VM|test timed out') {
        Write-Output $line
      }
    }
  $driveExit = $LASTEXITCODE
  $ErrorActionPreference = 'Stop'
  Write-Output "Driver exit code: $driveExit"
  if ($driveExit -ne 0) { throw 'Reliability test failed; see bounded evidence.' }
} finally {
  Restore-ProbeNetwork
  if ($taskPort -match '^\d+$') {
    Invoke-ProbeAdb @('forward','--remove',"tcp:$taskPort") | Out-Null
  }
  Pop-Location
}
