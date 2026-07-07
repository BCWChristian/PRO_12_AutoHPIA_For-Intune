<#
.SYNOPSIS
    Detection script for HP Driver Updates via HPIA.
.DESCRIPTION
    Checks if HP Image Assistant has successfully run and updated drivers in the last 14 days
    by checking a custom registry key.
#>

$RegKey = "HKLM:\SOFTWARE\IT_Config\HPIA"
$RegValueName = "LastDriverUpdate"
$MaxDaysOld = 14

try {
    if (Test-Path -Path $RegKey) {
        $LastRunStr = Get-ItemPropertyValue -Path $RegKey -Name $RegValueName -ErrorAction SilentlyContinue
        
        if ($LastRunStr) {
            $LastRunDate = [datetime]::Parse($LastRunStr)
            $DaysSinceRun = (Get-Date) - $LastRunDate
            
            if ($DaysSinceRun.TotalDays -lt $MaxDaysOld) {
                Write-Output "Compliant: HPIA driver update was run $($DaysSinceRun.ToString('dd')) days ago (Threshold: $MaxDaysOld days)."
                exit 0
            } else {
                Write-Output "Non-Compliant: HPIA driver update was run $($DaysSinceRun.ToString('dd')) days ago. Needs remediation."
                exit 1
            }
        }
    }
    
    Write-Output "Non-Compliant: HPIA driver update has never been recorded on this device."
    exit 1
} catch {
    Write-Warning "Error during detection: $_"
    exit 1
}
