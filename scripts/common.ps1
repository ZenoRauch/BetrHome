# Shared helpers for install.ps1, update.ps1 and add-module.ps1.
# Works with Windows PowerShell 5.1 and PowerShell 7. Keep this file ASCII only,
# because Windows PowerShell 5.1 misreads UTF-8 files without a BOM.

Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Stop'
# Exit codes are checked in Invoke-Native, the same way in both PowerShell versions.
$PSNativeCommandUseErrorActionPreference = $false

$RepoRoot = Split-Path -Parent $PSScriptRoot
$EnvFile = Join-Path $RepoRoot '.env'
$FrappeDockerDir = Join-Path $RepoRoot '.frappe_docker'
$AppsDir = Join-Path $RepoRoot 'apps'
$BackupsDir = Join-Path $RepoRoot 'backups'

$ProjectName = 'betrhome'
$FrappeBranch = 'version-16'
$BaseImage = 'betrhome-base'    # Frappe only
$AppImage = 'betrhome'          # Frappe plus the modules in apps/
$SitesPath = '/home/frappe/frappe-bench/sites'
# Everything that uses the site. The database and Redis keep running during a deployment.
$AppServices = @('frontend', 'websocket', 'backend', 'queue-short', 'queue-long', 'scheduler')

function Write-Step([string]$Text) {
    Write-Host ''
    Write-Host "==> $Text" -ForegroundColor Cyan
}

# Runs a program, shows its output and stops the script if it fails.
function Invoke-Native([string]$Command, [string[]]$Arguments) {
    & $Command @Arguments | Out-Host
    if ($LASTEXITCODE -ne 0) {
        # Without the arguments, because they can contain passwords.
        throw "$Command $($Arguments[0]) failed with exit code $LASTEXITCODE. The output above has the details."
    }
}

function Assert-Prerequisites {
    foreach ($tool in 'git', 'docker') {
        if (-not (Get-Command $tool -ErrorAction SilentlyContinue)) {
            throw "'$tool' was not found. Install it, open a new terminal and try again."
        }
    }
    $osType = & docker info --format '{{.OSType}}'
    if ($LASTEXITCODE -ne 0) {
        throw 'Docker is not running. Start Docker Desktop, wait until it is ready and try again.'
    }
    if ($osType -ne 'linux') {
        throw 'Docker Desktop is set to Windows containers. Switch it to Linux containers and try again.'
    }
    Invoke-Native docker @('compose', 'version')
}

function Get-Settings {
    $settings = [ordered]@{}
    if (Test-Path $EnvFile) {
        foreach ($line in [IO.File]::ReadAllLines($EnvFile)) {
            if ($line -match '^\s*([A-Za-z_][A-Za-z0-9_]*)=(.*)$') { $settings[$Matches[1]] = $Matches[2].Trim() }
        }
    }
    return $settings
}

function Set-Setting([string]$Name, [string]$Value) {
    $lines = [IO.File]::ReadAllLines($EnvFile)
    $found = $false
    $lines = @($lines | ForEach-Object {
            if ($_ -match "^\s*$Name=") { $found = $true; "$Name=$Value" } else { $_ }
        })
    if (-not $found) { $lines += "$Name=$Value" }
    Write-TextFile $EnvFile $lines
}

function Write-TextFile([string]$Path, [string[]]$Lines) {
    # No BOM: Docker Compose would read it as part of the first setting's name.
    [IO.File]::WriteAllText($Path, (($Lines -join "`n") + "`n"), (New-Object Text.UTF8Encoding $false))
}

function New-Password {
    $bytes = New-Object byte[] 16
    $generator = [Security.Cryptography.RandomNumberGenerator]::Create()
    $generator.GetBytes($bytes)
    $generator.Dispose()
    return ([BitConverter]::ToString($bytes) -replace '-', '').ToLowerInvariant()
}

function New-Stamp { return (Get-Date).ToString('yyyyMMdd-HHmmss') }

function Assert-Installed {
    $settings = Get-Settings
    if (-not $settings['CUSTOM_TAG']) { throw 'BetrHome is not installed yet. Run scripts\install.ps1 first.' }
}

# Checks out the version of Frappe's Docker setup that docker/frappe_docker.version names.
function Sync-FrappeDocker {
    $version = [IO.File]::ReadAllText((Join-Path $RepoRoot 'docker/frappe_docker.version')).Trim()
    if (-not (Test-Path (Join-Path $FrappeDockerDir '.git'))) {
        Invoke-Native git @('init', '--quiet', $FrappeDockerDir)
        Invoke-Native git @('-C', $FrappeDockerDir, 'config', 'core.autocrlf', 'false')
        Invoke-Native git @('-C', $FrappeDockerDir, 'remote', 'add', 'origin', 'https://github.com/frappe/frappe_docker')
    }
    & git -C $FrappeDockerDir rev-parse --quiet --verify "refs/tags/$version" | Out-Null
    if ($LASTEXITCODE -ne 0) {
        Invoke-Native git @('-C', $FrappeDockerDir, 'fetch', '--quiet', '--depth', '1', 'origin', "refs/tags/${version}:refs/tags/$version")
    }
    Invoke-Native git @('-C', $FrappeDockerDir, 'checkout', '--quiet', '--detach', "refs/tags/$version")
}

function Build-BaseImage([string]$Tag) {
    Write-Step "Building Frappe ($FrappeBranch). This can take 10 minutes or more"
    # --pull and --no-cache make sure that the newest version-16 is fetched.
    Invoke-Native docker @(
        'build', '--pull', '--no-cache',
        '--build-arg', "FRAPPE_BRANCH=$FrappeBranch",
        '--tag', "${BaseImage}:$Tag",
        '--file', (Join-Path $FrappeDockerDir 'images/layered/Containerfile'),
        $FrappeDockerDir)
}

function Build-AppImage([string]$BaseTag, [string]$Tag) {
    Write-Step 'Adding the modules in apps/ to the image'
    Invoke-Native docker @(
        'build',
        '--build-arg', "BASE_IMAGE=${BaseImage}:$BaseTag",
        '--tag', "${AppImage}:$Tag",
        '--file', (Join-Path $RepoRoot 'docker/Containerfile'),
        $AppsDir)
}

function Get-ComposeArguments([string[]]$Arguments) {
    $files = @('compose.yaml', 'overrides/compose.mariadb.yaml', 'overrides/compose.redis.yaml', 'overrides/compose.noproxy.yaml')
    $all = @('compose', '--project-name', $ProjectName, '--env-file', $EnvFile)
    foreach ($file in $files) { $all += @('--file', (Join-Path $FrappeDockerDir $file)) }
    return $all + $Arguments
}

function Invoke-Compose([string[]]$Arguments) {
    Invoke-Native docker (Get-ComposeArguments $Arguments)
}

# Runs a command in a one-off container of the image that .env selects.
function Invoke-InBench([string[]]$Arguments) {
    Invoke-Compose (@('run', '--rm', '-T', 'backend') + $Arguments)
}

function Start-BetrHome {
    Invoke-Compose @('up', '--detach', '--remove-orphans')
}

function Wait-BetrHome {
    $settings = Get-Settings
    $port = ($settings['HTTP_PUBLISH_PORT'] -split ':')[-1]
    $deadline = (Get-Date).AddMinutes(3)
    while ((Get-Date) -lt $deadline) {
        try {
            $response = Invoke-WebRequest -Uri "http://127.0.0.1:$port/api/method/ping" -UseBasicParsing -TimeoutSec 10
            if ($response.StatusCode -eq 200) { return "http://localhost:$port" }
        }
        catch { Start-Sleep -Seconds 2 }
    }
    throw "BetrHome started but does not answer on port $port. Check the logs in Docker Desktop."
}

function Get-InstalledApps {
    $site = (Get-Settings)['SITE_NAME']
    $arguments = Get-ComposeArguments @('run', '--rm', '-T', 'backend', 'bench', '--site', $site, 'list-apps')
    $lines = & docker @arguments
    if ($LASTEXITCODE -ne 0) { throw "Could not read the installed apps of $site. See the output above." }
    return @($lines | ForEach-Object { ($_ -split '\s+')[0] } | Where-Object { $_ })
}

function Backup-Site([string]$Stamp) {
    $settings = Get-Settings
    # Not in the site's own private/backups, because bench fails on subfolders there.
    # Only the latest backup stays in the Docker volume, for going back.
    $inside = "$SitesPath/.betrhome-backup"
    Invoke-InBench @('rm', '-rf', $inside)
    Invoke-InBench @('bench', '--site', $settings['SITE_NAME'], 'backup', '--with-files', '--backup-path', $inside)

    # Every backup is also copied out of Docker, so that it survives a lost Docker volume.
    $target = Join-Path $BackupsDir $Stamp
    New-Item -ItemType Directory -Force -Path $target | Out-Null
    $container = "betrhome-backup-$Stamp"
    Invoke-Native docker @('create', '--name', $container, '--volume', "${ProjectName}_sites:$SitesPath", "${AppImage}:$($settings['CUSTOM_TAG'])")
    try { Invoke-Native docker @('cp', "${container}:$inside/.", $target) }
    finally { & docker rm --volumes $container | Out-Null }
    return $inside
}

# Switches the site to a new image: stop, back up, migrate, start. If a step fails,
# the previous image and the backup are put back.
function Publish-Image([string]$Tag, [string]$BaseTag, [string]$InstallApp) {
    $settings = Get-Settings
    $site = $settings['SITE_NAME']
    $backup = $null

    Write-Step 'Stopping BetrHome and backing up the site'
    try {
        Invoke-Compose (@('stop') + $AppServices)
        $backup = Backup-Site $Tag

        Write-Step 'Migrating the site'
        Set-Setting 'CUSTOM_TAG' $Tag
        # Refreshes the list of available apps for the new image.
        Invoke-Compose @('run', '--rm', '-T', 'configurator')
        if ($InstallApp) { Invoke-InBench @('bench', '--site', $site, 'install-app', $InstallApp) }
        Invoke-InBench @('bench', '--site', $site, 'migrate')
        Start-BetrHome
        $url = Wait-BetrHome
    }
    catch {
        $reason = $_
        Write-Host ''
        Write-Host "Something went wrong: $reason" -ForegroundColor Red
        Write-Step 'Going back to the previous version'
        Set-Setting 'CUSTOM_TAG' $settings['CUSTOM_TAG']
        try {
            if ($backup) {
                Invoke-Compose (@('stop') + $AppServices)
                Invoke-Compose @('run', '--rm', '-T', 'configurator')
                Restore-Site $backup
            }
            Start-BetrHome
            Wait-BetrHome | Out-Null
        }
        catch {
            throw "The change failed ($reason) and going back failed too ($_). Your data is safe in the folder backups\$Tag."
        }
        & docker image rm "${AppImage}:$Tag" | Out-Null
        if ($BaseTag -ne $settings['BASE_TAG']) { & docker image rm "${BaseImage}:$BaseTag" | Out-Null }
        throw "The change failed and BetrHome is back on the previous version. Reason: $reason"
    }

    Set-Setting 'BASE_TAG' $BaseTag
    Remove-OldImages $AppImage $Tag $settings['CUSTOM_TAG']
    Remove-OldImages $BaseImage $BaseTag $settings['BASE_TAG']
    return $url
}

function Restore-Site([string]$Backup) {
    $settings = Get-Settings
    $site = $settings['SITE_NAME']
    # The shell inside the container finds the file names, which bench creates itself.
    $script = 'set -e; cd "$1"; db=$(ls "$PWD"/*-database.sql.gz); pub=$(ls "$PWD"/*-files.tar | grep -v private-files); priv=$(ls "$PWD"/*-private-files.tar); ' +
        'cd /home/frappe/frappe-bench; bench --site "$2" restore "$db" --with-public-files "$pub" --with-private-files "$priv" --db-root-password "$3" --force'
    Invoke-InBench @('bash', '-c', $script, 'restore', $Backup, $site, $settings['DB_PASSWORD'])
}

# Each image takes several GB, so keep only the current one and the one before it.
function Remove-OldImages([string]$Image, [string]$Current, [string]$Previous) {
    foreach ($tag in @(& docker image ls $Image --format '{{.Tag}}')) {
        if ($tag -match '^\d{8}-\d{6}$' -and $tag -ne $Current -and $tag -ne $Previous) {
            & docker image rm "${Image}:$tag" | Out-Null
        }
    }
}
