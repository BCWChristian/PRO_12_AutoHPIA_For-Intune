$Detect = Join-Path $PSScriptRoot "Detect.ps1"
$Remediate = Join-Path $PSScriptRoot "Remediate.ps1"

Write-Host "Running Detection Script..." -ForegroundColor Cyan
powershell -ExecutionPolicy Bypass -File "$Detect"

if ($LASTEXITCODE -eq 1) {
    Write-Host "`nDetection returned Exit Code 1. Running Remediation Script..." -ForegroundColor Yellow
    powershell -ExecutionPolicy Bypass -File "$Remediate"
    
    $RemediateExitCode = $LASTEXITCODE
    Write-Host "`nRemediation finished with Exit Code: $RemediateExitCode" -ForegroundColor Cyan
} else {
    Write-Host "`nDetection returned Exit Code 0. Device is already compliant. Remediation skipped." -ForegroundColor Green
}
