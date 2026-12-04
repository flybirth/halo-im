param([Parameter(ValueFromRemainingArguments = $true)][string[]]$BuildArguments)

$ErrorActionPreference = 'Stop'
$appRoot = Split-Path -Parent $PSScriptRoot
$shellProject = Join-Path $appRoot ('build/shell-projects/' + [guid]::NewGuid().ToString('N'))
$flutter = Join-Path $PSScriptRoot 'flutter.ps1'
$config = Join-Path $appRoot 'config/legacy-routing.json'
if (-not $BuildArguments) {
    $BuildArguments = @('apk', '--profile', '--target-platform=android-arm64', "--dart-define-from-file=$config")
}

function Copy-ShellFile([string]$RelativePath) {
    $destination = Join-Path $shellProject $RelativePath
    New-Item -ItemType Directory -Force (Split-Path -Parent $destination) | Out-Null
    Copy-Item -LiteralPath (Join-Path $appRoot $RelativePath) -Destination $destination
}

$androidFiles = git -C $appRoot ls-files --cached --others --exclude-standard -- android
if ($LASTEXITCODE -ne 0 -or -not $androidFiles) { throw 'Could not list the shared Android sources.' }
$androidFiles = @($androidFiles | Where-Object { Test-Path -LiteralPath (Join-Path $appRoot $_) })
$dartFiles = @(
    'lib/remote_shell.dart',
    'lib/shell_launch_view.dart',
    'lib/core/api_error.dart',
    'lib/core/app_environment.dart',
    'lib/core/bundled_runtime_origins.dart',
    'lib/core/runtime_origins.dart',
    'lib/core/session_vault.dart'
)
foreach ($relativePath in $androidFiles + $dartFiles + @('pubspec.lock')) {
    Copy-ShellFile $relativePath
}

# Keep the shell on the same versions as the application without registering
# the application's native IM, media, and other business plugins.
$manifest = Get-Content -LiteralPath (Join-Path $appRoot 'pubspec.yaml')
$shared = foreach ($dependency in 'dio', 'flutter_secure_storage', 'webview_flutter', 'webview_flutter_android', 'webview_flutter_wkwebview', 'permission_handler', 'image_picker') {
    $line = $manifest | Where-Object { $_ -match "^  ${dependency}:" }
    if (-not $line) { throw "Missing shell dependency $dependency." }
    $line
}
$version = $manifest | Where-Object { $_ -match '^version: ' }
$sdk = $manifest | Where-Object { $_ -match '^  sdk: ' }
@(
    'name: linkx_flutter',
    'publish_to: none',
    $version,
    'environment:',
    $sdk,
    'dependencies:',
    '  flutter:',
    '    sdk: flutter',
    $shared,
    'flutter:',
    '  uses-material-design: true',
    '  assets:',
    '    - android/app/src/main/res/mipmap-xxxhdpi/ic_launcher.png'
) | Set-Content -Encoding ascii -LiteralPath (Join-Path $shellProject 'pubspec.yaml')

if ($env:OS -eq 'Windows_NT') {
    # The workspace and pub cache can be on different Windows drives.
    Add-Content -LiteralPath (Join-Path $shellProject 'android/gradle.properties') -Value (
        "`nkotlin.incremental=false`nkotlin.compiler.execution.strategy=in-process"
    )
}

# Resolve relative define files from the main app, not the staged project.
$BuildArguments = foreach ($argument in $BuildArguments) {
    if ($argument -match '^--dart-define-from-file=(.+)$' -and -not [IO.Path]::IsPathRooted($Matches[1])) {
        '--dart-define-from-file=' + (Join-Path $appRoot $Matches[1])
    } else { $argument }
}

Push-Location $shellProject
try {
    & $flutter pub get --offline
    if ($LASTEXITCODE -ne 0) { & $flutter pub get }
    if ($LASTEXITCODE -ne 0) { throw 'Shell dependency resolution failed.' }
    & $flutter build @BuildArguments --target=lib/remote_shell.dart --no-pub
    if ($LASTEXITCODE -ne 0) { throw 'Shell build failed.' }

    $mode = 'release'
    if ($BuildArguments -contains '--profile') { $mode = 'profile' }
    if ($BuildArguments -contains '--debug') { $mode = 'debug' }
    $outputs = if ($BuildArguments[0] -eq 'appbundle') {
        Get-ChildItem -LiteralPath "build/app/outputs/bundle/$mode" -Filter '*.aab'
    } else {
        Get-ChildItem -LiteralPath 'build/app/outputs/flutter-apk' -Filter "*$mode.apk"
    }
    if (-not $outputs) { throw 'Shell build did not produce an Android package.' }
    $previewDir = Join-Path $appRoot 'build/preview'
    New-Item -ItemType Directory -Force $previewDir | Out-Null
    $tag = ($version -replace '^version:\s*', '') -replace '\+', '-'
    $buildNumber = $BuildArguments | Where-Object { $_ -match '^--build-number=\d+$' } | Select-Object -Last 1
    if ($buildNumber) {
        $tag = ($tag -replace '-\d+$', '') + '-' + ($buildNumber -replace '^--build-number=', '')
    }
    foreach ($artifact in $outputs) {
        $destination = Join-Path $previewDir "Halo-H5-Lite-$tag-$($artifact.Name)"
        Copy-Item -LiteralPath $artifact.FullName -Destination $destination -Force
        Get-Item -LiteralPath $destination | Select-Object FullName, Length
    }
} finally {
    Pop-Location
}
