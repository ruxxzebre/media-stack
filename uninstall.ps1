# Media stack uninstaller for Windows. Open PowerShell and run:
#
#   irm https://raw.githubusercontent.com/ruxxzebre/media-stack/main/uninstall.ps1 | iex
#
# Removes the apps, their settings, the install folder and the VPN file. Your library folder (the
# DATA_DIR in .env: downloads, TV and movies) is never touched.
#
# Environment variables, for scripts and tests:
#   MEDIA_STACK_YES=1    do not ask before removing (Docker Desktop is still only removed if you say so)
#   MEDIA_STACK_ROOT     the install folder, instead of %USERPROFILE%\media-stack
#   MEDIA_STACK_NO_RUN=1 only define the functions (used by the tests)

$MediaStackProject = 'media-stack'

function Write-Utf8File([string]$Path, [string]$Text) {
    # No byte-order mark, as in install.ps1.
    [IO.File]::WriteAllText($Path, $Text, (New-Object Text.UTF8Encoding $false))
}

function Write-Step([string]$Text) { Write-Host "`n==> $Text" -ForegroundColor Cyan }
function Write-Problem([string]$Text) { Write-Host "`n$Text" -ForegroundColor Red }

function Get-UserFolder {
    if ($env:USERPROFILE) { $env:USERPROFILE } else { $HOME }
}

function Get-StackRoot {
    if ($env:MEDIA_STACK_ROOT) { return [IO.Path]::GetFullPath($env:MEDIA_STACK_ROOT) }
    $userFolder = Get-UserFolder
    if (-not $userFolder) { return $null }
    Join-Path $userFolder 'media-stack'
}

function Test-PathInside([string]$Path, [string]$Parent) {
    # True when $Path is $Parent or lies below it. Case-insensitive, so it errs towards "inside".
    $separator = [string][IO.Path]::DirectorySeparatorChar
    $child = [IO.Path]::GetFullPath($Path).TrimEnd('\', '/') + $separator
    $base = [IO.Path]::GetFullPath($Parent).TrimEnd('\', '/') + $separator
    $child.StartsWith($base, [StringComparison]::OrdinalIgnoreCase)
}

function Get-EnvValue([string]$EnvPath, [string]$Name) {
    # One setting from the install folder's .env, or $null when it is missing or empty.
    if (-not (Test-Path -LiteralPath $EnvPath -PathType Leaf)) { return $null }
    foreach ($line in Get-Content -LiteralPath $EnvPath) {
        if ($line -match "^\s*$Name='?(.*?)'?\s*$" -and $Matches[1]) { return $Matches[1] }
    }
    $null
}

function Get-DataDir([string]$EnvPath, [string]$Root) {
    # The library folder from the install folder's .env, or $null when it cannot be read.
    $value = Get-EnvValue $EnvPath 'DATA_DIR'
    if (-not $value) { return $null }
    [IO.Path]::GetFullPath([IO.Path]::Combine($Root, $value))
}

function Get-RootProblem([string]$Root) {
    # Why $Root must not be deleted, or $null when it is fine (including when it does not exist).
    $full = [IO.Path]::GetFullPath($Root)
    if ($full -eq [IO.Path]::GetPathRoot($full)) { return "$full is a drive root." }
    $userFolder = Get-UserFolder
    if ($userFolder -and (Test-PathInside $userFolder $full)) { return "$full is, or contains, your user folder." }
    if (Test-Path -LiteralPath $full) {
        $markers = '.env', 'docker-compose.yml', 'gluetun' | Where-Object { Test-Path -LiteralPath (Join-Path $full $_) }
        if (-not $markers) { return "$full does not look like a media-stack install (no .env, docker-compose.yml or gluetun in it)." }
    }
    $null
}

function Get-RemovalPlan([string]$Root, [string]$DataDir, [string[]]$Children) {
    <#
    What to delete in the install folder. Normally all of it. If the library folder was put inside
    it (or is it), the library must survive, so only the entries around it go.
    #>
    if (-not $DataDir -or -not (Test-PathInside $DataDir $Root)) {
        return [pscustomobject]@{ WholeFolder = $true; Delete = @() }
    }
    if (Test-PathInside $Root $DataDir) {
        $known = '.env', 'gluetun', 'configure', 'recyclarr', 'caddy', 'https', 'panel', 'bin', 'docker-compose.yml', 'install.ps1',
            'uninstall.ps1', 'README.md', 'TESTING.md', 'LICENSE', 'renovate.json', '.commit', '.ref', 'tests', '.github', '.git', '.gitignore', '.gitattributes'
        $delete = @($Children | Where-Object { $_ -in $known })
    } else {
        $delete = @($Children | Where-Object { -not (Test-PathInside $DataDir (Join-Path $Root $_)) })
    }
    [pscustomobject]@{ WholeFolder = $false; Delete = $delete }
}

function Remove-LinkUnder([string]$Path, $Problems) {
    # Deletes symlinks and junctions below $Path without following them, so that a link into the
    # library cannot make the recursive delete reach the library.
    foreach ($item in @(Get-ChildItem -LiteralPath $Path -Force -ErrorAction SilentlyContinue)) {
        try {
            if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) {
                if ($item.PSIsContainer) { [IO.Directory]::Delete($item.FullName) } else { [IO.File]::Delete($item.FullName) }
            } elseif ($item.PSIsContainer) {
                Remove-LinkUnder $item.FullName $Problems
            }
        } catch {
            $Problems.Add("$($item.FullName): $($_.Exception.Message)")
        }
    }
}

function Remove-Tree([string]$Path, $Problems) {
    if (-not (Test-Path -LiteralPath $Path)) { return }
    try {
        $item = Get-Item -LiteralPath $Path -Force
        if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) {
            if ($item.PSIsContainer) { [IO.Directory]::Delete($item.FullName) } else { [IO.File]::Delete($item.FullName) }
            return
        }
        if ($item.PSIsContainer) { Remove-LinkUnder $Path $Problems }
        Remove-Item -LiteralPath $Path -Recurse -Force -ErrorAction Stop
    } catch {
        $Problems.Add("${Path}: $($_.Exception.Message)")
    }
}

function Get-DockerOsType {
    # 'linux' or 'windows' (the kind of containers Docker Desktop runs now), or '' when it is not running.
    $os = docker info --format '{{.OSType}}'
    if ($LASTEXITCODE -eq 0) { "$os".Trim() } else { '' }
}

function Initialize-DockerForRemoval {
    <#
    The stack is Linux containers. With Docker Desktop stopped, or switched to Windows containers,
    `compose down` would find nothing and the folder would go while the containers and volumes
    stay. So start it, or switch it back, and wait. Returns $true when it runs Linux containers.
    #>
    $os = Get-DockerOsType
    if (-not $os) {
        Write-Host 'Docker Desktop is not running. Starting it (this can take a few minutes)...'
        docker desktop start --timeout 300 | Out-Host
        $os = Get-DockerOsType
    }
    if ($os -eq 'windows') {
        Write-Host 'Docker Desktop is set to Windows containers; the stack is Linux containers. Switching to Linux containers...'
        docker desktop engine use linux | Out-Host
        $deadline = (Get-Date).AddMinutes(3)
        do {
            Start-Sleep -Seconds 3
            $os = Get-DockerOsType
        } while ($os -ne 'linux' -and (Get-Date) -lt $deadline)
    }
    $os -eq 'linux'
}

function Remove-StackByLabel($Problems) {
    # Whatever Compose labelled as this project and is still around: used when the compose file is
    # gone, and as a sweep after `compose down`.
    $filter = "label=com.docker.compose.project=$MediaStackProject"

    $containers = @(docker ps -aq --filter $filter)
    if ($LASTEXITCODE -ne 0) { $Problems.Add('Could not list the containers.'); return }
    $images = @()
    if ($containers.Count -gt 0) {
        # Compose does not label images, so read them off the containers before removing those.
        $images = @(docker inspect --format '{{.Image}}' $containers | Select-Object -Unique)
        docker rm -f -v $containers | Out-Host
        if ($LASTEXITCODE -ne 0) { $Problems.Add('Some containers could not be removed.') }
    }

    $networks = @(docker network ls -q --filter $filter)
    if ($LASTEXITCODE -eq 0 -and $networks.Count -gt 0) {
        docker network rm $networks | Out-Host
        if ($LASTEXITCODE -ne 0) { $Problems.Add('Some networks could not be removed.') }
    }

    $volumes = @(docker volume ls -q --filter $filter)
    if ($LASTEXITCODE -eq 0 -and $volumes.Count -gt 0) {
        docker volume rm $volumes | Out-Host
        if ($LASTEXITCODE -ne 0) { $Problems.Add('Some volumes (app settings) could not be removed.') }
    }

    if ($images.Count -gt 0) {
        docker image rm $images | Out-Host
        if ($LASTEXITCODE -ne 0) { $Problems.Add('Some images could not be removed (maybe something else uses them).') }
    }
}

function Remove-StackFromDocker([string]$Root, $Problems) {
    $compose = Join-Path $Root 'docker-compose.yml'
    if (Test-Path -LiteralPath $compose -PathType Leaf) {
        # Run in the folder with COMPOSE_FILE untouched: Compose then reads the same files, and
        # the same .env, that started the stack.
        Push-Location -LiteralPath $Root
        try {
            docker compose down -v --rmi all --remove-orphans | Out-Host
            if ($LASTEXITCODE -ne 0) { Write-Problem 'docker compose down did not finish. Removing what is left by its label.' }
        } finally {
            Pop-Location
        }
    }
    Remove-StackByLabel $Problems
}

# The HTTPS helpers below are copies of the ones in install.ps1 (this script has to run on its
# own under irm | iex); tests/uninstall.Tests.ps1 checks that they stay the same.

function Test-Windows { $env:OS -eq 'Windows_NT' }

function Get-HostsPath {
    if (-not (Test-Windows) -or -not $env:SystemRoot) { return $null }
    Join-Path $env:SystemRoot 'System32\drivers\etc\hosts'
}

function Set-HostsBlock {
    <#
    Returns the hosts file text with the media-stack block set to one 127.0.0.1 line per name, or
    taken out when there are no names. The block stays where it was; everything around it is kept.
    #>
    param([string]$Text, [string[]]$Names)
    $newline = if ($Text -match "`n" -and $Text -notmatch "`r`n") { "`n" } else { "`r`n" }
    $kept = New-Object 'System.Collections.Generic.List[string]'
    $held = New-Object 'System.Collections.Generic.List[string]'
    $at = -1
    $inBlock = $false
    foreach ($line in ($Text -split "`r?`n")) {
        if ($inBlock) {
            if ($line -match '^\s*# END media-stack\s*$') { $inBlock = $false; $held.Clear() } else { $held.Add($line) }
        } elseif ($line -match '^\s*# BEGIN media-stack(\s|:|$)') {
            $inBlock = $true
            if ($at -lt 0) { $at = $kept.Count }
        } else {
            $kept.Add($line)
        }
    }
    # A BEGIN line without an END: only that line was ours, so keep what follows it.
    if ($inBlock) { $kept.AddRange($held) }
    if ($at -lt 0) {
        if (-not $Names) { return $Text }
        if ($kept.Count -eq 0 -or $kept[$kept.Count - 1] -ne '') { $kept.Add('') }
        $at = $kept.Count - 1
    }
    $block = @()
    if ($Names) {
        $block = @('# BEGIN media-stack: install.ps1 adds these lines and uninstall.ps1 removes them') +
            @($Names | ForEach-Object { "127.0.0.1 $_" }) + @('# END media-stack')
    }
    $kept.InsertRange($at, [string[]]$block)
    $kept -join $newline
}

function Update-HostsFile {
    <#
    Puts the media-stack block into the hosts file, or takes it out when there are no names. Writing
    the hosts file needs administrator rights, so only this step runs elevated, and Windows asks
    first. Returns $true when the file ends up as wanted, $false when it was declined or failed.
    #>
    param([string[]]$Names)
    $path = Get-HostsPath
    if (-not $path) { return $false }
    $current = if (Test-Path -LiteralPath $path) { [IO.File]::ReadAllText($path) } else { '' }
    if ((Set-HostsBlock $current $Names) -ceq $current) { return $true }
    # The names are checked hostnames, so they are safe inside single quotes.
    $list = (@($Names) | ForEach-Object { "'$_'" }) -join ','
    $command = @(
        '$ErrorActionPreference = ''Stop'''
        "function Set-HostsBlock {${function:Set-HostsBlock}}"
        "`$path = '$($path -replace "'", "''")'"
        '$text = if (Test-Path -LiteralPath $path) { [IO.File]::ReadAllText($path) } else { '''' }'
        "[IO.File]::WriteAllText(`$path, (Set-HostsBlock `$text @($list)), (New-Object Text.UTF8Encoding `$false))"
    ) -join "`n"
    # A small script run with -File: an encoded command under RunAs looks like malware to antivirus.
    $script = Join-Path ([IO.Path]::GetTempPath()) ('media-stack-hosts-' + [guid]::NewGuid() + '.ps1')
    Write-Utf8File $script $command
    $shell = (Get-Process -Id $PID).Path
    try {
        Start-Process -FilePath $shell -Verb RunAs -Wait -WindowStyle Hidden -ErrorAction Stop -ArgumentList @(
            '-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass', '-File', "`"$script`"")
    } catch {
        Write-Problem "The hosts file was not changed: $($_.Exception.Message)"
        return $false
    } finally {
        Remove-Item -LiteralPath $script -Force -ErrorAction SilentlyContinue
    }
    $after = if (Test-Path -LiteralPath $path) { [IO.File]::ReadAllText($path) } else { '' }
    (Set-HostsBlock $after $Names) -ceq $after
}

function Get-PemCertificate {
    # The first certificate in a PEM file, or $null.
    param([string]$Path)
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return $null }
    $text = [IO.File]::ReadAllText($Path)
    if ($text -notmatch '-----BEGIN CERTIFICATE-----([A-Za-z0-9+/=\s]+)-----END CERTIFICATE-----') { return $null }
    $bytes = [Convert]::FromBase64String(($Matches[1] -replace '\s', ''))
    New-Object Security.Cryptography.X509Certificates.X509Certificate2 -ArgumentList (, $bytes)
}

function Open-UserRootStore {
    param([string]$Mode)
    $name = [Security.Cryptography.X509Certificates.StoreName]::Root
    $location = [Security.Cryptography.X509Certificates.StoreLocation]::CurrentUser
    $store = New-Object Security.Cryptography.X509Certificates.X509Store -ArgumentList $name, $location
    $store.Open($Mode)
    $store
}

function Test-TrustedCa {
    # Whether the certificate with this thumbprint is in this user's trusted root store.
    param([string]$Thumbprint)
    if (-not (Test-Windows) -or $Thumbprint -notmatch '^[0-9A-Fa-f]{40}$') { return $false }
    $store = Open-UserRootStore 'ReadOnly'
    try { $store.Certificates.Find('FindByThumbprint', $Thumbprint, $false).Count -gt 0 } finally { $store.Close() }
}

function Remove-TrustedCa {
    # Takes exactly this certificate out of this user's trusted root store; Windows asks first.
    # Returns $true when it is gone.
    param([string]$Thumbprint)
    if (-not (Test-TrustedCa $Thumbprint)) { return $true }
    Write-Host "Windows will ask whether to delete the certificate with thumbprint $Thumbprint from the root store. Click Yes." -ForegroundColor Yellow
    $store = Open-UserRootStore 'ReadWrite'
    try {
        foreach ($cert in @($store.Certificates.Find('FindByThumbprint', $Thumbprint, $false))) { $store.Remove($cert) }
    } catch {
        Write-Problem "The certificate was not removed: $($_.Exception.Message)"
    } finally {
        $store.Close()
    }
    -not (Test-TrustedCa $Thumbprint)
}

function Remove-HttpsSetup([string]$Root, $Problems) {
    # The optional HTTPS addresses: the hosts file lines (found by their markers) and the
    # certificate the installer trusted, by the exact thumbprint it recorded in .env.
    if (-not (Test-Windows)) { return }
    $thumbprint = Get-EnvValue (Join-Path $Root '.env') 'HTTPS_CA_THUMBPRINT'
    if (-not $thumbprint) {
        $ca = Get-PemCertificate (Join-Path $Root 'https\ca.pem')
        if ($ca) { $thumbprint = $ca.Thumbprint }
    }
    if ($thumbprint -and (Test-TrustedCa $thumbprint)) {
        Write-Step 'Removing the certificate the installer trusted'
        if (-not (Remove-TrustedCa $thumbprint)) { $Problems.Add("The certificate $thumbprint in Trusted Root Certification Authorities (certmgr.msc).") }
    }
    $hosts = Get-HostsPath
    if ($hosts -and (Test-Path -LiteralPath $hosts) -and (Get-Content -LiteralPath $hosts) -match '^\s*# BEGIN media-stack') {
        Write-Step 'Removing the media-stack lines from the hosts file'
        Write-Host 'Windows will ask for administrator rights for this step.' -ForegroundColor Yellow
        if (-not (Update-HostsFile @())) { $Problems.Add("The lines from '# BEGIN media-stack' to '# END media-stack' in $hosts.") }
    }
}

function Remove-MediaStackPanel([string]$Root) {
    # Stops the panel and removes its Run key, shortcuts, token and logs. Uses the panel's own
    # helper when the install folder still has it (loaded as text: the default execution policy
    # blocks dot-sourcing a downloaded file), else removes the same things directly.
    $common = Join-Path $Root 'panel\common.ps1'
    if (Test-Path -LiteralPath $common) {
        try {
            . ([scriptblock]::Create([IO.File]::ReadAllText($common)))
            Unregister-MediaStackPanel
            return
        } catch {
            Write-Host "The page's own clean-up failed ($($_.Exception.Message)); removing its files directly."
        }
    }
    Remove-ItemProperty -LiteralPath 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run' -Name 'MediaStackPanel' -ErrorAction SilentlyContinue
    foreach ($folder in [Environment]::GetFolderPath('Programs'), [Environment]::GetFolderPath('Desktop')) {
        if ($folder) { Remove-Item -LiteralPath (Join-Path $folder 'Media Stack.lnk') -Force -ErrorAction SilentlyContinue }
    }
    if ($env:LOCALAPPDATA) { Remove-Item -LiteralPath (Join-Path $env:LOCALAPPDATA 'media-stack') -Recurse -Force -ErrorAction SilentlyContinue }
}

function Remove-TempLeftover {
    # The installer unpacks into the temp folder and cleans up after itself, except when a
    # Mullvad zip was refused part-way, which leaves the unpacked files (with the key) behind.
    $guid = '[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}'
    $found = @(Get-ChildItem -LiteralPath ([IO.Path]::GetTempPath()) -Force -ErrorAction SilentlyContinue |
        Where-Object { $_.Name -match "^(mullvad|media-stack)-$guid(\.zip)?$" })
    foreach ($item in $found) {
        Remove-Item -LiteralPath $item.FullName -Recurse -Force -ErrorAction SilentlyContinue
    }
    if ($found.Count -gt 0) { Write-Host "Removed $($found.Count) leftover temporary item(s) from the installer." }
}

function Uninstall-DockerDesktop {
    if (-not (Get-Command winget -ErrorAction SilentlyContinue)) { return }
    winget list -e --id Docker.DockerDesktop --accept-source-agreements | Out-Null
    if ($LASTEXITCODE -ne 0) { return }
    Write-Host "`nDocker Desktop is installed." -ForegroundColor Yellow
    Write-Host 'The installer put it there if it was missing, but other apps, containers, images and volumes'
    Write-Host 'on this computer may use it, and uninstalling it deletes all of them, not just this stack.'
    $answer = Read-Host 'Uninstall Docker Desktop too? [y/N]'
    if ($answer -notmatch '^[Yy]') { Write-Host 'Docker Desktop was kept.'; return }
    winget uninstall -e --id Docker.DockerDesktop | Out-Host
    if ($LASTEXITCODE -ne 0) { Write-Problem 'Docker Desktop could not be uninstalled. Remove it in Settings > Apps.'; return }
    Write-Host 'Docker Desktop is uninstalled. Restart the computer to finish.'
}

function Uninstall-MediaStack {
    $root = Get-StackRoot
    if (-not $root) { Write-Problem 'Cannot find your user folder. Set MEDIA_STACK_ROOT to the install folder.'; return }
    $problem = Get-RootProblem $root
    if ($problem) { Write-Problem "Refusing to remove it: $problem"; return }

    $present = Test-Path -LiteralPath $root
    $dataDir = if ($present) { Get-DataDir (Join-Path $root '.env') $root } else { $null }
    $children = if ($present) { @(Get-ChildItem -LiteralPath $root -Force | ForEach-Object { $_.Name }) } else { @() }
    $plan = Get-RemovalPlan $root $dataDir $children

    Write-Host 'This removes the media stack:'
    Write-Host '  - its containers, networks, settings volumes and downloaded app images'
    if ($present) { Write-Host "  - the install folder $root (with the Jellyfin password and the VPN file)" }
    else { Write-Host "  (no install folder at $root; only Docker is cleaned up)" }
    Write-Host '  - if HTTPS was turned on: its lines in the hosts file and the certificate it trusted'
    Write-Host '    (Windows asks to confirm each of those)'
    if ($dataDir) { Write-Host "Your library folder $dataDir is kept." -ForegroundColor Green }
    else { Write-Host 'Your library folder (the one you chose at install) is not touched.' -ForegroundColor Green }
    if ($env:MEDIA_STACK_YES -ne '1') {
        $answer = Read-Host 'Continue? [y/N]'
        if ($answer -notmatch '^[Yy]') { Write-Host 'Nothing was removed.'; return }
    }

    $problems = New-Object 'System.Collections.Generic.List[string]'

    if (Get-Command docker -ErrorAction SilentlyContinue) {
        Write-Step 'Removing the containers, volumes, network and images'
        if (-not (Initialize-DockerForRemoval)) {
            Write-Problem 'Docker Desktop is not running Linux containers. Start it (switch to Linux containers if it is on Windows containers), wait until it says it is running, then run this again. Nothing was removed.'
            return
        }
        Remove-StackFromDocker $root $problems
    } else {
        Write-Host 'Docker is not installed, so there are no containers to remove.'
    }

    Remove-HttpsSetup $root $problems
    Write-Step 'Removing the Media Stack page (its autostart, shortcuts and logs)'
    Remove-MediaStackPanel $root

    if ($present) {
        Write-Step "Removing $root"
        # A folder cannot be deleted while this window is inside it.
        if (Test-PathInside (Get-Location).ProviderPath $root) { Set-Location -LiteralPath (Split-Path $root -Parent) }
        if ($plan.WholeFolder) {
            Remove-Tree $root $problems
        } else {
            Write-Host "Your library folder is inside it, so the folder stays and only the stack's files go."
            foreach ($name in $plan.Delete) { Remove-Tree (Join-Path $root $name) $problems }
        }
    }
    Remove-TempLeftover

    if ($env:MEDIA_STACK_YES -ne '1') { Uninstall-DockerDesktop }

    if ($problems.Count -gt 0) {
        Write-Problem 'These could not be removed:'
        foreach ($item in $problems) { Write-Host "  - $item" -ForegroundColor Red }
        Write-Host 'Fix that (close anything using them, make sure Docker Desktop is running) and run this again.'
    } else {
        Write-Host "`nThe media stack is removed." -ForegroundColor Green
    }
    if ($dataDir) { Write-Host "`nKept: your library folder $dataDir (downloads, TV and movies)." }
    else { Write-Host "`nKept: your library folder (downloads, TV and movies)." }
    Write-Host "`nTwo things only you can do:" -ForegroundColor Yellow
    Write-Host '  1. Revoke the device on your Mullvad account: https://mullvad.net/account -> WireGuard configuration -> remove the key.'
    Write-Host '  2. Delete the Mullvad .conf or .zip you downloaded (in Downloads, probably). It holds the same key.'
}

if ($env:MEDIA_STACK_NO_RUN -ne '1') { Uninstall-MediaStack }
