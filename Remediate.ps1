<#
.SYNOPSIS
    Remediation script for HP Driver Updates via HPIA.
.DESCRIPTION
    Leverages HP Image Assistant to download and install the latest available drivers.
    Records the successful update time in the registry for the Detection script.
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
    Write-Output "This is a $Manufacturer device, not an HP. Aborting remediation safely."
    exit 0
}

$SwSetupDir = "C:\SWSetup"
$HpiaExe = Get-ChildItem -Path $SwSetupDir -Filter "HPImageAssistant.exe" -Recurse -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 1 -ExpandProperty FullName

$DownloadDir = Join-Path -Path $SwSetupDir -ChildPath "Downloads"
$LogDir = Join-Path -Path $env:ProgramData -ChildPath "HP\HPIA\Logs"

$RegKey = "HKLM:\SOFTWARE\IT_Config\HPIA"
$RegValueName = "LastDriverUpdate"

# Function to record success
function Set-SuccessStamp {
    if (-not (Test-Path -Path $RegKey)) {
        New-Item -Path $RegKey -Force | Out-Null
    }
    
    $CurrentDate = (Get-Date).ToString("yyyy-MM-ddTHH:mm:ss")
    Set-ItemProperty -Path $RegKey -Name $RegValueName -Value $CurrentDate -Force
    Set-ItemProperty -Path $RegKey -Name "LastUpdateAttempt" -Value $CurrentDate -Force
    Write-Output "Successfully recorded the run timestamp in the registry."
}

function Set-AttemptStamp {
    [CmdletBinding(SupportsShouldProcess)]
    param()

    if (-not $PSCmdlet.ShouldProcess($RegKey, "Write LastUpdateAttempt")) {
        return
    }

    if (-not (Test-Path -Path $RegKey)) {
        New-Item -Path $RegKey -Force | Out-Null
    }
    
    $CurrentDate = (Get-Date).ToString("yyyy-MM-ddTHH:mm:ss")
    Set-ItemProperty -Path $RegKey -Name "LastUpdateAttempt" -Value $CurrentDate -Force
    Write-Output "Successfully recorded the attempt timestamp in the registry."
}

# Verify HPIA is installed
if (-not $HpiaExe -or -not (Test-Path -Path $HpiaExe)) {
    Write-Output "HP Image Assistant not found in $SwSetupDir. Attempting to download the latest version..."
    try {
        $Url = "https://ftp.ext.hp.com/pub/caps-softpaq/cmit/HPIA.html"
        $Response = Invoke-WebRequest -Uri $Url -UseBasicParsing
        $DownloadLink = $Response.Links | Where-Object { $_.href -match "hp-hpia-.*\.exe$" } | Select-Object -ExpandProperty href -First 1
        
        if (-not $DownloadLink) {
            Write-Error "Failed to find the HPIA download link on the page."
            exit 1
        }
        
        $InstallerPath = Join-Path -Path $env:TEMP -ChildPath "hpia_installer.exe"
        Write-Output "Downloading HPIA installer from $DownloadLink..."
        Invoke-WebRequest -Uri $DownloadLink -OutFile $InstallerPath
        
        $HpiaExtractDir = Join-Path -Path $SwSetupDir -ChildPath "HPIA"
        if (-not (Test-Path -Path $HpiaExtractDir)) {
            New-Item -ItemType Directory -Path $HpiaExtractDir -Force | Out-Null
        }
        
        Write-Output "Extracting HPIA..."
        $ExtractArgs = @("/s", "/e", "/f", $HpiaExtractDir)
        $ExtractProcess = Start-Process -FilePath $InstallerPath -ArgumentList $ExtractArgs -Wait -PassThru -NoNewWindow
        
        $HpiaExe = Join-Path -Path $HpiaExtractDir -ChildPath "HPImageAssistant.exe"
        if (-not (Test-Path -Path $HpiaExe)) {
            Write-Error "Failed to extract HP Image Assistant to $HpiaExe."
            exit 1
        }
        
        Remove-Item -Path $InstallerPath -Force -ErrorAction SilentlyContinue
    } catch {
        Write-Error "An error occurred while downloading and extracting HPIA: $_"
        exit 1
    }
}

if (-not (Test-Path -Path $DownloadDir)) { New-Item -ItemType Directory -Path $DownloadDir -Force | Out-Null }
if (-not (Test-Path -Path $LogDir)) { New-Item -ItemType Directory -Path $LogDir -Force | Out-Null }

Write-Output "Starting HP Image Assistant..."
$HpiaArgsStr = "/Operation:Analyze /Category:Drivers /Action:Install /Silent /SoftpaqDownloadFolder:`"$DownloadDir`" /ReportFolder:`"$LogDir`""

try {
    Write-Host "=======================================================" -ForegroundColor Cyan
    Write-Host " HP Image Assistant is now analyzing and installing..." -ForegroundColor Cyan
    Write-Host " This process typically takes 5-10 minutes." -ForegroundColor Yellow
    Write-Host " Your screen may flicker if graphics drivers are updated." -ForegroundColor Yellow
    Write-Host "=======================================================" -ForegroundColor Cyan
    Write-Host "Running in background, please wait..." -NoNewline

    $Process = Start-Process -FilePath $HpiaExe -ArgumentList $HpiaArgsStr -PassThru -NoNewWindow
    
    try {
        $Process | Wait-Process -Timeout 7200 -ErrorAction Stop
    } catch {
        if (-not $Process.HasExited) {
            Write-Warning "HPIA exceeded the 2-hour timeout. Forcing process to stop."
            $Process | Stop-Process -Force
            Set-AttemptStamp
            exit 1
        }
    }
    
    Write-Host "`nDone!" -ForegroundColor Green
    $ExitCode = $Process.ExitCode
    Write-Output "HPIA completed with exit code: $ExitCode"
    
    if ($ExitCode -eq 3010) {
        Write-Output "Updates installed. Reboot required."
        Set-SuccessStamp
        exit 3010
    } elseif ($ExitCode -eq 0) {
        Write-Output "Updates installed successfully."
        Set-SuccessStamp
        exit 0
    } elseif ($ExitCode -eq 256) {
        Write-Output "System is already up-to-date. No missing drivers found."
        Set-SuccessStamp
        exit 0
    } elseif ($ExitCode -eq 3011) {
        Write-Output "Updates installed, but some SoftPaqs were skipped because they cannot be installed silently."
        Set-SuccessStamp
        exit 0
    } elseif ($ExitCode -eq 16386) {
        $msg = "Driver installation could not be completed automatically. This device is running an operating system that is not officially supported for automated updates. Please download and install the drivers manually from the manufacturer's website."
        Write-Warning "HPIA failed with exit code 16386 (OS unsupported). Showing popup to user."
        try {
            $wshell = New-Object -ComObject Wscript.Shell
            $wshell.Popup($msg, 0, "HP Driver Update Warning", 48) | Out-Null
        } catch {
            Write-Warning "Failed to show popup message."
        }
        
        if (-not (Test-Path -Path $RegKey)) {
            New-Item -Path $RegKey -Force | Out-Null
        }
        Set-ItemProperty -Path $RegKey -Name "DeviceSupported" -Value 0 -Force
        
        Set-AttemptStamp
        exit 0
    } else {
        Write-Warning "HPIA finished with unexpected exit code: $ExitCode"
        Set-AttemptStamp
        exit $ExitCode
    }
} catch {
    Write-Error "Failed to execute HPIA: $_"
    exit 1
}
