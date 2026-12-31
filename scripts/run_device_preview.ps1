$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$flutter = Join-Path $root '.tooling\flutter\bin\flutter.bat'
if (-not (Test-Path -LiteralPath $flutter -PathType Leaf)) {
    throw "Streamlane's local Flutter SDK is missing. Expected $flutter."
}
Push-Location -LiteralPath $root
try {
    $runArguments = @('run', '-d', 'windows', '--debug')
    if (Test-Path -LiteralPath 'config.dev.json' -PathType Leaf) {
        $runArguments += '--dart-define-from-file=config.dev.json'
    }
    $runArguments += '--dart-define=DEVICE_PREVIEW=true'
    & $flutter @runArguments
    $exitCode = $LASTEXITCODE
} finally {
    Pop-Location
}
exit $exitCode
