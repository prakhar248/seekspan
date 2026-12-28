# Local, unsigned Windows bundle and development-signed Android APK.
[CmdletBinding()]
param([Parameter(Mandatory)][string] $OutputDirectory)
$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $true
if ($PSVersionTable.PSVersion -lt [version]'7.4') { throw 'Use PowerShell 7.4+' }
$outputPath = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($OutputDirectory)
if (Test-Path -LiteralPath $outputPath) { throw 'Choose an unused output directory' }
Push-Location (Split-Path $PSScriptRoot)
try {
    $sdk = flutter --version --machine | ConvertFrom-Json
    if ($sdk.frameworkVersion -ne '3.50.2' -or $sdk.dartSdkVersion -ne '3.14.2') {
        throw 'Expected Flutter 3.50.2 and Dart 3.14.2'
    }
    flutter pub get --enforce-lockfile
    dart format --output=none --set-exit-if-changed .
    flutter analyze --no-pub
    flutter test --no-pub -j 2
    python -m unittest discover -s tool -p test_package_internal.py
    flutter build windows --release --no-pub
    flutter test --no-pub --dart-define=OCR_LIBRARY=build/windows/x64/runner/Release/seekspan_ocr.dll test/ocr/native_test.dart
    # Generate local.properties and the ignored Gradle launcher on fresh workers.
    # This intermediate APK may include other JNI ABIs. Never stage it.
    flutter build apk --release --target-platform android-arm64 --no-pub
    Push-Location android
    try {
        $split = @('--max-workers=2', '-Ptarget=lib/main.dart', '-Ptarget-platform=android-arm64',
                   '-Psplit-per-abi=true', '-Pforce-version-code-ignoring-abi=true')
        .\gradlew.bat @split :app:assembleRelease
    } finally {
        Pop-Location
    }
    python tool/package_internal.py $outputPath
} finally {
    Pop-Location
}
