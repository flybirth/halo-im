<#
.SYNOPSIS
Read-only Android device preflight; not a real-device black-box acceptance test.
.DESCRIPTION
USB debugging must already be authorized on the phone. Remote/wireless ADB must
already be connected by the device owner on a trusted network/tunnel. This tool
never connects/pairs, installs, launches, captures UI, reads accounts, changes
permissions, or modifies device settings. JSON omits serials and remote addresses.
Without -Serial it inventories all already connected devices. Use an explicit
selector on shared hosts. No SDK or platform image is downloaded.
Optional APK verification reads a LOCAL artifact only. DEBUGGABLE is not a
certificate identity; an Android Debug certificate is not production signing.
.EXAMPLE
.\device-preflight.ps1 -Serial $deviceSerial -Package buzz.linkx.linkx_flutter.test
.EXAMPLE
.\device-preflight.ps1 -Serial $deviceSerial -OutputPath .\new-device-report.json
.EXAMPLE
.\device-preflight.ps1 -Serial $deviceSerial -ApkPath .\test-arm64.apk -ApkSignerPath C:\Android\build-tools\36.0.0\apksigner.bat
.NOTES
Exit codes: 0 preflight complete; 1 input/tool/read error; 2 no usable device;
3 APK verification or expected certificate mismatch. Existing evidence is never
overwritten. Physical-candidate is a heuristic, not hardware attestation.
OEM background/locked-screen delivery, battery restrictions, process kill,
reboot, camera/audio/file providers and actual network changes require separately
authorized human-operated device checks. ADB access itself can affect power state.
Do not run android-blackbox.ps1 unchanged on a phone: it targets emulator-5554.
Flutter integration probes may install/launch/uninstall their test target; they
must not be run against a personal/production session without a dedicated setup.
#>
[CmdletBinding()]
param(
  [string]$Serial = '',
  [string]$Package = 'buzz.linkx.linkx_flutter.test',
  [string]$AdbPath = '',
  [string]$OutputPath = '',
  [string]$ApkPath = '',
  [string]$ApkSignerPath = '',
  [string]$ExpectedSignerSha256 = ''
)

function Assert-QapSerial([string]$Value) {
  if ($Value -notmatch '^[A-Za-z0-9_\[\]][A-Za-z0-9_.:\[\]-]{0,199}$') {
    throw 'Invalid device selector; its value has not been logged.'
  }
}
function Assert-QapPackage([string]$Value) {
  if ($Value -notmatch '^[A-Za-z][A-Za-z0-9_]*(\.[A-Za-z][A-Za-z0-9_]*)+$') {
    throw 'Invalid Android package identifier.'
  }
}
function Assert-QapReadCommand([string[]]$Arguments) {
  if ($Arguments.Count -eq 2 -and $Arguments[0] -ceq 'devices' -and $Arguments[1] -ceq '-l') { return }
  if ($Arguments.Count -ne 5 -and $Arguments.Count -ne 6) { throw 'ADB command is outside the read-only allowlist.' }
  if ($Arguments[0] -cne '-s' -or $Arguments[2] -cne 'shell') { throw 'ADB command is outside the read-only allowlist.' }
  Assert-QapSerial $Arguments[1]
  if ($Arguments.Count -eq 5 -and $Arguments[3] -ceq 'getprop' -and $Arguments[4] -cin @(
    'ro.build.version.sdk','ro.build.version.release','ro.product.brand','ro.product.manufacturer',
    'ro.product.model','ro.product.cpu.abilist','ro.kernel.qemu','ro.hardware'
  )) { return }
  if ($Arguments.Count -eq 6 -and $Arguments[3] -ceq 'dumpsys' -and $Arguments[4] -ceq 'package') {
    Assert-QapPackage $Arguments[5]
    return
  }
  throw 'ADB command is outside the read-only allowlist.'
}
function Invoke-QapReadAdb([string]$Executable, [string[]]$Arguments) {
  Assert-QapReadCommand $Arguments
  $info = New-Object System.Diagnostics.ProcessStartInfo
  $info.FileName = $Executable
  # All arguments have been restricted above: no whitespace, shell expansion or quotes.
  $info.Arguments = $Arguments -join ' '
  $info.UseShellExecute = $false
  $info.CreateNoWindow = $true
  $info.RedirectStandardOutput = $true
  $info.RedirectStandardError = $true
  $process = New-Object System.Diagnostics.Process
  $process.StartInfo = $info
  try {
    if (-not $process.Start()) { throw 'ADB read could not start.' }
    $stdout = $process.StandardOutput.ReadToEndAsync()
    $stderr = $process.StandardError.ReadToEndAsync()
    if (-not $process.WaitForExit(20000)) {
      $process.Kill()
      throw 'ADB read timed out; device was not changed.'
    }
    $text = $stdout.GetAwaiter().GetResult()
    $null = $stderr.GetAwaiter().GetResult()
    if ($process.ExitCode -ne 0) { throw 'ADB read failed; raw device details were suppressed.' }
    return $text
  } finally { $process.Dispose() }
}
function ConvertFrom-QapDevices([string]$Text) {
  foreach ($line in ($Text -split '\r?\n')) {
    if ($line -match '^(\S+)\s+(device|offline|unauthorized|recovery|sideload|bootloader|no permissions)(?:\s|$)') {
      $selector = $Matches[1]
      Assert-QapSerial $selector
      [pscustomobject]@{ Selector = $selector; State = $Matches[2]; Usb = ($line -match '\susb:') }
    }
  }
}
function ConvertTo-QapSafeProperty([string]$Value) {
  $trimmed = $Value.Trim()
  if ($trimmed.Length -gt 100 -or $trimmed -match '[\x00-\x1f\x7f]') { return '[unavailable]' }
  return $trimmed
}
function Get-QapDeviceKind([hashtable]$Properties, [bool]$EmulatorSelector) {
  if ($Properties['ro.kernel.qemu'] -eq '1' -or $EmulatorSelector -or
      $Properties['ro.hardware'] -match '^(ranchu|goldfish|vbox.*)$') { return 'emulator' }
  if ($Properties['ro.kernel.qemu'] -in @('', '0') -and
      $Properties['ro.product.manufacturer'] -and $Properties['ro.product.model'] -and
      $Properties['ro.product.model'] -notmatch '(?i)(sdk|emulator|virtual|genymotion)' -and
      $Properties['ro.product.manufacturer'] -notmatch '(?i)(genymotion|unknown)') { return 'physical-candidate' }
  return 'unknown'
}
function ConvertFrom-QapPackage([string]$Text, [string]$Target) {
  Assert-QapPackage $Target
  $header = '(?m)^\s*Package \[' + [regex]::Escape($Target) + '\]'
  if ($Text -notmatch $header) {
    return [ordered]@{ installed = $false; installedSignatureVerified = $false }
  }
  $versionCode = [regex]::Match($Text, '(?m)^\s*versionCode=(\d+)')
  $versionName = [regex]::Match($Text, '(?m)^\s*versionName=([^\r\n]+)')
  $targetSdk = [regex]::Match($Text, '\btargetSdk=(\d+)')
  $minSdk = [regex]::Match($Text, '\bminSdk=(\d+)')
  $flags = [regex]::Match($Text, '(?m)^\s*(?:pkgFlags|flags)=\[([^\]]*)\]')
  return [ordered]@{
    installed = $true
    installedStateScope = 'package-manager-record-not-current-user-availability'
    currentUserAvailabilityVerified = $false
    versionCode = $(if ($versionCode.Success) { [long]$versionCode.Groups[1].Value } else { $null })
    versionName = $(if ($versionName.Success) { ConvertTo-QapSafeProperty $versionName.Groups[1].Value } else { $null })
    minSdk = $(if ($minSdk.Success) { [int]$minSdk.Groups[1].Value } else { $null })
    targetSdk = $(if ($targetSdk.Success) { [int]$targetSdk.Groups[1].Value } else { $null })
    debuggable = $(if ($flags.Success) { $flags.Groups[1].Value -match '\bDEBUGGABLE\b' } else { $null })
    signingMode = 'unknown-not-inferred-from-debuggable'
    installedSignatureVerified = $false
  }
}
function ConvertFrom-QapSigner([string]$Text, [int]$ExitCode, [string]$Expected = '') {
  $fingerprints = @([regex]::Matches($Text, '(?im)^Signer #\d+ certificate SHA-256 digest:\s*([a-f0-9]{64})\s*$') |
    ForEach-Object { $_.Groups[1].Value.ToLowerInvariant() } | Select-Object -Unique)
  $verified = $ExitCode -eq 0 -and $fingerprints.Count -gt 0
  return [ordered]@{
    scope = 'local-apk-only-not-installed-app'
    signatureVerified = $verified
    signerSha256 = $fingerprints
    hasAndroidDebugSubject = ($Text -match '(?im)^Signer #\d+ certificate DN:.*\bCN=Android Debug(?:,|$)')
    expectedSignerMatches = $(if ($Expected) { $verified -and $fingerprints.Count -eq 1 -and $fingerprints[0] -ceq $Expected } else { $null })
    productionIdentityEstablished = $false
  }
}
function Resolve-QapAdb([string]$Requested) {
  if ($Requested) {
    if (-not (Test-Path -LiteralPath $Requested -PathType Leaf)) { throw 'ADB executable was not found.' }
    return (Resolve-Path -LiteralPath $Requested).Path
  }
  foreach ($sdkRoot in @($env:ANDROID_SDK_ROOT, $env:ANDROID_HOME, $(if ($env:LOCALAPPDATA) { Join-Path $env:LOCALAPPDATA 'linkx-tools/android-sdk' }))) {
    if ($sdkRoot) {
      $candidate = Join-Path $sdkRoot 'platform-tools/adb.exe'
      if (Test-Path -LiteralPath $candidate -PathType Leaf) { return $candidate }
    }
  }
  $command = Get-Command adb -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
  if ($command) { return $command.Source }
  throw 'ADB not found. Provide -AdbPath; this tool does not download an SDK.'
}
function New-QapDeviceReport([string]$Executable, [object]$Device, [int]$Ordinal, [string]$Target) {
  $report = [ordered]@{ index = $Ordinal; state = $Device.State; inspected = $false }
  if ($Device.State -ne 'device') { return $report }
  $properties = @{}
  foreach ($property in @('ro.build.version.sdk','ro.build.version.release','ro.product.brand','ro.product.manufacturer',
      'ro.product.model','ro.product.cpu.abilist','ro.kernel.qemu','ro.hardware')) {
    $properties[$property] = ConvertTo-QapSafeProperty (Invoke-QapReadAdb $Executable @('-s',$Device.Selector,'shell','getprop',$property))
  }
  $api = 0
  if (-not [int]::TryParse($properties['ro.build.version.sdk'], [ref]$api) -or $api -lt 1 -or $api -gt 200) {
    throw 'Device did not return a valid Android API level.'
  }
  $report.inspected = $true
  $report.kind = Get-QapDeviceKind $properties ($Device.Selector -match '^emulator-\d+$')
  $report.kindConfidence = 'system-properties-and-adb-selector-not-physical-attestation'
  $report.transport = if ($Device.Usb) { 'usb' } elseif ($Device.Selector -match '^emulator-\d+$') { 'local-emulator' } elseif ($Device.Selector -match ':|_adb-tls-') { 'remote-or-wireless-adb' } else { 'unspecified' }
  $report.apiLevel = $api
  $report.androidRelease = $properties['ro.build.version.release']
  $report.brand = $properties['ro.product.brand']
  $report.manufacturer = $properties['ro.product.manufacturer']
  $report.model = $properties['ro.product.model']
  $report.abis = @($properties['ro.product.cpu.abilist'] -split ',' | Where-Object { $_ -match '^[a-zA-Z0-9_-]+$' })
  $packageText = Invoke-QapReadAdb $Executable @('-s',$Device.Selector,'shell','dumpsys','package',$Target)
  $report.package = ConvertFrom-QapPackage $packageText $Target
  return $report
}

# Dot sourcing loads pure parsers/guards for offline self-tests; it never reads a device.
if ($MyInvocation.InvocationName -eq '.') { return }
$ErrorActionPreference = 'Stop'
try {
  Assert-QapPackage $Package
  if ($Serial) { Assert-QapSerial $Serial }
  if ($ExpectedSignerSha256) {
    $ExpectedSignerSha256 = $ExpectedSignerSha256.Replace(':','').ToLowerInvariant()
    if ($ExpectedSignerSha256 -notmatch '^[a-f0-9]{64}$' -or -not $ApkPath) { throw 'Expected certificate requires an APK and a full SHA-256 fingerprint.' }
  }
  if ($OutputPath -and (Test-Path -LiteralPath $OutputPath)) { throw 'Evidence exists; choose a new output path.' }
  $adb = Resolve-QapAdb $AdbPath
  $devices = @(ConvertFrom-QapDevices (Invoke-QapReadAdb $adb @('devices','-l')))
  if ($Serial) {
    $devices = @($devices | Where-Object { $_.Selector -ceq $Serial })
    if ($devices.Count -ne 1) { throw 'Selected device is absent or ambiguous; selector not logged.' }
  }
  $reports = @()
  $ordinal = 0
  foreach ($device in $devices) { $reports += New-QapDeviceReport $adb $device (++$ordinal) $Package }
  $result = [ordered]@{
    schema = 1; observedUtc = [DateTime]::UtcNow.ToString('o'); scope = 'read-only-adb-device-preflight-not-black-box-acceptance'
    serialsIncluded = $false; accountDataRead = $false; deviceStateChanged = $false; uiReadOrOperated = $false
    requestedPackage = $Package; explicitDeviceSelection = [bool]$Serial; devices = $reports
    usableDeviceCount = @($reports | Where-Object { $_.inspected }).Count
    requiresManualValidation = @('physical model and OEM identification','camera/microphone and file providers','background and locked-screen notification','OEM battery restrictions, process kill and reboot','real network interruption and restoration','system font size, keyboard, navigation and gesture layouts')
  }
  if ($ApkPath) {
    if (-not (Test-Path -LiteralPath $ApkPath -PathType Leaf)) { throw 'Local APK was not found.' }
    if (-not $ApkSignerPath -or -not (Test-Path -LiteralPath $ApkSignerPath -PathType Leaf)) { throw 'Optional APK verification requires an existing -ApkSignerPath.' }
    $previous = $ErrorActionPreference
    try {
      $ErrorActionPreference = 'Continue'
      $signatureOutput = & $ApkSignerPath verify --print-certs (Resolve-Path -LiteralPath $ApkPath).Path 2>&1
      $signatureExit = $LASTEXITCODE
    } finally { $ErrorActionPreference = $previous }
    $result.localApk = ConvertFrom-QapSigner ($signatureOutput -join "`n") $signatureExit $ExpectedSignerSha256
    $result.localApk.sha256 = (Get-FileHash -LiteralPath $ApkPath -Algorithm SHA256).Hash.ToLowerInvariant()
    $result.localApk.bytes = (Get-Item -LiteralPath $ApkPath).Length
  }
  $json = $result | ConvertTo-Json -Depth 8
  if ($OutputPath) {
    $absoluteOutput = [IO.Path]::GetFullPath($OutputPath)
    $directory = [IO.Path]::GetDirectoryName($absoluteOutput)
    if (-not (Test-Path -LiteralPath $directory -PathType Container)) { throw 'Evidence parent directory must already exist.' }
    $bytes = (New-Object Text.UTF8Encoding($false)).GetBytes($json)
    $stream = [IO.File]::Open($absoluteOutput, [IO.FileMode]::CreateNew, [IO.FileAccess]::Write)
    try { $stream.Write($bytes, 0, $bytes.Length) } finally { $stream.Dispose() }
  }
  Write-Output $json
  if ($result.usableDeviceCount -eq 0) { exit 2 }
  if ($ApkPath -and (-not $result.localApk.signatureVerified -or $result.localApk.expectedSignerMatches -eq $false)) { exit 3 }
} catch {
  # Do not echo native stderr, selectors, paths, account data or a PowerShell stack.
  Write-Output '{"schema":1,"preflightFailed":true,"deviceStateChanged":false,"error":"Preflight could not complete. Check ADB authorization, exact selector, input paths and output-file uniqueness; no device action was performed."}'
  exit 1
}
