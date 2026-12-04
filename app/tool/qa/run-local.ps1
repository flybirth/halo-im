param([ValidatePattern('^[a-z0-9-]{1,30}$')][string]$Run = 'final-r5')
$ErrorActionPreference = 'Stop'
$qaRoot = (Resolve-Path (Join-Path $PSScriptRoot '../..')).Path
$qaOutput = Join-Path $qaRoot 'build/qa-20261020'
New-Item -ItemType Directory -Force -Path $qaOutput | Out-Null
$results = @()
Push-Location $qaRoot
try {
  function Invoke-QaCheck([string]$Name, [string]$Executable, [string[]]$CheckArguments) {
    $log = Join-Path $qaOutput "$Name-$Run.log"
    if (Test-Path -LiteralPath $log) { throw "Refusing to replace evidence: $Name-$Run" }
    $started = [DateTime]::UtcNow
    $previous = $ErrorActionPreference
    try {
      $ErrorActionPreference = 'Continue'
      & $Executable @CheckArguments *> $log
      $code = $LASTEXITCODE
    } finally { $ErrorActionPreference = $previous }
    [pscustomobject]@{
      name = $Name; exitCode = $code; passed = ($code -eq 0)
      log = [System.IO.Path]::GetFileName($log)
      startedAtUtc = $started.ToString('o')
      finishedAtUtc = [DateTime]::UtcNow.ToString('o')
      sha256 = (Get-FileHash -Algorithm SHA256 -LiteralPath $log).Hash.ToLowerInvariant()
    }
  }
  $results += Invoke-QaCheck 'unit-widget' '.\tool\flutter.ps1' @('test','--no-pub','--reporter','expanded')
  $results += Invoke-QaCheck 'analyze' '.\tool\flutter.ps1' @('analyze','--no-pub')
  foreach ($name in @('android_notification_compat','android_push_lifecycle','ios_notification_session','native_localization','product_identity')) {
    $results += Invoke-QaCheck "check-$name" 'node' @("tool/check_$name.mjs")
  }
  $results += Invoke-QaCheck 'contract-qa-guards' 'node' @('--test','tool/legacy-client-scopes.test.mjs','tool/qa/mobile-receiver.test.mjs','tool/qa/mobile-notification-sender.test.mjs')
  $results += Invoke-QaCheck 'legacy-inventory' 'node' @('tool/legacy-contract.mjs','--check')
  $unitLog = Get-Content -Raw -LiteralPath (Join-Path $qaOutput "unit-widget-$Run.log")
  $unitMatch = [regex]::Match($unitLog, '\+(\d+)(?: ~(\d+))?: All tests passed!')
  $passed = @($results | Where-Object { -not $_.passed }).Count -eq 0 -and $unitMatch.Success
  $result = [ordered]@{
    run = $Run; scope = 'portable white-box tests and native source guards, not real-device delivery'
    passed = $passed; flutterPassed = $(if ($unitMatch.Success) { [int]$unitMatch.Groups[1].Value } else { $null })
    flutterSkipped = $(if ($unitMatch.Groups[2].Success) { [int]$unitMatch.Groups[2].Value } else { 0 })
    checks = $results
  }
  $summary = Join-Path $qaOutput "local-checks-$Run.json"
  if (Test-Path -LiteralPath $summary) { throw 'Refusing to replace summary evidence' }
  [System.IO.File]::WriteAllText($summary, ($result | ConvertTo-Json -Depth 8), (New-Object System.Text.UTF8Encoding($false)))
  $result | ConvertTo-Json -Depth 8
  if (-not $passed) { exit 1 }
} finally { Pop-Location }
