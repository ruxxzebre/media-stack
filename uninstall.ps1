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

function Get-DataDir([string]$EnvPath, [string]$Root) {
    # The library folder from the install folder's .env, or $null when it cannot be read.
    if (-not (Test-Path -LiteralPath $EnvPath -PathType Leaf)) { return $null }
    foreach ($line in Get-Content -LiteralPath $EnvPath) {
        if ($line -match "^\s*DATA_DIR='?(.*?)'?\s*$" -and $Matches[1]) {
            return [IO.Path]::GetFullPath([IO.Path]::Combine($Root, $Matches[1]))
        }
    }
    $null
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
        $known = '.env', 'gluetun', 'configure', 'recyclarr', 'docker-compose.yml', 'install.ps1', 'uninstall.ps1',
            'README.md', 'tests', '.github', '.git', '.gitignore'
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

function Test-DockerRunning {
    $version = docker info --format '{{.ServerVersion}}'
    $LASTEXITCODE -eq 0 -and "$version".Trim()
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
    if ($dataDir) { Write-Host "Your library folder $dataDir is kept." -ForegroundColor Green }
    else { Write-Host 'Your library folder (the one you chose at install) is not touched.' -ForegroundColor Green }
    if ($env:MEDIA_STACK_YES -ne '1') {
        $answer = Read-Host 'Continue? [y/N]'
        if ($answer -notmatch '^[Yy]') { Write-Host 'Nothing was removed.'; return }
    }

    $problems = New-Object 'System.Collections.Generic.List[string]'

    if (Get-Command docker -ErrorAction SilentlyContinue) {
        Write-Step 'Removing the containers, volumes, network and images'
        if (-not (Test-DockerRunning)) {
            Write-Problem 'Docker is not running. Start Docker Desktop, wait until it says it is running, then run this again. Nothing was removed.'
            return
        }
        Remove-StackFromDocker $root $problems
    } else {
        Write-Host 'Docker is not installed, so there are no containers to remove.'
    }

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
