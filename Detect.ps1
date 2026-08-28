<#
.SYNOPSIS
    Detection script for HP Driver Updates via HPIA.
.DESCRIPTION
    Checks if HP Image Assistant has successfully run and updated drivers in the last 14 days
    by checking a custom registry key.
#>

try {
    $Manufacturer = (Get-CimInstance -ClassName Win32_ComputerSystem -ErrorAction Stop).Manufacturer
    if ([string]::IsNullOrWhiteSpace($Manufacturer)) {
        Write-Warning "Failed to determine device manufacturer: Value is null or empty."
        exit 1
    }
} catch {
    Write-Warning "Failed to query Win32_ComputerSystem for manufacturer: $_"
    exit 1
}

$AllowedManufacturers = @("HP", "Hewlett-Packard")
if ($Manufacturer.Trim() -notin $AllowedManufacturers) {
    Write-Output "Compliant: This is a $Manufacturer device, not an HP. Skipping HPIA update process."
    exit 0
}

$RegKey = "HKLM:\SOFTWARE\IT_Config\HPIA"

try {
    $DeviceSupported = Get-ItemPropertyValue -Path $RegKey -Name "DeviceSupported" -ErrorAction SilentlyContinue
    if ($DeviceSupported -eq 0) {
        Write-Output "Compliant: Device not supported by HPIA. Deferring to Windows Update."
        exit 0
    }
} catch {}

$RegValueName = "LastDriverUpdate"
$MaxDaysOld = 14

try {
    if (Test-Path -Path $RegKey) {
        $LastRunStr = Get-ItemPropertyValue -Path $RegKey -Name $RegValueName -ErrorAction SilentlyContinue
        
        if ($LastRunStr) {
            $LastRunDate = [datetime]::Parse($LastRunStr)
            $Now = Get-Date
            if ($LastRunDate -gt $Now) {
                Write-Warning "LastDriverUpdate is in the future; remediation is required."
                exit 1
            }
            $DaysSinceRun = $Now - $LastRunDate
            
            if ($DaysSinceRun.TotalDays -lt $MaxDaysOld) {
                Write-Output "Compliant: HPIA driver update was run $($DaysSinceRun.ToString('dd')) days ago (Threshold: $MaxDaysOld days)."
                exit 0
            } else {
                $LastAttemptStr = Get-ItemPropertyValue -Path $RegKey -Name "LastUpdateAttempt" -ErrorAction SilentlyContinue
                if ($LastAttemptStr) {
                    $LastAttemptDate = [datetime]::Parse($LastAttemptStr)
                    if ($LastAttemptDate -gt $LastRunDate -and $LastAttemptDate -le $Now -and ($Now - $LastAttemptDate).TotalDays -le $MaxDaysOld) {
                        Write-Warning "Non-Compliant: HPIA driver update was run $($DaysSinceRun.ToString('dd')) days ago. A recent attempt on $($LastAttemptDate.ToString('yyyy-MM-dd')) failed."
                        exit 1
                    }
                }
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
