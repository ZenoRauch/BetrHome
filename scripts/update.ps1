<#
.SYNOPSIS
    Updates Frappe to the newest release of its current major version.
.DESCRIPTION
    Builds a new image while BetrHome keeps running, then stops it, backs up the site
    to backups\, migrates it and starts it again. If the migration fails, the previous
    version and the backup are put back.
#>
[CmdletBinding()]
param()

. (Join-Path $PSScriptRoot 'common.ps1')

Assert-Prerequisites
Assert-Installed

Write-Step "Fetching Frappe's Docker setup"
Sync-FrappeDocker

$stamp = New-Stamp
Build-BaseImage $stamp
Build-AppImage $stamp $stamp

$url = Publish-Image -Tag $stamp -BaseTag $stamp
Write-Host ''
Write-Host "Update finished. BetrHome is running at $url" -ForegroundColor Green
Invoke-InBench @('bench', '--site', (Get-Settings)['SITE_NAME'], 'list-apps')
