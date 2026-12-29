<#
.SYNOPSIS
    Installs BetrHome: builds the Frappe image, starts the containers and creates the site.
.DESCRIPTION
    Safe to run again. Existing settings, images and data are kept.
.PARAMETER Port
    Port on this computer. Only used for the first installation.
#>
[CmdletBinding()]
param([ValidateRange(1, 65535)][int]$Port = 8080)

. (Join-Path $PSScriptRoot 'common.ps1')

Assert-Prerequisites

$settings = Get-Settings
if ($settings.Count -eq 0) {
    # Not "volume inspect" with 2>$null: Windows PowerShell 5.1 stops the script on redirected errors.
    $volumes = @(& docker volume ls --quiet)
    if ($LASTEXITCODE -ne 0) { throw 'Could not list the Docker volumes. See the output above.' }
    if ($volumes -contains "${ProjectName}_db-data") {
        throw "There is already a BetrHome database in Docker, but its settings file .env is missing. Restore .env first, because it holds the database password."
    }
    Write-Step 'Writing the settings to .env'
    Write-TextFile $EnvFile @(
        '# BetrHome settings for this computer. Contains passwords, so it stays out of Git.',
        'SITE_NAME=betrhome.localhost',
        'FRAPPE_SITE_NAME_HEADER=betrhome.localhost',
        '# 127.0.0.1 means that only this computer can open BetrHome.',
        '# Remove "127.0.0.1:" to open it from other devices in your home network.',
        "HTTP_PUBLISH_PORT=127.0.0.1:$Port",
        "DB_PASSWORD=$(New-Password)",
        '# Password of the user Administrator when the site was created.',
        "ADMIN_PASSWORD=$(New-Password)",
        '# Managed by the scripts.',
        "CUSTOM_IMAGE=$AppImage",
        'PULL_POLICY=missing')
    $settings = Get-Settings
}

Write-Step "Fetching Frappe's Docker setup"
Sync-FrappeDocker

if (-not $settings['CUSTOM_TAG']) {
    $stamp = New-Stamp
    Build-BaseImage $stamp
    Build-AppImage $stamp $stamp
    Set-Setting 'BASE_TAG' $stamp
    Set-Setting 'CUSTOM_TAG' $stamp
    $settings = Get-Settings
}

Write-Step 'Starting the containers'
Start-BetrHome

$site = $settings['SITE_NAME']
if ($settings['SITE_CREATED'] -ne 'yes') {
    Write-Step "Creating the site $site"
    # --force replaces what an interrupted installation left behind.
    Invoke-InBench @(
        'bench', 'new-site', $site, '--force',
        '--mariadb-user-host-login-scope=%',
        '--db-root-password', $settings['DB_PASSWORD'],
        '--admin-password', $settings['ADMIN_PASSWORD'])
    Invoke-InBench @('bench', '--site', $site, 'enable-scheduler')
    Set-Setting 'SITE_CREATED' 'yes'
}

Write-Step 'Checking that BetrHome answers'
$url = Wait-BetrHome
Write-Host ''
Write-Host "BetrHome is running at $url" -ForegroundColor Green
Write-Host "User: Administrator. The password is ADMIN_PASSWORD in $EnvFile"
