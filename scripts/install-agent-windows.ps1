#Requires -RunAsAdministrator
<#
.SYNOPSIS
    Instala e configura o Wazuh Agent no Windows.

.DESCRIPTION
    Script de instalação automática do agente Wazuh 4.8.0 para Windows.
    Descarrega o MSI, instala, configura e inicia o serviço.

.PARAMETER ManagerIP
    IP do Wazuh Manager. Default: 192.168.1.68

.PARAMETER AgentName
    Nome do agente. Default: hostname do computador

.PARAMETER WazuhVersion
    Versão do Wazuh. Default: 4.8.0

.EXAMPLE
    .\install-agent-windows.ps1
    .\install-agent-windows.ps1 -ManagerIP "192.168.1.68" -AgentName "pc-contabilidade"
#>

param(
    [string]$ManagerIP = "192.168.1.68",
    [string]$AgentName = $env:COMPUTERNAME,
    [string]$WazuhVersion = "4.14.3"
)

$ErrorActionPreference = "Stop"

# --- Configuration ---
$MsiUrl = "https://packages.wazuh.com/4.x/windows/wazuh-agent-$WazuhVersion-1.msi"
$MsiPath = "$env:TEMP\wazuh-agent-$WazuhVersion.msi"
$OssecDir = "C:\Program Files (x86)\ossec-agent"

Write-Host ""
Write-Host "============================================" -ForegroundColor Cyan
Write-Host "  Wazuh Agent Installer - Windows" -ForegroundColor Cyan
Write-Host "============================================" -ForegroundColor Cyan
Write-Host ""
Write-Host "  Manager:  $ManagerIP"
Write-Host "  Agent:    $AgentName"
Write-Host "  Version:  $WazuhVersion"
Write-Host ""

# --- Step 1: Check if already installed ---
$service = Get-Service -Name "WazuhSvc" -ErrorAction SilentlyContinue
if ($service) {
    Write-Host "[!] Wazuh Agent already installed (status: $($service.Status))" -ForegroundColor Yellow
    $confirm = Read-Host "Reinstall? (y/N)"
    if ($confirm -ne "y") {
        Write-Host "Cancelled." -ForegroundColor Yellow
        exit 0
    }
    Write-Host "[*] Stopping existing service..." -ForegroundColor Yellow
    Stop-Service -Name "WazuhSvc" -Force -ErrorAction SilentlyContinue
    Start-Sleep -Seconds 2
}

# --- Step 2: Download MSI ---
Write-Host "[1/5] Downloading Wazuh Agent $WazuhVersion..." -ForegroundColor Green
if (Test-Path $MsiPath) {
    Write-Host "  -> Using cached MSI at $MsiPath"
} else {
    try {
        [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
        Invoke-WebRequest -Uri $MsiUrl -OutFile $MsiPath -UseBasicParsing
        Write-Host "  -> Downloaded to $MsiPath"
    } catch {
        Write-Host "[ERROR] Failed to download: $_" -ForegroundColor Red
        exit 1
    }
}

# --- Step 3: Install ---
Write-Host "[2/5] Installing Wazuh Agent..." -ForegroundColor Green
$msiArgs = @(
    "/i", $MsiPath,
    "/q",
    "WAZUH_MANAGER=$ManagerIP",
    "WAZUH_AGENT_NAME=$AgentName",
    "WAZUH_REGISTRATION_SERVER=$ManagerIP"
)

$process = Start-Process -FilePath "msiexec.exe" -ArgumentList $msiArgs -Wait -PassThru
if ($process.ExitCode -ne 0) {
    Write-Host "[ERROR] Installation failed with exit code $($process.ExitCode)" -ForegroundColor Red
    exit 1
}
Write-Host "  -> Installed successfully"

# --- Step 4: Verify config ---
Write-Host "[3/5] Verifying configuration..." -ForegroundColor Green
$ossecConf = "$OssecDir\ossec.conf"
if (Test-Path $ossecConf) {
    $content = Get-Content $ossecConf -Raw
    if ($content -match $ManagerIP) {
        Write-Host "  -> Manager IP configured correctly"
    } else {
        Write-Host "[WARN] Manager IP not found in config, fixing..." -ForegroundColor Yellow
        $content = $content -replace "<address>.*?</address>", "<address>$ManagerIP</address>"
        Set-Content -Path $ossecConf -Value $content
        Write-Host "  -> Fixed"
    }
} else {
    Write-Host "[ERROR] ossec.conf not found at $ossecConf" -ForegroundColor Red
    exit 1
}

# --- Step 5: Enable SCA policies ---
Write-Host "[4/5] Enabling SCA policies..." -ForegroundColor Green
$scaDir = "$OssecDir\ruleset\sca"
if (Test-Path $scaDir) {
    $enabled = 0
    Get-ChildItem "$scaDir\cis_win*.yml.disabled" | ForEach-Object {
        $newName = $_.FullName -replace "\.disabled$", ""
        Copy-Item $_.FullName $newName -Force
        Write-Host "  -> Enabled: $($_.Name -replace '\.disabled$', '')"
        $enabled++
    }
    if ($enabled -eq 0) {
        Write-Host "  -> SCA policies already enabled or none found for this OS"
    }
} else {
    Write-Host "  -> SCA directory not found, using defaults"
}

# --- Step 6: Start service ---
Write-Host "[5/5] Starting Wazuh Agent service..." -ForegroundColor Green
try {
    Start-Service -Name "WazuhSvc"
    Start-Sleep -Seconds 3
    $svc = Get-Service -Name "WazuhSvc"
    if ($svc.Status -eq "Running") {
        Write-Host "  -> Service running" -ForegroundColor Green
    } else {
        Write-Host "[WARN] Service status: $($svc.Status)" -ForegroundColor Yellow
    }
} catch {
    Write-Host "[ERROR] Failed to start service: $_" -ForegroundColor Red
    exit 1
}

# --- Summary ---
Write-Host ""
Write-Host "============================================" -ForegroundColor Green
Write-Host "  Installation Complete!" -ForegroundColor Green
Write-Host "============================================" -ForegroundColor Green
Write-Host ""
Write-Host "  Agent Name:    $AgentName"
Write-Host "  Manager:       $ManagerIP"
Write-Host "  Install Dir:   $OssecDir"
Write-Host "  Service:       WazuhSvc (Running)"
Write-Host "  Logs:          $OssecDir\ossec.log"
Write-Host ""
Write-Host "  The agent will appear in the Wazuh dashboard"
Write-Host "  and SCA Bot at http://${ManagerIP}:3000 within"
Write-Host "  a few minutes."
Write-Host ""

# --- Verify connection ---
Write-Host "Checking connection to manager..." -ForegroundColor Cyan
Start-Sleep -Seconds 5
$logFile = "$OssecDir\ossec.log"
if (Test-Path $logFile) {
    $recentLogs = Get-Content $logFile -Tail 20
    if ($recentLogs -match "Connected to the server") {
        Write-Host "  -> Connected to manager successfully!" -ForegroundColor Green
    } elseif ($recentLogs -match "Trying to connect") {
        Write-Host "  -> Connecting... check logs in a few seconds" -ForegroundColor Yellow
    } else {
        Write-Host "  -> Check logs at: $logFile" -ForegroundColor Yellow
    }
}
