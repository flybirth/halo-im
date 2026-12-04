param(
    [string]$ConfigFile = 'config/legacy-routing.json',
    [ValidateSet('debug', 'profile')][string]$Mode = 'profile'
)
$ErrorActionPreference = 'Stop'

function Resolve-PreviewEnvironment {
    param([Parameter(Mandatory = $true)][object]$Configuration)

    $environmentProperty = $Configuration.PSObject.Properties['LINKX_ENVIRONMENT']
    $environment = if ($null -eq $environmentProperty) { 'production' } else { [string]$environmentProperty.Value }
    $testOrigin = [string]$Configuration.LINKX_TEST_ORIGIN
    if ($environment -ceq 'test') {
        if ($testOrigin -cne 'https://test.linkx.buzz') {
            throw 'Test previews require LINKX_TEST_ORIGIN=https://test.linkx.buzz.'
        }
        if (-not [string]::IsNullOrEmpty([string]$Configuration.LINKX_REMOTE_CONFIG_URL)) {
            throw 'Test previews use the isolated test origin, not a legacy routing document.'
        }
        return 'test'
    }
    if ($environment -cne 'production') {
        throw 'LINKX_ENVIRONMENT must be production or test.'
    }
    if (-not [string]::IsNullOrEmpty($testOrigin)) {
        throw 'A test origin cannot be used in a production preview.'
    }
    $document = $null
    if (-not [uri]::TryCreate([string]$Configuration.LINKX_REMOTE_CONFIG_URL, [UriKind]::Absolute, [ref]$document) -or
        $document.Scheme -ne 'https' -or -not $document.Host -or $document.UserInfo) {
        throw 'A trusted HTTPS legacy routing document is required.'
    }
    return 'production'
}

$clientRoot = Split-Path -Parent $PSScriptRoot
Push-Location $clientRoot
try {
    $config = Get-Content -Raw -Encoding UTF8 -LiteralPath $ConfigFile | ConvertFrom-Json
    $previewEnvironment = Resolve-PreviewEnvironment $config
    & "$PSScriptRoot/flutter.ps1" analyze --no-pub
    if ($LASTEXITCODE -ne 0) { throw 'Static analysis failed.' }
    & "$PSScriptRoot/flutter.ps1" test --reporter expanded
    if ($LASTEXITCODE -ne 0) { throw 'Tests failed.' }
    if ($previewEnvironment -eq 'production') {
        & "$PSScriptRoot/build-shell.ps1" apk "--$Mode" --target-platform android-arm64 "--dart-define-from-file=$ConfigFile"
        return
    }
    & "$PSScriptRoot/flutter.ps1" build apk "--$Mode" --target-platform android-arm64 --target=lib/main.dart "--dart-define-from-file=$ConfigFile"
    if ($LASTEXITCODE -ne 0) { throw 'Android build failed.' }
    $output = Join-Path $clientRoot 'build/preview'
    New-Item -ItemType Directory -Force -Path $output | Out-Null
    $versionMatch = Select-String -LiteralPath 'pubspec.yaml' -Pattern '^version:\s*([^+\s]+)'
    if (-not $versionMatch) { throw 'Missing preview version.' }
    $previewVersion = $versionMatch.Matches[0].Groups[1].Value
    $environmentTag = if ($previewEnvironment -ceq 'test') { '-test' } else { '' }
    $apk = Join-Path $output "LINKX-Preview$environmentTag-$previewVersion-$Mode-android-arm64.apk"
    Copy-Item -LiteralPath "build/app/outputs/flutter-apk/app-$Mode.apk" -Destination $apk -Force
    Get-FileHash -Algorithm SHA256 -LiteralPath $apk | Format-List
    Write-Output "Preview APK: $apk"
    if ($previewEnvironment -ceq 'test') {
        Write-Output 'Isolated test preview: test.linkx.buzz; Android applicationId buzz.linkx.linkx_flutter.test; display name linkx. Does not replace the production Flutter app.'
    }
    Write-Output 'Development-signed preview only, not a production release. Profile uses AOT for performance evaluation; verify physical-device calls and push separately.'
} finally {
    Pop-Location
}
