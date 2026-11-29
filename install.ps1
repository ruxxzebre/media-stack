# Media stack installer for Windows. Open PowerShell and run:
#
#   irm https://raw.githubusercontent.com/ruxxzebre/media-stack/main/install.ps1 | iex
#
# Running the same line again updates the stack and keeps your settings, VPN file and library.

$MediaStackRepo = 'ruxxzebre/media-stack'
$MediaStackRef = 'main'

function Write-Step([string]$Text) { Write-Host "`n==> $Text" -ForegroundColor Cyan }
function Write-Problem([string]$Text) { Write-Host "`n$Text" -ForegroundColor Red }

function Write-Utf8File([string]$Path, [string]$Text) {
    # No byte-order mark: Docker Compose and gluetun read these files as plain UTF-8.
    [IO.File]::WriteAllText($Path, $Text, (New-Object Text.UTF8Encoding $false))
}

function ConvertTo-GluetunWireGuard([string]$Text) {
    <#
    Checks a Mullvad WireGuard file and returns it ready for gluetun: IPv4 only (IPv6 is blocked
    inside the VPN container, so its addresses are dropped) and no DNS line (gluetun resolves
    through the tunnel itself).
    #>
    $lines = $Text -split "`r?`n"
    $found = @{}
    $out = foreach ($line in $lines) {
        if ($line -match '^\s*(\w+)\s*=\s*(.+?)\s*$') {
            $name = $Matches[1]; $value = $Matches[2]
            $found[$name] = $value
            if ($name -eq 'DNS') { continue }
            if ($name -in 'Address', 'AllowedIPs') {
                $ipv4 = @($value -split '\s*,\s*' | Where-Object { $_ -notmatch ':' })
                if ($ipv4.Count -eq 0) { throw "The VPN file has no IPv4 $name." }
                "$name = $($ipv4 -join ',')"
                continue
            }
        }
        $line
    }
    foreach ($name in 'PrivateKey', 'Address', 'PublicKey', 'Endpoint') {
        if (-not $found.ContainsKey($name)) { throw "This is not a WireGuard file: it has no $name line." }
    }
    if ($found['PrivateKey'] -notmatch '^[A-Za-z0-9+/]{43}=$') { throw 'The PrivateKey in the VPN file is not a WireGuard key.' }
    ($out -join "`n").Trim() + "`n"
}

function Read-MullvadFile {
    while ($true) {
        $path = (Read-Host 'Drag your Mullvad WireGuard file (.conf or .zip) into this window, then press Enter').Trim().Trim('"', "'", '&', ' ')
        if (-not $path) { continue }
        if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { Write-Problem "No file at $path"; continue }
        try {
            if ($path -like '*.zip') {
                $unzipped = Join-Path ([IO.Path]::GetTempPath()) ('mullvad-' + [guid]::NewGuid())
                Expand-Archive -LiteralPath $path -DestinationPath $unzipped -ErrorAction Stop
                $confs = @(Get-ChildItem -LiteralPath $unzipped -Recurse -Filter *.conf)
                if ($confs.Count -eq 0) { throw 'The zip file has no .conf files in it.' }
                if ($confs.Count -gt 1) {
                    $want = Read-Host "The zip has $($confs.Count) servers. Type a country or city code (e.g. se, nl-ams), or press Enter for any"
                    $match = @($confs | Where-Object { $_.Name -like "*$want*" })
                    if ($match.Count -eq 0) { Write-Problem "No server matches '$want'."; continue }
                    $confs = $match
                }
                $conf = $confs | Get-Random
                Write-Host "Using server $($conf.BaseName)"
                $text = Get-Content -LiteralPath $conf.FullName -Raw
                Remove-Item -LiteralPath $unzipped -Recurse -Force
            } else {
                $text = Get-Content -LiteralPath $path -Raw
            }
            return ConvertTo-GluetunWireGuard $text
        } catch {
            Write-Problem $_.Exception.Message
        }
    }
}

function Read-EnvFile([string]$Path) {
    $values = [ordered]@{}
    if (Test-Path -LiteralPath $Path) {
        foreach ($line in Get-Content -LiteralPath $Path) {
            if ($line -match "^\s*([A-Z_]+)='?(.*?)'?\s*$") { $values[$Matches[1]] = $Matches[2] }
        }
    }
    $values
}

function Get-IanaTimeZone {
    $id = [TimeZoneInfo]::Local.Id
    $iana = $null
    $method = [TimeZoneInfo].GetMethod('TryConvertWindowsIdToIanaId', [Type[]]@([string], [string].MakeByRefType()))
    if ($method -and [TimeZoneInfo]::TryConvertWindowsIdToIanaId($id, [ref]$iana)) { return $iana }
    'Etc/UTC'
}

function Test-DockerRunning {
    $os = docker info --format '{{.OSType}}' 2>$null
    $LASTEXITCODE -eq 0 -and "$os".Trim() -eq 'linux'
}

function Initialize-Docker {
    if (-not (Get-Command docker -ErrorAction SilentlyContinue)) {
        Write-Step 'Docker Desktop is not installed. Installing it now (Windows will ask for permission).'
        if (-not (Get-Command winget -ErrorAction SilentlyContinue)) {
            Write-Problem 'winget is missing. Install Docker Desktop from https://www.docker.com/products/docker-desktop/ and run this installer again.'
            return $false
        }
        winget install -e --id Docker.DockerDesktop --accept-package-agreements --accept-source-agreements
        Write-Host "`nDocker Desktop is installed. Now:" -ForegroundColor Yellow
        Write-Host '  1. Restart the computer.'
        Write-Host '  2. Open Docker Desktop from the Start menu, accept its terms and wait until it says it is running.'
        Write-Host '  3. Run the same installer line again.'
        return $false
    }
    if (Test-DockerRunning) { return $true }
    $desktop = Join-Path $env:ProgramFiles 'Docker\Docker\Docker Desktop.exe'
    if (Test-Path -LiteralPath $desktop) {
        Write-Step 'Starting Docker Desktop'
        Start-Process -FilePath $desktop
    }
    $deadline = (Get-Date).AddMinutes(4)
    while ((Get-Date) -lt $deadline) {
        if (Test-DockerRunning) { return $true }
        Start-Sleep -Seconds 5
    }
    Write-Problem 'Docker Desktop is not running Linux containers. Open Docker Desktop, wait until it says it is running (and switch to Linux containers if it asks), then run the installer again.'
    $false
}

function Install-MediaStack {
    $root = Join-Path $env:USERPROFILE 'media-stack'
    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12

    Write-Step 'Checking Docker Desktop'
    if (-not (Initialize-Docker)) { return }

    Write-Step "Downloading the stack into $root"
    $zip = Join-Path ([IO.Path]::GetTempPath()) ('media-stack-' + [guid]::NewGuid() + '.zip')
    $unzipped = $zip -replace '\.zip$', ''
    try {
        $ProgressPreference = 'SilentlyContinue'
        Invoke-WebRequest -UseBasicParsing -Uri "https://github.com/$MediaStackRepo/archive/refs/heads/$MediaStackRef.zip" -OutFile $zip -ErrorAction Stop
        Expand-Archive -LiteralPath $zip -DestinationPath $unzipped -ErrorAction Stop
        $source = Get-ChildItem -LiteralPath $unzipped -Directory | Select-Object -First 1
        New-Item -ItemType Directory -Force -Path $root | Out-Null
        # Your .env and VPN file are not in the download, so copying over keeps them.
        Copy-Item -Path (Join-Path $source.FullName '*') -Destination $root -Recurse -Force -ErrorAction Stop
    } catch {
        Write-Problem "Download failed: $($_.Exception.Message)"
        return
    } finally {
        Remove-Item -LiteralPath $zip, $unzipped -Recurse -Force -ErrorAction SilentlyContinue
    }

    $envPath = Join-Path $root '.env'
    $settings = Read-EnvFile $envPath

    $wgDir = Join-Path $root 'gluetun\wireguard'
    $wgPath = Join-Path $wgDir 'wg0.conf'
    New-Item -ItemType Directory -Force -Path $wgDir | Out-Null
    if (Test-Path -LiteralPath $wgPath) {
        $answer = Read-Host 'A VPN file is already set up. Press Enter to keep it, or type N to use a new one'
        if ($answer -match '^[Nn]') { Write-Utf8File $wgPath (Read-MullvadFile) }
    } else {
        Write-Step 'VPN'
        Write-Utf8File $wgPath (Read-MullvadFile)
    }

    if (-not $settings['DATA_DIR']) {
        Write-Step 'Library folder'
        $drive = Get-PSDrive -PSProvider FileSystem | Where-Object { $_.Root -match '^[A-Z]:\\$' -and $_.Free } |
            Sort-Object Free -Descending | Select-Object -First 1
        $default = Join-Path $drive.Root 'Media'
        Write-Host ('Downloads and the movie and TV library go in one folder. {0} has the most free space ({1:N0} GB).' -f $drive.Root, ($drive.Free / 1GB))
        $chosen = (Read-Host "Folder [press Enter for $default]").Trim().Trim('"')
        if (-not $chosen) { $chosen = $default }
        $settings['DATA_DIR'] = $chosen -replace '\\', '/'
    }
    foreach ($sub in 'torrents', 'media\tv', 'media\movies') {
        New-Item -ItemType Directory -Force -Path (Join-Path ($settings['DATA_DIR'] -replace '/', '\') $sub) | Out-Null
    }

    if (-not $settings['JELLYFIN_PASSWORD']) {
        Write-Step 'Jellyfin (the player) login'
        do {
            $password = Read-Host 'Choose a password for the Jellyfin user "admin" (or press Enter to generate one)'
            if ($password -match "'") { Write-Problem 'Please choose a password without a single quote.' }
        } while ($password -match "'")
        if (-not $password) {
            $chars = 'abcdefghjkmnpqrstuvwxyzABCDEFGHJKLMNPQRSTUVWXYZ23456789'.ToCharArray()
            $password = -join (1..16 | ForEach-Object { $chars | Get-Random })
        }
        $settings['JELLYFIN_USER'] = 'admin'
        $settings['JELLYFIN_PASSWORD'] = $password
    }
    if (-not $settings['TZ']) { $settings['TZ'] = Get-IanaTimeZone }
    # Single quotes: Compose reads the values literally, so a $ in the password stays a $.
    Write-Utf8File $envPath ((($settings.GetEnumerator() | ForEach-Object { "$($_.Key)='$($_.Value)'" }) -join "`n") + "`n")

    Push-Location $root
    try {
        Write-Step 'Downloading the apps (the first time takes a few minutes)'
        docker compose pull
        if ($LASTEXITCODE -ne 0) { Write-Problem 'Downloading the apps failed. Check the internet connection and run the installer again.'; return }

        Write-Step 'Starting and setting up the apps'
        docker compose up -d --remove-orphans
        if ($LASTEXITCODE -ne 0) {
            Write-Problem 'Setup failed. The last lines from the apps:'
            docker compose ps -a
            docker compose logs --tail 25 gluetun configure
            Write-Host "`nSend this window's text to whoever gave you the installer."
            return
        }

        Write-Step 'Applying quality profiles'
        docker compose exec -T recyclarr recyclarr sync
        if ($LASTEXITCODE -ne 0) { Write-Problem 'Quality profiles were not applied this time; they retry daily.' }

        Write-Step 'Checking the VPN'
        $vpn = docker compose exec -T gluetun wget -qO- https://am.i.mullvad.net/connected 2>$null
        if ("$vpn" -match 'You are connected') { Write-Host "$vpn" -ForegroundColor Green }
        else { Write-Problem "Mullvad does not see this connection as its own: $vpn" }
    } finally {
        Pop-Location
    }

    Write-Host "`nDone. Open these in your browser:" -ForegroundColor Green
    Write-Host '  Jellyfin (watch)        http://localhost:8096   user admin, password in .env'
    Write-Host '  Sonarr (TV shows)       http://localhost:8989'
    Write-Host '  Radarr (movies)         http://localhost:7878'
    Write-Host '  Prowlarr (indexers)     http://localhost:9696'
    Write-Host '  qBittorrent (torrents)  http://localhost:8080'
    Write-Host "`nSettings: $envPath"
    Write-Host "Library:  $($settings['DATA_DIR'])"
    Write-Host "`nTo remove it later (the library is kept): irm https://raw.githubusercontent.com/$MediaStackRepo/$MediaStackRef/uninstall.ps1 | iex"
}

if ($env:MEDIA_STACK_NO_RUN -ne '1') { Install-MediaStack }
