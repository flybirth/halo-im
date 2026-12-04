$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'device-preflight.ps1')
$passed = 0
function Assert-Case([bool]$Condition, [string]$Name) {
  if (-not $Condition) { throw "FAIL: $Name" }
  $script:passed++
}
function Assert-Rejected([scriptblock]$Body, [string]$Name) {
  $rejected = $false
  try { & $Body } catch { $rejected = $true }
  Assert-Case $rejected $Name
}
$devices = @(ConvertFrom-QapDevices "List of devices attached`nemulator-5554 device product:sdk`nUSB-SYNTHETIC device usb:1-1`n192.0.2.1:5555 unauthorized`n")
Assert-Case ($devices.Count -eq 3 -and $devices[1].Usb -and $devices[2].State -eq 'unauthorized') 'devices parser preserves state without emitting raw device listing'
Assert-QapReadCommand @('devices','-l')
Assert-QapReadCommand @('-s','[::1]:5555','shell','getprop','ro.product.model')
Assert-QapReadCommand @('-s','USB-SYNTHETIC','shell','dumpsys','package','buzz.linkx.linkx_flutter.test')
Assert-Case $true 'USB and remote selectors support read-only commands'
Assert-Rejected { Assert-QapReadCommand @('-s','USB-SYNTHETIC','shell','input','tap','1','1') } 'UI actions denied'
Assert-Rejected { Assert-QapReadCommand @('install','app.apk') } 'installation denied'
Assert-Rejected { Assert-QapReadCommand @('connect','192.0.2.1:5555') } 'connection changes denied'
Assert-Rejected { Assert-QapReadCommand @('-s','USB-SYNTHETIC','shell','getprop','ro.serialno') } 'device serial property denied'
Assert-Rejected { Assert-QapReadCommand @('-s','USB-SYNTHETIC','shell','dumpsys','account') } 'account inspection denied'
Assert-Rejected { Assert-QapReadCommand @('-s','USB-SYNTHETIC','shell','dumpsys','package','safe.app;id') } 'package shell injection denied'
Assert-Rejected { Assert-QapSerial 'USB-SYNTHETIC --transport-id 1' } 'selector option injection denied'
$emulator = @{'ro.kernel.qemu'='1'; 'ro.hardware'='ranchu'; 'ro.product.manufacturer'='Google'; 'ro.product.model'='sdk_gphone64_x86_64'}
$physical = @{'ro.kernel.qemu'='0'; 'ro.hardware'='qcom'; 'ro.product.manufacturer'='Example'; 'ro.product.model'='Physical Test Phone'}
Assert-Case ((Get-QapDeviceKind $emulator $false) -eq 'emulator') 'remote emulator remains emulator'
Assert-Case ((Get-QapDeviceKind $physical $false) -eq 'physical-candidate') 'USB physical candidate not called proven physical device'
Assert-Case ((Get-QapDeviceKind @{} $false) -eq 'unknown') 'missing device properties remain unknown'
$packageText = "Packages:`n  Package [buzz.linkx.linkx_flutter.test] (123):`n    versionCode=38 minSdk=24 targetSdk=36`n    versionName=0.3.18`n    flags=[ HAS_CODE DEBUGGABLE ]`n    User 0: installed=true`n    privateIdentity=must-never-escape"
$packageRecord = ConvertFrom-QapPackage $packageText 'buzz.linkx.linkx_flutter.test'
Assert-Case ($packageRecord.installed -and $packageRecord.versionCode -eq 38 -and $packageRecord.debuggable -and -not $packageRecord.installedSignatureVerified) 'package fields do not confuse debug flag with signature'
Assert-Case (($packageRecord | ConvertTo-Json) -notmatch 'privateIdentity|User 0') 'package raw data omitted'
Assert-Case (-not (ConvertFrom-QapPackage $packageText 'different.app').installed) 'unrelated package not accepted'
Assert-Case (-not (ConvertFrom-QapPackage 'Unable to find package' 'different.app').installed) 'missing package recorded'
$fingerprint = 'a' * 64
$signerText = "Signer #1 certificate DN: CN=Android Debug, O=Android, C=US`nSigner #1 certificate SHA-256 digest: $fingerprint"
$signer = ConvertFrom-QapSigner $signerText 0 $fingerprint
Assert-Case ($signer.signatureVerified -and $signer.expectedSignerMatches -and $signer.hasAndroidDebugSubject -and -not $signer.productionIdentityEstablished) 'APK signer verified only for local artifact, not production identity'
Assert-Case (-not (ConvertFrom-QapSigner $signerText 1 $fingerprint).signatureVerified) 'failed signer exit cannot pass'
Assert-Case (-not (ConvertFrom-QapSigner $signerText 0 ('b' * 64)).expectedSignerMatches) 'wrong expected certificate cannot pass'
Assert-Case (-not (ConvertFrom-QapSigner 'certificate missing' 0 '').signatureVerified) 'missing certificate cannot pass'
# Replace only the reader in this isolated test process. No ADB process starts.
$script:commands = @()
function Invoke-QapReadAdb([string]$Executable, [string[]]$Arguments) {
  Assert-QapReadCommand $Arguments
  $script:commands += ,$Arguments
  if ($Arguments[3] -eq 'dumpsys') { return $packageText }
  switch ($Arguments[4]) {
    'ro.build.version.sdk' { return '35' }
    'ro.build.version.release' { return '15' }
    'ro.product.brand' { return 'synthetic-brand' }
    'ro.product.manufacturer' { return 'Google' }
    'ro.product.model' { return 'sdk_gphone64_x86_64' }
    'ro.product.cpu.abilist' { return 'x86_64' }
    'ro.kernel.qemu' { return '1' }
    'ro.hardware' { return 'ranchu' }
  }
}
$report = New-QapDeviceReport 'not-an-executable' $devices[0] 1 'buzz.linkx.linkx_flutter.test'
$json = $report | ConvertTo-Json -Depth 8
Assert-Case ($report.apiLevel -eq 35 -and $report.kind -eq 'emulator' -and $script:commands.Count -eq 9) 'fixture device executes exactly nine guarded read requests'
Assert-Case ($json -notmatch 'emulator-5554|privateIdentity|must-never-escape|"Selector"') 'device report omits selector and unrelated content'
$before = $script:commands.Count
$notReady = New-QapDeviceReport 'not-an-executable' $devices[2] 2 'buzz.linkx.linkx_flutter.test'
Assert-Case (-not $notReady.inspected -and $script:commands.Count -eq $before) 'unauthorized device never queried'
Write-Output (@{ passed=$passed; failed=0; scope='offline synthetic parser and command-allowlist self-tests'; adbInvoked=$false; deviceStateChanged=$false } | ConvertTo-Json)
