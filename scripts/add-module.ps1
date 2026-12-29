<#
.SYNOPSIS
    Adds a BetrHome module (a Frappe app in apps\) to the site, or deploys changes to it.
.DESCRIPTION
    Rebuilds the image with all modules in apps\, backs up the site, installs the module
    if it is new and migrates the site. Run it again after you change a module.
.PARAMETER Name
    Folder name of the module, in lower case with underscores, such as wine_cellar.
.PARAMETER New
    Creates an empty module in apps\ first.
.PARAMETER Title
    Display name for a new module. Made from the name when you leave it out.
.EXAMPLE
    .\scripts\add-module.ps1 wine_cellar -New
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true, Position = 0)][string]$Name,
    [switch]$New,
    [string]$Title
)

. (Join-Path $PSScriptRoot 'common.ps1')

if ($Name -cnotmatch '^[a-z][a-z0-9_]*$' -or $Name -eq 'frappe') {
    throw "'$Name' is not a valid module name. Use lower case letters, digits and underscores, such as wine_cellar."
}

Assert-Prerequisites
Assert-Installed
Sync-FrappeDocker

$settings = Get-Settings
$moduleDir = Join-Path $AppsDir $Name

if ($New) {
    if (Test-Path $moduleDir) { throw "apps\$Name already exists. Leave out -New to add it." }
    if (-not $Title) { $Title = (Get-Culture).TextInfo.ToTitleCase($Name.Replace('_', ' ')) }

    Write-Step "Creating the module $Title in apps\$Name"
    $container = "betrhome-new-module-$(New-Stamp)"
    Invoke-Native docker @(
        'create', '--name', $container, '--entrypoint', '/home/frappe/frappe-bench/env/bin/python',
        '--workdir', $SitesPath, "${BaseImage}:$($settings['BASE_TAG'])",
        '/tmp/new_module.py', $Name, $Title, '/tmp')
    try {
        Invoke-Native docker @('cp', (Join-Path $RepoRoot 'docker/new_module.py'), "${container}:/tmp/new_module.py")
        Invoke-Native docker @('start', '--attach', $container)
        Invoke-Native docker @('cp', "${container}:/tmp/$Name", $AppsDir)
    }
    finally { & docker rm --volumes $container | Out-Null }
}
elseif (-not (Test-Path (Join-Path $moduleDir 'pyproject.toml'))) {
    throw "There is no module in apps\$Name. Add -New to create an empty one."
}

$installed = Get-InstalledApps
$stamp = New-Stamp
Build-AppImage $settings['BASE_TAG'] $stamp

$arguments = @{ Tag = $stamp; BaseTag = $settings['BASE_TAG'] }
if ($installed -notcontains $Name) { $arguments['InstallApp'] = $Name }
$url = Publish-Image @arguments

Write-Host ''
Write-Host "The module $Name is live at $url" -ForegroundColor Green
