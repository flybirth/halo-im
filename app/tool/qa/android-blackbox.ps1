param(
  [ValidateSet('Inspect','Capture','Tap','TapFirstLine','SystemTap','Back','Home','Launch','LoginTestA','TypeFixture','AuthValidation')]
  [string]$Action = 'Inspect',
  [string]$Label = '',
  [string]$Name = 'screen',
  [string]$Fixture = ''
)
$ErrorActionPreference = 'Stop'
$qaRoot = (Resolve-Path (Join-Path $PSScriptRoot '../..')).Path
$qaOutput = Join-Path $qaRoot 'build/qa-20261020'
$qaAdb = Join-Path $env:LOCALAPPDATA 'linkx-tools/android-sdk/platform-tools/adb.exe'
$qaPackage = 'buzz.linkx.linkx_flutter.test'
New-Item -ItemType Directory -Force -Path $qaOutput | Out-Null

function Invoke-QaAdb([string[]]$Arguments) {
  $previousPreference = $ErrorActionPreference
  try {
    $ErrorActionPreference = 'Continue'
    $result = & $qaAdb -s emulator-5554 @Arguments 2>&1
    $exitCode = $LASTEXITCODE
  } finally { $ErrorActionPreference = $previousPreference }
  if ($exitCode -ne 0) { throw 'Android operation failed; stopped without retrying an action.' }
  return $result
}
function Assert-QaForeground {
  $focus = (Invoke-QaAdb @('shell','dumpsys','window')) -join "`n"
  if ($focus -notmatch ('mCurrentFocus=Window\{[^\r\n]* ' + [regex]::Escape($qaPackage) + '/')) {
    throw 'Test application is not foreground; no tap performed.'
  }
}
function Read-QaUi {
  $result = Invoke-QaAdb @('shell','uiautomator','dump','/data/local/tmp/linkx-qa.xml')
  if ("$result" -notmatch 'UI hierchary dumped') { throw 'Fresh accessibility tree unavailable.' }
  [xml]$xml = (Invoke-QaAdb @('shell','cat','/data/local/tmp/linkx-qa.xml')) -join ''
  return $xml
}
function Get-QaNodes {
  return (Read-QaUi).SelectNodes('//node')
}
function Tap-QaNode($Node) {
  Assert-QaForeground
  if (@($Node).Count -ne 1 -or $Node.package -ne $qaPackage -or $Node.enabled -ne 'true') {
    throw 'Target is absent, ambiguous, disabled or outside the test app.'
  }
  $b = @([regex]::Matches($Node.bounds, '\d+') | ForEach-Object { [int]$_.Value })
  if ($b.Count -ne 4 -or $b[0] -ge $b[2] -or $b[1] -ge $b[3]) { throw 'Invalid visible target bounds.' }
  Invoke-QaAdb @('shell','input','tap',"$([int](($b[0]+$b[2])/2))","$([int](($b[1]+$b[3])/2))") | Out-Null
}
function Tap-QaLabel([string]$Text) {
  $nodes = @(Get-QaNodes | Where-Object { $_.package -eq $qaPackage -and ($_.text -eq $Text -or $_.'content-desc' -eq $Text) })
  if ($nodes.Count -gt 1) { $nodes = @($nodes | Where-Object { $_.clickable -eq 'true' }) }
  Tap-QaNode $nodes
}
function Assert-QaText([string]$Text) {
  $found = @(Get-QaNodes | Where-Object { $_.package -eq $qaPackage -and ($_.text -like "*$Text*" -or $_.'content-desc' -like "*$Text*") })
  if (-not $found.Count) { throw "Expected user-facing state is missing: $Text" }
}
function Save-QaScreen([string]$ScreenName) {
  if ($ScreenName -notmatch '^[a-z0-9-]{1,70}$') { throw 'Invalid evidence filename.' }
  $view = Read-QaUi
  # Never persist the password field value, even if Android exposes it.
  foreach ($node in $view.SelectNodes('//node[@password="true"]')) { $node.SetAttribute('text','[REDACTED]') }
  $view.Save((Join-Path $qaOutput "$ScreenName.xml"))
  Invoke-QaAdb @('shell','screencap','-p','/data/local/tmp/linkx-qa.png') | Out-Null
  Invoke-QaAdb @('pull','/data/local/tmp/linkx-qa.png',(Join-Path $qaOutput "$ScreenName.png")) | Out-Null
  Write-Output "Evidence saved: $ScreenName"
}
function Type-QaLiteral([string]$Value) {
  Assert-QaForeground
  if ($Value -notmatch '^[\x21-\x7e]{1,200}$' -or $Value.Contains('%s')) { throw 'Input is not in the diagnostic literal allowlist.' }
  # A quoted single shell argument; no expansion, logging, clipboard or file copy.
  $singleQuote = [string][char]39
  $escapedQuote = $singleQuote + [char]34 + $singleQuote + [char]34 + $singleQuote
  $quoted = $singleQuote + $Value.Replace($singleQuote, $escapedQuote) + $singleQuote
  Invoke-QaAdb @('shell',('input text ' + $quoted)) | Out-Null
}

switch ($Action) {
  'Inspect' {
    Get-QaNodes | Where-Object { $_.text -or $_.'content-desc' -or $_.class -eq 'android.widget.EditText' } |
      ForEach-Object { [pscustomobject]@{Text=$(if ($_.password -eq 'true') {'[REDACTED]'} else {$_.text});Label=$_.'content-desc';Class=$_.class;Bounds=$_.bounds;Enabled=$_.enabled} } |
      Format-Table -AutoSize
  }
  'Capture' { Save-QaScreen $Name }
  'Tap' { Tap-QaLabel $Label }
  'TapFirstLine' {
    $nodes = @(Get-QaNodes | Where-Object { $_.package -eq $qaPackage -and ($_.'content-desc' -split "`n")[0] -eq $Label })
    Tap-QaNode $nodes
  }
  'SystemTap' {
    $nodes = @(Get-QaNodes | Where-Object { $_.package -in @('com.google.android.documentsui','com.google.android.permissioncontroller','com.android.permissioncontroller') -and ($_.text -eq $Label -or $_.'content-desc' -eq $Label) -and $_.enabled -eq 'true' })
    if ($nodes.Count -ne 1) { throw 'System test control is absent or ambiguous.' }
    $b = @([regex]::Matches($nodes[0].bounds, '\d+') | ForEach-Object { [int]$_.Value })
    if ($b.Count -ne 4 -or $b[0] -ge $b[2] -or $b[1] -ge $b[3]) { throw 'Invalid system target.' }
    Invoke-QaAdb @('shell','input','tap',"$([int](($b[0]+$b[2])/2))","$([int](($b[1]+$b[3])/2))") | Out-Null
  }
  'Back' { Assert-QaForeground; Invoke-QaAdb @('shell','input','keyevent','4') | Out-Null }
  'Home' { Assert-QaForeground; Invoke-QaAdb @('shell','input','keyevent','3') | Out-Null }
  'Launch' { Invoke-QaAdb @('shell','am','start','-n',"$qaPackage/buzz.linkx.linkx_flutter.MainActivity") | Out-Null }
  'TypeFixture' {
    if ($Fixture -notmatch '^LINKX-QA-[A-Za-z0-9-]{1,80}$') { throw 'Only visibly synthetic fixture text is permitted.' }
    $fields = @(Get-QaNodes | Where-Object { $_.package -eq $qaPackage -and $_.class -eq 'android.widget.EditText' -and $_.password -ne 'true' })
    Tap-QaNode $fields
    Type-QaLiteral $Fixture
    $entered = @(Get-QaNodes | Where-Object { $_.package -eq $qaPackage -and $_.class -eq 'android.widget.EditText' -and $_.password -ne 'true' })
    if ($entered.Count -ne 1 -or $entered[0].text -ne $Fixture) { throw 'Keyboard changed fixture text; no send or save performed.' }
  }
  'LoginTestA' {
    Assert-QaText '欢迎回来'
    $fields = @(Get-QaNodes | Where-Object { $_.package -eq $qaPackage -and $_.class -eq 'android.widget.EditText' })
    if ($fields.Count -ne 2) { throw 'Login fields are not unique.' }
    $rows = @(Import-Clixml -LiteralPath (Join-Path $env:LOCALAPPDATA 'linkx-tools/test-accounts-0312/accounts.clixml'))
    $account = @($rows | Where-Object { $_.Account -eq 'flutter-test-0312-a' -and $_.Created })
    if ($account.Count -ne 1) { throw 'Dedicated account unavailable.' }
    $nameField = @($fields | Where-Object { $_.password -ne 'true' })
    $passwordField = @($fields | Where-Object { $_.password -eq 'true' })
    if ($nameField.Count -ne 1 -or $passwordField.Count -ne 1 -or $passwordField[0].text -or ($nameField[0].text -and $nameField[0].text -ne $account[0].Account)) { throw 'Login fields contain unexpected values.' }
    if (-not $nameField[0].text) { Tap-QaNode $nameField; Type-QaLiteral $account[0].Account }
    $fields = @(Get-QaNodes | Where-Object { $_.package -eq $qaPackage -and $_.class -eq 'android.widget.EditText' })
    $enteredName = @($fields | Where-Object { $_.password -ne 'true' })
    if ($enteredName.Count -ne 1 -or $enteredName[0].text -ne $account[0].Account) {
      throw 'Keyboard altered the test account; login was not submitted.'
    }
    Tap-QaNode @($fields | Where-Object { $_.password -eq 'true' })
    $secret = $account[0].Credential.GetNetworkCredential().Password
    try { Type-QaLiteral $secret } finally { $secret = $null; $account = $null; $rows = $null }
    Invoke-QaAdb @('shell','input','keyevent','4') | Out-Null
    Tap-QaLabel '登录'
    Write-Output 'Submitted one dedicated staging A login; no credentials emitted.'
  }
  'AuthValidation' {
    Assert-QaText '欢迎回来'
    Tap-QaLabel '登录'
    Assert-QaText '请输入账号或邮箱'
    Assert-QaText '请输入密码'
    Save-QaScreen 'auth-empty-login'
    Tap-QaLabel '忘记密码'
    Assert-QaText '重置密码'
    Save-QaScreen 'auth-reset-form'
    Invoke-QaAdb @('shell','input','keyevent','4') | Out-Null
    Assert-QaText '欢迎回来'
    Tap-QaLabel '注册账号'
    Assert-QaText '创建账号'
    Save-QaScreen 'auth-register-form'
    Invoke-QaAdb @('shell','input','keyevent','4') | Out-Null
    Assert-QaText '欢迎回来'
    Write-Output 'PASS: empty login validation, reset navigation, registration navigation, return to login. No registration/code request submitted.'
  }
}
