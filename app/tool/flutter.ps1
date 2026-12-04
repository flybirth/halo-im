param([Parameter(ValueFromRemainingArguments = $true)][string[]]$FlutterArguments)
$ErrorActionPreference = 'Stop'
if ($FlutterArguments.Count -ge 2 -and
    $FlutterArguments[0] -eq 'build' -and
    $FlutterArguments[1] -in @('apk', 'appbundle') -and
    -not ($FlutterArguments | Where-Object { $_ -match '^(--target|-t)(=|$)' })) {
    $FlutterArguments += '--target=lib/remote_shell.dart'
}
$linkxPreviousNoProxy = $env:NO_PROXY
try {
    # Flutter's device VM service is forwarded to loopback. Never send that
    # local debugger WebSocket to a workstation's external HTTP proxy.
    $env:NO_PROXY = (@($linkxPreviousNoProxy, '127.0.0.1', 'localhost', '::1') | Where-Object { $_ }) -join ','
    $flutterCommand = Get-Command flutter -ErrorAction SilentlyContinue
    $linkxFlutter = Join-Path $env:LOCALAPPDATA 'linkx-tools\flutter\bin\flutter.bat'
    # Windows PowerShell wraps redirected native stderr as error records. A
    # Gradle warning is not a failed build; use Flutter's exit code below.
    $ErrorActionPreference = 'Continue'
    if ($flutterCommand) { & $flutterCommand.Source @FlutterArguments }
    elseif (Test-Path -LiteralPath $linkxFlutter) { & $linkxFlutter @FlutterArguments }
    else { throw 'Install Flutter SDK and add it to PATH. See https://docs.flutter.dev/install/manual' }
    $linkxFlutterExitCode = $LASTEXITCODE
} finally {
    $env:NO_PROXY = $linkxPreviousNoProxy
}
exit $linkxFlutterExitCode
