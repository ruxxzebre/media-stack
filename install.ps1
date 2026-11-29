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

function Format-EnvFile {
    # .env text for Compose: one KEY='value' per line. Single quotes make Compose read the value
    # literally, so a $ in the password stays a $; a value cannot hold a single quote itself.
    param($Settings)
    $lines = foreach ($entry in $Settings.GetEnumerator()) {
        if ("$($entry.Value)" -match "'") { throw "The setting $($entry.Key) contains a single quote, which .env cannot hold." }
        "$($entry.Key)='$($entry.Value)'"
    }
    (@($lines) -join "`n") + "`n"
}

# The apps behind Caddy: name, what for, the port inside the Caddy container, the .env setting for
# the port on this computer.
$StackApps = @(
    [pscustomobject]@{ Name = 'jellyfin'; Title = 'Jellyfin (watch)'; Port = 8096; Setting = 'JELLYFIN_PORT' }
    [pscustomobject]@{ Name = 'sonarr'; Title = 'Sonarr (TV shows)'; Port = 8989; Setting = 'SONARR_PORT' }
    [pscustomobject]@{ Name = 'radarr'; Title = 'Radarr (movies)'; Port = 7878; Setting = 'RADARR_PORT' }
    [pscustomobject]@{ Name = 'prowlarr'; Title = 'Prowlarr (indexers)'; Port = 9696; Setting = 'PROWLARR_PORT' }
    [pscustomobject]@{ Name = 'qbittorrent'; Title = 'qBittorrent (torrents)'; Port = 8080; Setting = 'QBITTORRENT_PORT' }
)

function Get-StackAddress {
    # The addresses to show for each app, Caddy's names first: https://<app>.<domain> when HTTPS is
    # on, http://<app>.localhost, then http://localhost:<port>.
    param($Settings)
    $httpPort = if ($Settings['HTTP_PORT']) { [int]$Settings['HTTP_PORT'] } else { 80 }
    $httpsPort = if ($Settings['HTTPS_PORT']) { [int]$Settings['HTTPS_PORT'] } else { 443 }
    foreach ($app in $StackApps) {
        $port = if ($Settings[$app.Setting]) { $Settings[$app.Setting] } else { $app.Port }
        $urls = @()
        if ($Settings['HTTPS_DOMAIN']) {
            $urls += "https://$($app.Name).$($Settings['HTTPS_DOMAIN'])" + $(if ($httpsPort -ne 443) { ":$httpsPort" })
        }
        $urls += "http://$($app.Name).localhost" + $(if ($httpPort -ne 80) { ":$httpPort" })
        $urls += "http://localhost:$port"
        [pscustomobject]@{ Name = $app.Name; Title = $app.Title; Urls = $urls }
    }
}

function ConvertFrom-ExcludedPortRange {
    # Port ranges Windows keeps for itself (Hyper-V and WSL take whole blocks), from the output of
    # `netsh int ipv4 show excludedportrange protocol=tcp`. Binding inside one fails as "access forbidden".
    param([string[]]$Lines)
    foreach ($line in $Lines) {
        if ($line -match '^\s*(\d+)\s+(\d+)') { [pscustomobject]@{ Start = [int]$Matches[1]; End = [int]$Matches[2] } }
    }
}

function Get-FreePort {
    # $Wanted, or the next port up that is neither in $Taken nor inside one of the $Excluded ranges.
    param([int]$Wanted, [int[]]$Taken, [object[]]$Excluded)
    for ($port = $Wanted; $port -le 65535; $port++) {
        if ($Taken -contains $port) { continue }
        if (@($Excluded | Where-Object { $port -ge $_.Start -and $port -le $_.End }).Count -gt 0) { continue }
        return $port
    }
    $Wanted
}

function Get-PortUse {
    # What already holds ports on this computer: the ports something listens on, and the reserved ranges.
    if ($env:OS -ne 'Windows_NT') { return [pscustomobject]@{ Taken = @(); Excluded = @() } }
    $listening = @(Get-NetTCPConnection -State Listen -ErrorAction SilentlyContinue | ForEach-Object { [int]$_.LocalPort })
    $reserved = @(ConvertFrom-ExcludedPortRange @(netsh int ipv4 show excludedportrange protocol=tcp))
    [pscustomobject]@{ Taken = $listening; Excluded = $reserved }
}

function Set-StackPort {
    <#
    Gives every host port without a setting in .env one: its usual number, or the next free one
    when another program has it. Ports already in .env are kept as they are: by then this stack
    holds them itself.
    #>
    param($Settings, $Use, [string[]]$Names)
    $assigned = @($Settings.Keys | Where-Object { $_ -match '_PORT$' } | ForEach-Object { [int]$Settings[$_] })
    foreach ($name in $Names) {
        if ($Settings[$name]) { continue }
        $app = $StackApps | Where-Object Setting -EQ $name
        $usual, $what = switch ($name) {
            'HTTP_PORT' { 80, 'the http://<app>.localhost addresses' }
            'HTTPS_PORT' { 443, 'the HTTPS addresses' }
            default { $app.Port, $app.Title }
        }
        $port = Get-FreePort $usual (@($Use.Taken) + $assigned) @($Use.Excluded)
        if ($port -ne $usual) { Write-Host "Port $usual is used by another program or reserved by Windows, so $what get port $port." -ForegroundColor Yellow }
        $Settings[$name] = "$port"
        $assigned += $port
    }
}

function ConvertTo-StackDomain([string]$Text) { $Text.Trim().TrimEnd('.').ToLowerInvariant() }

function Get-DomainProblem {
    # Why $Domain cannot be used for the HTTPS addresses, or $null when it can.
    param([string]$Domain)
    if (-not $Domain) { return 'Type a domain, such as mystuff.home.arpa.' }
    # The longest name is qbittorrent.<domain>, and a DNS name has at most 253 characters.
    if ($Domain.Length -gt 241) { return 'That domain is too long.' }
    $labels = $Domain.Split('.')
    if ($labels.Count -lt 2) { return 'Use a name with at least one dot in it, such as mystuff.home.arpa.' }
    foreach ($label in $labels) {
        if ($label -cnotmatch '^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?\z') {
            return "'$label' cannot be part of a domain: use letters, digits and hyphens, with no hyphen at either end."
        }
    }
    if ($labels[-1] -match '^[0-9]+$') { return 'That is an IP address. Type a name, such as mystuff.home.arpa.' }
    if ($labels[-1] -eq 'localhost') { return 'Names under localhost already work without this, such as http://sonarr.localhost.' }
    $null
}

function Get-StackHostName([string]$Domain) {
    foreach ($app in $StackApps) { "$($app.Name).$Domain" }
}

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
    $encoded = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($command))
    $shell = (Get-Process -Id $PID).Path
    try {
        Start-Process -FilePath $shell -Verb RunAs -Wait -WindowStyle Hidden -ArgumentList '-NoProfile', '-NonInteractive', '-EncodedCommand', $encoded -ErrorAction Stop
    } catch {
        Write-Problem "The hosts file was not changed: $($_.Exception.Message)"
        return $false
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

function Add-TrustedCa {
    # Puts the certificate into this user's trusted root store (Windows asks first). Only the
    # certificate: its private key no longer exists. Returns $true when it is trusted.
    param($Certificate)
    if (Test-TrustedCa $Certificate.Thumbprint) { return $true }
    Write-Host "`nWindows will now ask whether to install a certificate from `"$($Certificate.GetNameInfo('SimpleName', $false))`"." -ForegroundColor Yellow
    Write-Host "Check that the thumbprint it shows is $($Certificate.Thumbprint), then click Yes." -ForegroundColor Yellow
    Write-Host 'It can only vouch for names under your domain, and the key that signed it has already been destroyed.'
    $store = Open-UserRootStore 'ReadWrite'
    try {
        $store.Add($Certificate)
    } catch {
        Write-Problem "The certificate was not installed: $($_.Exception.Message)"
    } finally {
        $store.Close()
    }
    Test-TrustedCa $Certificate.Thumbprint
}

function Read-FilePath {
    param([string]$Prompt, [switch]$Required)
    while ($true) {
        $path = (Read-Host $Prompt).Trim().Trim('"', "'", '&', ' ')
        if (-not $path) {
            if ($Required) { continue }
            return ''
        }
        if (Test-Path -LiteralPath $path -PathType Leaf) { return $path }
        Write-Problem "No file at $path"
    }
}

function Read-HttpsChoice {
    <#
    Asks about the optional HTTPS addresses. Returns $null to keep things as they are, a choice with
    an empty Domain to turn HTTPS off, or the domain with where its certificate comes from.
    #>
    param($Settings)
    $current = $Settings['HTTPS_DOMAIN']
    Write-Step 'HTTPS on your own domain (optional)'
    if ($current) {
        Write-Host "HTTPS is on: https://sonarr.$current and the others."
        $prompt = 'Press Enter to keep it, type OFF to turn it off, or type a domain to set it up again'
    } else {
        Write-Host 'The apps open at http://sonarr.localhost and so on. They can also have HTTPS addresses on a'
        Write-Host 'domain you choose, such as https://sonarr.mystuff.home.arpa, in the browsers on this computer.'
        $prompt = 'Type a domain to turn that on, or press Enter to skip'
    }
    while ($true) {
        $answer = (Read-Host $prompt).Trim()
        if (-not $answer) { return $null }
        if ($current -and $answer -eq 'off') { return @{ Domain = '' } }
        $domain = ConvertTo-StackDomain $answer
        $problem = Get-DomainProblem $domain
        if (-not $problem) { break }
        Write-Problem $problem
    }
    Write-Host "`nThe installer can make a certificate for $domain that only this computer trusts (recommended),"
    Write-Host 'or use certificate files you have, such as fullchain.pem and privkey.pem from Let''s Encrypt.'
    $cert = Read-FilePath 'Press Enter to have one made, or drag your certificate file (PEM) here'
    if (-not $cert) { return @{ Domain = $domain; Certs = 'local' } }
    $key = Read-FilePath 'Now drag its private key file (PEM) here' -Required
    @{ Domain = $domain; Certs = 'own'; CertFile = $cert; KeyFile = $key }
}

function Invoke-Cert {
    # Runs caddy/certs.sh in its one-shot container. Returns $true when it succeeded.
    param([string[]]$Arguments)
    docker compose run --rm certs @Arguments | Out-Host
    $LASTEXITCODE -eq 0
}

function Write-HostsHelp([string[]]$Names) {
    Write-Host 'Without that, the names do not lead to this computer. To do it by hand: open Notepad as'
    Write-Host "administrator, open $(Get-HostsPath) and add these lines at the end:"
    foreach ($name in $Names) { Write-Host "  127.0.0.1 $name" }
    Write-Host 'Or run the installer again.'
}

function Remove-HttpsSetup {
    # Takes HTTPS out: the hosts lines, the trusted certificate, the certificate files and settings.
    param([string]$Dir, $Settings)
    if (-not (Update-HostsFile @())) {
        Write-Problem "The media-stack lines are still in the hosts file ($(Get-HostsPath)). Delete them by hand, from '# BEGIN media-stack' to '# END media-stack'."
    }
    if ($Settings['HTTPS_CA_THUMBPRINT'] -and -not (Remove-TrustedCa $Settings['HTTPS_CA_THUMBPRINT'])) {
        Write-Problem 'The certificate is still trusted. It can only vouch for names under the old domain and its key is destroyed, so it is harmless; to delete it, open certmgr.msc > Trusted Root Certification Authorities and look for media-stack.'
    }
    Remove-Item -Path (Join-Path $Dir '*') -Force -ErrorAction SilentlyContinue
    foreach ($name in 'HTTPS_DOMAIN', 'HTTPS_CERTS', 'HTTPS_CA_THUMBPRINT', 'HTTPS_PORT') { $Settings.Remove($name) }
}

function Update-HttpsSetup {
    <#
    Applies the HTTPS choice ($null: keep what .env says, renewing a certificate it made when it
    runs out within 30 days). Changes $Settings to match; Caddy has to restart afterwards.
    #>
    param([string]$Root, $Settings, $Choice, $Use)
    $dir = Join-Path $Root 'https'
    $oldDomain = $Settings['HTTPS_DOMAIN']
    $oldThumbprint = $Settings['HTTPS_CA_THUMBPRINT']
    if ($null -eq $Choice) {
        if (-not $oldDomain) { return }
        $Choice = @{ Domain = $oldDomain; Certs = $Settings['HTTPS_CERTS']; Keep = $true }
    }
    if (-not $Choice.Domain) {
        Write-Step 'Turning HTTPS off'
        Remove-HttpsSetup $dir $Settings
        return
    }
    $domain = $Choice.Domain
    Write-Step "HTTPS for $domain"

    if ($Choice.Certs -eq 'own') {
        if (-not $Choice.Keep) {
            Copy-Item -LiteralPath $Choice.CertFile -Destination (Join-Path $dir 'new-cert.pem') -Force
            Copy-Item -LiteralPath $Choice.KeyFile -Destination (Join-Path $dir 'new-key.pem') -Force
            if (-not (Invoke-Cert 'own', $domain)) { Write-Problem 'Those files cannot be used, so HTTPS was not changed.'; return }
        } elseif (-not (Invoke-Cert 'check', $domain, "$(21 * 86400)")) {
            Write-Problem "Your certificate for $domain needs replacing. Run the installer again, type $domain and drag in the new files."
        }
        if ($oldThumbprint) {
            # The certificate this installer made earlier is not needed any more.
            if (Remove-TrustedCa $oldThumbprint) { $Settings.Remove('HTTPS_CA_THUMBPRINT') }
        }
    } else {
        $renew = -not $Choice.Keep -or $oldDomain -ne $domain -or $Settings['HTTPS_CERTS'] -ne 'local' -or
            -not (Test-Path -LiteralPath (Join-Path $dir 'ca.pem')) -or -not (Invoke-Cert 'check', $domain, "$(30 * 86400)")
        if ($renew) {
            Write-Host 'Making a new certificate.'
            if (-not (Invoke-Cert 'local', $domain)) { Write-Problem 'The certificate could not be made, so HTTPS was not changed.'; return }
        }
        $ca = Get-PemCertificate (Join-Path $dir 'ca.pem')
        if (-not (Add-TrustedCa $ca)) {
            Write-Problem 'Browsers will warn about the HTTPS addresses until the certificate is trusted. Run the installer again to be asked again.'
        }
        if ($oldThumbprint -and $oldThumbprint -ne $ca.Thumbprint -and -not (Remove-TrustedCa $oldThumbprint)) {
            Write-Problem "The previous certificate ($oldThumbprint) is still trusted. Its key is destroyed, so it is harmless; certmgr.msc removes it."
        }
        $Settings['HTTPS_CA_THUMBPRINT'] = $ca.Thumbprint
    }

    $Settings['HTTPS_DOMAIN'] = $domain
    $Settings['HTTPS_CERTS'] = $Choice.Certs
    Set-StackPort $Settings $Use 'HTTPS_PORT'
    $names = @(Get-StackHostName $domain)
    if (-not (Update-HostsFile $names)) {
        Write-Problem 'The names were not added to the hosts file (that needs administrator rights).'
        Write-HostsHelp $names
    }
}

function Move-PortsToCaddy {
    # Before Caddy, the apps published their own ports. `up` would start Caddy while the old
    # containers still hold them, so the old ones go first. Settings live in volumes and stay.
    $old = @(docker ps --filter "label=com.docker.compose.project=media-stack" --format '{{.Labels}}|{{.Ports}}' |
        Where-Object { $_ -match '->' -and $_ -notmatch 'com\.docker\.compose\.service=caddy(,|\|)' })
    if ($old.Count -eq 0) { return }
    Write-Step 'Moving the web pages behind Caddy (once)'
    docker compose down --remove-orphans | Out-Host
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
    $httpsChoice = Read-HttpsChoice $settings
    Write-Utf8File $envPath (Format-EnvFile $settings)
    # Caddy reads the HTTPS files here; empty while HTTPS is off.
    New-Item -ItemType Directory -Force -Path (Join-Path $root 'https') | Out-Null

    Push-Location $root
    try {
        Write-Step 'Downloading the apps (the first time takes a few minutes)'
        docker compose pull
        if ($LASTEXITCODE -ne 0) { Write-Problem 'Downloading the apps failed. Check the internet connection and run the installer again.'; return }

        Move-PortsToCaddy
        Write-Step 'Checking that the ports are free'
        $use = Get-PortUse
        Set-StackPort $settings $use (@('HTTP_PORT') + @($StackApps | ForEach-Object { $_.Setting }))
        Update-HttpsSetup $root $settings $httpsChoice $use
        Write-Utf8File $envPath (Format-EnvFile $settings)

        Write-Step 'Starting and setting up the apps'
        docker compose up -d --remove-orphans
        if ($LASTEXITCODE -ne 0) {
            Write-Problem 'Setup failed. The last lines from the apps:'
            docker compose ps -a
            docker compose logs --tail 25 gluetun caddy configure
            Write-Host "`nSend this window's text to whoever gave you the installer."
            return
        }

        # Caddy reads its configuration and the certificates only when it starts.
        docker compose restart caddy | Out-Host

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
    foreach ($app in Get-StackAddress $settings) { Write-Host ('  {0,-24}{1}' -f $app.Title, ($app.Urls -join '   ')) }
    Write-Host "`nJellyfin's user is admin; the password is in .env. Other devices on the network can watch at"
    Write-Host "http://<this computer's IP>:$($settings['JELLYFIN_PORT'])."
    if ($settings['HTTPS_CERTS'] -eq 'local') { Write-Host 'Firefox trusts the new certificate after a restart.' }
    Write-Host "`nSettings: $envPath"
    Write-Host "Library:  $($settings['DATA_DIR'])"
    Write-Host "`nTo remove it later (the library is kept): irm https://raw.githubusercontent.com/$MediaStackRepo/$MediaStackRef/uninstall.ps1 | iex"
}

if ($env:MEDIA_STACK_NO_RUN -ne '1') { Install-MediaStack }
