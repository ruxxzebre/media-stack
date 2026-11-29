# Media stack panel: a small web page on this computer that checks and fixes the stack, so nobody
# has to open a terminal after installing. Open it from the "Media Stack" shortcut.
#
# Where it runs: on Windows itself, as a hidden Windows PowerShell 5.1 process that the HKCU Run
# key starts at logon (no admin). A container could not help when Docker Desktop is stopped or set
# to Windows containers, which are the problems this page most often has to fix. Compose with the
# Windows bind paths and the .env also works best from the real install folder, and later changes
# such as the hosts file or the certificate store can go through a UAC prompt. The server is a
# TcpListener bound to 127.0.0.1 and ::1. HttpListener (http.sys) would listen on every interface
# and, without admin, accept only the exact prefix http://localhost:PORT/. 127.0.0.1 and wildcard
# prefixes need a URL ACL. The raw loopback socket needs no ACL, and the same code runs under pwsh
# on Linux, so CI can test it.
#
# Threat model:
#  1. Websites the user visits can send requests to localhost. Each /api call needs a 64-hex token
#     that only the shortcut passes, in the URL fragment, which is never sent. There is no CORS.
#  2. DNS rebinding: a Host other than localhost, 127.0.0.1 or [::1] with this port is refused.
#  3. Cross-site posts: state changes are POSTs and need this panel's Origin as well as the token.
#  4. Other computers cannot connect to a loopback socket. Other Windows users cannot read the
#     token, which lives in this user's %LOCALAPPDATA%.
#  5. Hostile input: request heads and bodies are capped and parsed strictly. Values go to programs
#     as argument arrays only and are checked against fixed lists.
#
# Modes: (none) serve; -Logon serve and bring the stack up; -Open start if needed and open the
# browser; -Install register autostart and shortcuts, then open; -Stop stop running panels.

param([switch]$Open, [switch]$Logon, [switch]$Install, [switch]$Stop, [string]$Root = '')

. (Join-Path $PSScriptRoot 'common.ps1')

$PanelVersion = '1'
$PanelRepo = if ($env:MEDIA_STACK_REPO -match '^[\w.-]+/[\w.-]+$') { $env:MEDIA_STACK_REPO } else { 'ruxxzebre/media-stack' }
$PanelRef = if ($env:MEDIA_STACK_REF -match '^[\w./-]+$') { $env:MEDIA_STACK_REF } else { 'main' }
$PanelUploadLimit = 2MB
$PanelBodyLimit = 16KB

$PanelServices = [ordered]@{
    gluetun = 'VPN (Mullvad)'
    qbittorrent = 'Downloads (qBittorrent)'
    prowlarr = 'Search sites (Prowlarr)'
    flaresolverr = 'Cloudflare helper (FlareSolverr)'
    sonarr = 'TV shows (Sonarr)'
    radarr = 'Movies (Radarr)'
    jellyfin = 'Player (Jellyfin)'
    recyclarr = 'Quality profiles (recyclarr)'
    prepare = 'Setup, step 1 (prepare)'
    configure = 'Setup, step 2 (connect the apps)'
    caddy = 'Web addresses (Caddy)'
    jackett = 'Jackett'
}
$PanelCore = 'gluetun', 'qbittorrent', 'prowlarr', 'flaresolverr', 'sonarr', 'radarr', 'jellyfin', 'recyclarr'
$PanelOneShot = 'prepare', 'configure'
$PanelVpnFallback = 'qbittorrent', 'prowlarr', 'flaresolverr'
# Default ports; install.ps1 records other ones in .env as <APP>_PORT when these are taken.
$PanelApps = [ordered]@{ jellyfin = 8096; sonarr = 8989; radarr = 7878; prowlarr = 9696; qbittorrent = 8080 }
$PanelActions = [ordered]@{
    'start-docker' = 'Start Docker Desktop'
    'setup' = 'Re-run setup'
    'restart' = 'Restart everything'
    'reconnect' = 'Reconnect downloads to the VPN'
    'update' = 'Update'
    'retry-sites' = 'Retry search sites'
    'uninstall' = 'Uninstall'
    'logon' = 'Starting up after sign-in'
    'vpn-replace' = 'Replace VPN file'
    'auto-update' = 'Checking for updates'
}
$PanelReads = [ordered]@{
    'vpn' = 'Check VPN'
    'logs' = 'Show log lines'
    'bundle' = 'Make support file'
    'sites' = 'Check search sites'
    'version' = 'Check for updates'
    'status' = 'Status'
}

# Runs in a pooled runspace: loads these files once per runspace, then runs one task.
$PanelJobScript = @'
param($JobFiles, $JobTask, $JobRoot, $JobName, $JobOption)
if (-not (Get-Command Invoke-PanelTask -ErrorAction SilentlyContinue)) {
    $PanelNoRun = $true
    foreach ($JobFile in $JobFiles) { . $JobFile }
}
Invoke-PanelTask -Task $JobTask -Root $JobRoot -Name $JobName -Option $JobOption
'@

# Lists and retries the public indexers inside the configure container, where the Prowlarr API key
# is (/keys). The key never leaves the container; only indexer names come back.
$PanelSitesScript = @'
import json, sys, urllib.request
NAMES = ['1337x', 'Knaben', 'limetorrents', 'thepiratebay', 'torrentdownload']
key = open('/keys/prowlarr.key').read().strip()
http = urllib.request.build_opener(urllib.request.ProxyHandler({}))
def call(path, data=None, method=None):
    body = json.dumps(data).encode() if data is not None else None
    request = urllib.request.Request('http://127.0.0.1:9696/api/v1/' + path, data=body, method=method,
                                     headers={'X-Api-Key': key, 'Content-Type': 'application/json'})
    with http.open(request, timeout=120) as response:
        raw = response.read()
        return json.loads(raw) if raw else None
result = {'working': [], 'refused': [], 'retried': []}
for indexer in call('indexer'):
    if indexer.get('definitionName') not in NAMES:
        continue
    if not indexer.get('enable') and sys.argv[1:] == ['retry']:
        result['retried'].append(indexer['name'])
        indexer['enable'] = True
        try:
            # forceSave=false: Prowlarr tests the site first and saves nothing when it refuses.
            call('indexer/%d?forceSave=false' % indexer['id'], indexer, 'PUT')
        except Exception:
            indexer['enable'] = False
    result['working' if indexer.get('enable') else 'refused'].append(indexer['name'])
print('RESULT ' + json.dumps(result))
'@

# ---------------------------------------------------------------------------------------------
# HTTP: parsing and checks (no side effects; tested in tests/panel.Tests.ps1)

function ConvertFrom-HttpHead {
    # The request line and headers, or $null when they are malformed.
    param([string]$Text)
    $lines = $Text -split "`r`n"
    if ($lines[0] -cnotmatch '^([A-Z]{3,7}) (/[^ ]*) HTTP/1\.[01]$') { return $null }
    $method = $Matches[1]
    $target = $Matches[2]
    $path, $queryText = $target -split '\?', 2
    $query = @{}
    if ($queryText) {
        foreach ($pair in $queryText -split '&') {
            $name, $value = $pair -split '=', 2
            if ($name) {
                try { $query[[Uri]::UnescapeDataString($name)] = [Uri]::UnescapeDataString("$value") } catch { return $null }
            }
        }
    }
    $headers = @{}
    foreach ($line in ($lines | Select-Object -Skip 1)) {
        if ($line -notmatch '^([A-Za-z0-9!#$%&*+.^_|~-]+):[ \t]*(.*?)[ \t]*$') { return $null }
        $name = $Matches[1]
        $value = $Matches[2]
        if ($headers.ContainsKey($name)) {
            if ($name -in 'Host', 'Content-Length', 'Origin', 'X-Panel-Token', 'Sec-Fetch-Site') { return $null }
            $headers[$name] = $headers[$name] + ', ' + $value
        } else {
            $headers[$name] = $value
        }
    }
    @{ Method = $method; Target = $target; Path = $path; Query = $query; Headers = $headers; Body = [byte[]]@() }
}

function Test-PanelHost {
    param([string]$Value, [int]$Port)
    $Value -match '^(localhost|127\.0\.0\.1|\[::1\]):(\d{1,5})$' -and [int]$Matches[2] -eq $Port
}

function Test-PanelOrigin {
    param([string]$Value, [int]$Port)
    $Value -match '^http://(localhost|127\.0\.0\.1|\[::1\]):(\d{1,5})$' -and [int]$Matches[2] -eq $Port
}

function Test-TokenMatch {
    # Compares in constant time, so the answer's timing says nothing about the token.
    param([string]$Given, [string]$Expected)
    if (-not $Given -or -not $Expected -or $Given.Length -ne $Expected.Length) { return $false }
    $difference = 0
    for ($i = 0; $i -lt $Expected.Length; $i++) {
        $difference = $difference -bor ([int][char]$Given[$i] -bxor [int][char]$Expected[$i])
    }
    $difference -eq 0
}

function Test-PanelRequest {
    # $null when the request may proceed, else the Status and Text to refuse it with.
    param($Request, [int]$Port, [string]$Token, [bool]$Loopback = $true)
    $other = 'Requests from other websites are refused.'
    if (-not $Loopback) { return @{ Status = 403; Text = 'Only this computer may use the panel.' } }
    if (-not (Test-PanelHost $Request.Headers['Host'] $Port)) {
        return @{ Status = 403; Text = "Open the panel at http://localhost:$Port." }
    }
    $site = $Request.Headers['Sec-Fetch-Site']
    # -like and -ne ignore case, so /API/... cannot skip the token check.
    if ($Request.Path -like '/api/*' -and $Request.Path -ne '/api/hello') {
        if ($site -and $site -notin 'same-origin', 'none') { return @{ Status = 403; Text = $other } }
        if (-not (Test-TokenMatch $Request.Headers['X-Panel-Token'] $Token)) {
            return @{ Status = 401; Text = 'Open the panel from the Media Stack icon on the desktop or in the Start menu.' }
        }
    }
    if ($Request.Method -ne 'GET' -and -not (Test-PanelOrigin $Request.Headers['Origin'] $Port)) {
        return @{ Status = 403; Text = $other }
    }
    $null
}

function Get-PanelRoute {
    # Name of the handler, or Status 404/405.
    param([string]$Method, [string]$Path)
    $routes = @{
        '/' = 'GET', 'page'; '/index.html' = 'GET', 'page'; '/panel.css' = 'GET', 'css'; '/panel.js' = 'GET', 'js'
        '/favicon.ico' = 'GET', 'favicon'; '/gull.svg' = 'GET', 'gull'; '/api/hello' = 'GET', 'hello'; '/api/status' = 'GET', 'status'
        '/api/info' = 'GET', 'info'; '/api/task' = 'GET', 'task'; '/api/bundle' = 'GET', 'bundle'
        '/api/reveal' = 'POST', 'reveal'; '/api/action' = 'POST', 'action'; '/api/read' = 'POST', 'read'
        '/api/vpn-file' = 'POST', 'vpn-file'; '/api/open-folder' = 'POST', 'open-folder'; '/api/settings' = 'POST', 'settings'
    }
    $route = $routes[$Path]
    if (-not $route -or -not (@($routes.Keys) -ccontains $Path)) { return [pscustomobject]@{ Status = 404; Name = $null } }
    if ($route[0] -cne $Method) { return [pscustomobject]@{ Status = 405; Name = $null } }
    [pscustomobject]@{ Status = 200; Name = $route[1] }
}

function Get-PanelBodyLimit {
    param([string]$Path)
    if ($Path -eq '/api/vpn-file') { return $PanelUploadLimit }
    $PanelBodyLimit
}

function Get-PanelResponseHeader {
    [ordered]@{
        'Content-Security-Policy' = "default-src 'self'; script-src 'self'; style-src 'self'; img-src 'self' data:; connect-src 'self'; object-src 'none'; base-uri 'none'; form-action 'none'; frame-ancestors 'none'"
        'X-Frame-Options' = 'DENY'
        'X-Content-Type-Options' = 'nosniff'
        'Referrer-Policy' = 'no-referrer'
        'Cache-Control' = 'no-store'
        'Cross-Origin-Resource-Policy' = 'same-origin'
        'Cross-Origin-Opener-Policy' = 'same-origin'
        'Permissions-Policy' = 'camera=(), microphone=(), geolocation=()'
    }
}

function New-PanelResponse {
    param([int]$Status, $Data, [string]$Type = 'application/json; charset=utf-8', [hashtable]$Header = @{})
    $body = if ($Data -is [byte[]]) { $Data }
    elseif ($Data -is [string]) { [Text.Encoding]::UTF8.GetBytes($Data) }
    elseif ($null -eq $Data) { [byte[]]@() }
    else { [Text.Encoding]::UTF8.GetBytes((ConvertTo-Json -InputObject $Data -Depth 8 -Compress)) }
    @{ Status = $Status; Type = $Type; Body = $body; Header = $Header }
}

function ConvertTo-HttpMessage {
    param($Response)
    $reasons = @{
        200 = 'OK'; 202 = 'Accepted'; 204 = 'No Content'; 400 = 'Bad Request'; 401 = 'Unauthorized'; 403 = 'Forbidden'
        404 = 'Not Found'; 405 = 'Method Not Allowed'; 409 = 'Conflict'; 411 = 'Length Required'; 413 = 'Payload Too Large'
        429 = 'Too Many Requests'; 431 = 'Request Header Fields Too Large'; 500 = 'Internal Server Error'
    }
    $reason = if ($reasons.ContainsKey($Response.Status)) { $reasons[$Response.Status] } else { 'Unknown' }
    $head = New-Object Text.StringBuilder
    $null = $head.Append("HTTP/1.1 $($Response.Status) $reason`r`n")
    $all = Get-PanelResponseHeader
    foreach ($name in $Response.Header.Keys) { $all[$name] = $Response.Header[$name] }
    foreach ($name in $all.Keys) { $null = $head.Append("${name}: $($all[$name])`r`n") }
    if ($Response.Body.Length -gt 0 -or $Response.Status -ne 204) { $null = $head.Append("Content-Type: $($Response.Type)`r`n") }
    $null = $head.Append("Content-Length: $($Response.Body.Length)`r`nConnection: close`r`n`r`n")
    $headBytes = [Text.Encoding]::ASCII.GetBytes($head.ToString())
    $bytes = New-Object byte[] ($headBytes.Length + $Response.Body.Length)
    [Array]::Copy($headBytes, $bytes, $headBytes.Length)
    [Array]::Copy($Response.Body, 0, $bytes, $headBytes.Length, $Response.Body.Length)
    , $bytes
}

function Read-HttpRequest {
    # One request from $Stream: a request table, @{ Error = status } or $null on a closed connection.
    param([IO.Stream]$Stream)
    $latin1 = [Text.Encoding]::GetEncoding(28591)
    $buffer = New-Object byte[] 65536
    $head = New-Object IO.MemoryStream
    $end = -1
    $text = ''
    while ($end -lt 0) {
        $count = $Stream.Read($buffer, 0, $buffer.Length)
        if ($count -le 0) { return $null }
        $head.Write($buffer, 0, $count)
        # Latin-1 maps each byte to one character, so string offsets are byte offsets.
        $text = $latin1.GetString($head.GetBuffer(), 0, [int]$head.Length)
        $end = $text.IndexOf("`r`n`r`n")
        if ($end -lt 0 -and $head.Length -gt 16384) { return @{ Error = 431 } }
    }
    if ($end -gt 16384) { return @{ Error = 431 } }
    $request = ConvertFrom-HttpHead $text.Substring(0, $end)
    if ($null -eq $request) { return @{ Error = 400 } }
    if ($request.Headers.ContainsKey('Transfer-Encoding')) { return @{ Error = 411 } }
    $length = 0
    $declared = $request.Headers['Content-Length']
    if ($declared) {
        if ($declared -notmatch '^\d{1,9}$') { return @{ Error = 400 } }
        $length = [int]$declared
    }
    if ($length -gt (Get-PanelBodyLimit $request.Path)) { return @{ Error = 413 } }
    $body = New-Object byte[] $length
    $start = $end + 4
    $got = [Math]::Min([int]$head.Length - $start, $length)
    if ($got -gt 0) { [Array]::Copy($head.GetBuffer(), $start, $body, 0, $got) }
    while ($got -lt $length) {
        $count = $Stream.Read($body, $got, $length - $got)
        if ($count -le 0) { return @{ Error = 400 } }
        $got += $count
    }
    $request.Body = $body
    $request
}

# ---------------------------------------------------------------------------------------------
# Containers (pure parsing; tested)

function ConvertFrom-DockerTime {
    # Docker's RFC 3339 times have nanoseconds; .NET parses at most seven fraction digits.
    param([string]$Text)
    if ($Text -notmatch '^(\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d)(\.\d+)?(Z|[+-]\d\d:\d\d)$') { return [datetime]::MinValue }
    $fraction = if ($Matches[2]) { $Matches[2].Substring(0, [Math]::Min(8, $Matches[2].Length)) } else { '' }
    $styles = [Globalization.DateTimeStyles]::AdjustToUniversal -bor [Globalization.DateTimeStyles]::AssumeUniversal
    [datetime]::Parse($Matches[1] + $fraction + $Matches[3], [Globalization.CultureInfo]::InvariantCulture, $styles)
}

function ConvertFrom-ContainerLine {
    <#
    One line of `docker container inspect --format` (see Get-ContainerRow): name|network mode|id|
    state as JSON. $null for anything else. The state stays JSON because Docker's template fails on
    a container without a health check ("map has no entry for key Health"), which hid FlareSolverr
    and recyclarr from the status page and from the VPN repair.
    #>
    param([string]$Line)
    $parts = $Line -split '\|', 4
    if ($parts.Count -ne 4 -or $parts[3] -notmatch '^\s*\{') { return $null }
    $name = $parts[0].TrimStart('/')
    if ($name -match '-run-[0-9a-f]+$') { return $null }
    try { $state = ConvertFrom-Json -InputObject $parts[3] } catch { return $null }
    $service = if ($name -match '^media-stack[-_](.+?)[-_]\d+$') { $Matches[1] } else { $name }
    $health = ''
    if ($state.PSObject.Properties['Health'] -and $state.Health -and $state.Health.PSObject.Properties['Status']) { $health = "$($state.Health.Status)" }
    $code = 0
    if ($state.PSObject.Properties['ExitCode']) { $null = [int]::TryParse("$($state.ExitCode)", [ref]$code) }
    # PowerShell 7 turns the time into a date already; Windows PowerShell keeps the text.
    $started = if ($state.PSObject.Properties['StartedAt']) { $state.StartedAt } else { '' }
    $startedAt = if ($started -is [datetime]) { $started.ToUniversalTime() } else { ConvertFrom-DockerTime "$started" }
    $status = if ($state.PSObject.Properties['Status']) { "$($state.Status)" } else { '' }
    [pscustomobject]@{
        Service = $service; State = $status; Health = $health; ExitCode = $code
        StartedAt = $startedAt; NetworkMode = $parts[1]; Id = $parts[2]
    }
}

function Get-ServiceLabel {
    param([string]$Name)
    if ($Name -and $PanelServices.Contains($Name)) { return $PanelServices[$Name] }
    $Name
}

function ConvertTo-ServiceView {
    # Plain-words state of each service, in a fixed order; the core apps appear even when missing.
    param($Row)
    $rows = @($Row | Where-Object { $_ })
    $names = @($PanelServices.Keys | Where-Object { $_ -in $PanelCore -or $_ -in @($rows.Service) })
    $names += @($rows.Service | Where-Object { $_ -notin $names } | Select-Object -Unique)
    foreach ($name in $names) {
        $item = $rows | Where-Object { $_.Service -eq $name } | Select-Object -First 1
        $tone = 'bad'
        if (-not $item) { $text = 'Not set up' }
        elseif ($item.State -eq 'running') {
            switch ($item.Health) {
                'healthy' { $tone = 'ok'; $text = 'Working' }
                'starting' { $tone = 'warn'; $text = 'Starting up' }
                'unhealthy' { $text = if ($name -eq 'gluetun') { 'Not connected to Mullvad' } else { 'Having trouble' } }
                default { $tone = 'ok'; $text = 'Running' }
            }
        } elseif ($item.State -eq 'exited' -and $name -in $PanelOneShot) {
            if ($item.ExitCode -eq 0) { $tone = 'ok'; $text = 'Done' } else { $text = 'Failed' }
        } elseif ($item.State -eq 'restarting') { $text = 'Keeps restarting' }
        elseif ($item.State -eq 'paused') { $tone = 'warn'; $text = 'Paused' }
        elseif ($item.State -eq 'created') { $tone = 'warn'; $text = 'Waiting to start' }
        elseif ($item.ExitCode -eq 0) { $text = 'Stopped' }
        else { $text = 'Stopped with an error' }
        [ordered]@{ name = $name; label = (Get-ServiceLabel $name); tone = $tone; text = $text }
    }
}

function Get-StaleVpnDependent {
    <#
    Services in gluetun's network that lost it: their network points at an older gluetun container,
    or they started before gluetun last restarted (gluetun issue #405). Only `up -d --force-recreate`
    brings them back.
    #>
    param($Row)
    $rows = @($Row | Where-Object { $_ })
    $vpn = $rows | Where-Object { $_.Service -eq 'gluetun' } | Select-Object -First 1
    if (-not $vpn -or $vpn.State -ne 'running') { return @() }
    @($rows | Where-Object {
            $_.NetworkMode -like 'container:*' -and $_.State -eq 'running' -and
            ($_.NetworkMode -ne "container:$($vpn.Id)" -or $_.StartedAt -lt $vpn.StartedAt)
        } | ForEach-Object { $_.Service })
}

function Get-VpnDependentName {
    param($Row)
    $found = @($Row | Where-Object { $_ -and $_.NetworkMode -like 'container:*' -and $_.Service -notin $PanelOneShot } |
            ForEach-Object { $_.Service } | Select-Object -Unique)
    if ($found.Count -eq 0) { return $PanelVpnFallback }
    $found
}

function Get-PanelSummary {
    param([string]$Docker, $Service, $Stale)
    $views = @($Service)
    if ($Docker -eq 'missing') { return [ordered]@{ tone = 'bad'; text = 'Docker Desktop is not installed.' } }
    if ($Docker -eq 'stopped') { return [ordered]@{ tone = 'bad'; text = 'Docker Desktop is not running, so nothing works yet.' } }
    if ($Docker -eq 'windows') { return [ordered]@{ tone = 'bad'; text = 'Docker Desktop is set to Windows containers.' } }
    if (-not @($views | Where-Object { $_.text -ne 'Not set up' })) {
        return [ordered]@{ tone = 'bad'; text = 'The apps are not set up yet. Press "Re-run setup".' }
    }
    $bad = @($views | Where-Object { $_.tone -eq 'bad' })
    if ($bad) { return [ordered]@{ tone = 'bad'; text = 'Needs attention: ' + (@($bad | ForEach-Object { $_.label }) -join ', ') + '.' } }
    if (@($Stale).Count -gt 0) { return [ordered]@{ tone = 'bad'; text = 'Downloads lost the VPN connection. Press "Reconnect downloads".' } }
    if (@($views | Where-Object { $_.tone -eq 'warn' })) { return [ordered]@{ tone = 'warn'; text = 'Starting up. This takes a minute or two.' } }
    [ordered]@{ tone = 'ok'; text = 'Everything is working.' }
}

function Get-SitesMessage {
    param($Result)
    $working = @($Result.working)
    $refused = @($Result.refused)
    $total = $working.Count + $refused.Count
    if ($total -eq 0) { return [ordered]@{ tone = 'bad'; text = 'No search sites are set up.'; next = 'Press "Re-run setup".' } }
    if ($refused.Count -eq 0) { return [ordered]@{ tone = 'ok'; text = "All $total search sites work."; next = '' } }
    if ($working.Count -eq 0) {
        return [ordered]@{ tone = 'bad'; text = "None of the $total search sites work right now, so searches for shows and movies find nothing."
            next = 'Press "Retry sites". Sites often refuse for a few hours; if they still do, try again tomorrow.' }
    }
    [ordered]@{ tone = 'warn'; text = "$($refused.Count) of $total search sites refused ($($refused -join ', ')); the other $($working.Count) work."
        next = 'Searching still works. Press "Retry sites" to try the others again.' }
}

function Select-LanIPv4 {
    # Private IPv4 addresses of real network adapters with a gateway (not Docker, WSL or VPNs).
    param($Adapter)
    $skip = 'vEthernet|WSL|Hyper-V|Docker|VirtualBox|VMware|Tailscale|ZeroTier|WireGuard|Mullvad|TAP-|Loopback|Bluetooth'
    foreach ($item in @($Adapter)) {
        if (-not $item.Up -or -not $item.Gateway -or "$($item.Name) $($item.Description)" -match $skip) { continue }
        foreach ($address in @($item.Addresses)) {
            if ($address -match '^(10\.|192\.168\.|172\.(1[6-9]|2\d|3[01])\.)') { $address }
        }
    }
}

function Get-LanIPv4 {
    $adapters = foreach ($nic in [Net.NetworkInformation.NetworkInterface]::GetAllNetworkInterfaces()) {
        try {
            $properties = $nic.GetIPProperties()
            [pscustomobject]@{
                Name = $nic.Name; Description = $nic.Description
                Up = $nic.OperationalStatus -eq 'Up'
                Gateway = [bool]@($properties.GatewayAddresses | Where-Object { $_.Address.AddressFamily -eq 'InterNetwork' -and "$($_.Address)" -ne '0.0.0.0' }).Count
                Addresses = @($properties.UnicastAddresses | Where-Object { $_.Address.AddressFamily -eq 'InterNetwork' } | ForEach-Object { "$($_.Address)" })
            }
        } catch {
            $null = $_
        }
    }
    @(Select-LanIPv4 $adapters | Select-Object -Unique)
}

function Get-RemovedPage {
    # The page the uninstaller opens at the end: what was kept and what only the user can do.
    param([string]$Library, [string[]]$Problem = @())
    $encode = { param($Text) [Net.WebUtility]::HtmlEncode($Text) }
    $libraryText = if ($Library) { "Your library folder <code>$(& $encode $Library)</code>" } else { 'Your library folder' }
    $heading = if ($Problem.Count) { 'The media stack is partly removed' } else { 'The media stack is removed' }
    $problems = ''
    if ($Problem.Count) {
        $problems = "<h2>Not removed</h2><pre>$(& $encode ($Problem -join "`n"))</pre><p>Restart the computer, open PowerShell and run:<br><code>irm https://raw.githubusercontent.com/$PanelRepo/$PanelRef/uninstall.ps1 | iex</code></p>"
    }
    @"
<!doctype html>
<html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">
<title>Media stack removed</title>
<style>
:root { color-scheme: light dark; --bg: #ffffff; --fg: #1d1d22; --muted: #55555f; --box: #f1f1f5; }
@media (prefers-color-scheme: dark) { :root { --bg: #17171b; --fg: #ececf1; --muted: #b0b0ba; --box: #24242a; } }
body { background: var(--bg); color: var(--fg); font: 18px/1.55 "Segoe UI", system-ui, sans-serif; max-width: 42rem; margin: 2.5rem auto; padding: 0 16px; }
h1 { font-size: 1.8rem; } h2 { font-size: 1.2rem; margin-top: 2rem; }
code, pre { background: var(--box); border-radius: 6px; padding: 2px 6px; overflow-wrap: anywhere; }
pre { padding: 12px; white-space: pre-wrap; } li { margin: .5rem 0; } p.small { color: var(--muted); }
</style></head><body>
<h1>$heading</h1>
<h2>Kept</h2>
<ul>
<li>${libraryText}: downloads, TV and movies. Delete it yourself if you want the space back.</li>
<li>Docker Desktop. Remove it in Settings &gt; Apps only if nothing else on this computer uses it.</li>
</ul>
<h2>Two things only you can do</h2>
<ol>
<li>Revoke the VPN key: sign in at <a href="https://mullvad.net/account">mullvad.net/account</a>, open <b>WireGuard configuration</b> and remove this device, so it stops counting towards the account's 5.</li>
<li>Delete the Mullvad <code>.conf</code> or <code>.zip</code> file you downloaded (probably in Downloads). It holds the same key.</li>
</ol>
$problems
<p class="small">You can close this page.</p>
</body></html>
"@
}

# ---------------------------------------------------------------------------------------------
# Tasks (run in pooled runspaces; output goes to $Task.Lines)

function Add-TaskLine {
    param($Task, [string]$Line)
    $clean = ConvertTo-RedactedText $Line $Task.Secrets
    if ($Task.Lines.Count -lt 20000) { $null = $Task.Lines.Add($clean) }
    if ($Task.Kind -eq 'action') { Write-MediaStackLog "[$($Task.Name)] $clean" }
}

function Complete-PanelTask {
    param($Task, [bool]$Ok, [string]$Message, [string]$Next = '', $Result = $null)
    $Task.Ok = $Ok
    $Task.Message = $Message
    $Task.Next = $Next
    $Task.Result = $Result
}

function New-TaskSink {
    param($Task)
    $sinkTask = $Task
    { param($Line) Add-TaskLine $sinkTask $Line }.GetNewClosure()
}

function Get-DockerText {
    param([string]$State)
    switch ($State) {
        'missing' { 'Docker Desktop is not installed.' }
        'stopped' { 'Docker Desktop is not running.' }
        'windows' { 'Docker Desktop is set to Windows containers.' }
        default { 'Docker Desktop is running.' }
    }
}

function Test-PanelDocker {
    # True when Docker is ready; otherwise completes $Task with what to do.
    param($Task)
    $state = Get-DockerState
    if ($state -eq 'linux') { return $true }
    $next = if ($state -eq 'missing') { 'Run the install line again: it installs Docker Desktop.' }
    else { 'Press "Start Docker Desktop", wait until it says it is running, then try again.' }
    Complete-PanelTask $Task $false (Get-DockerText $state) $next
    $false
}

function Invoke-ComposeStep {
    param($Task, [string]$Root, [string[]]$Arguments)
    $stepTask = $Task
    $stepLines = New-Object System.Collections.Generic.List[string]
    Add-TaskLine $Task ('> docker compose ' + ($Arguments -join ' '))
    Push-Location -LiteralPath $Root
    try {
        $code = Invoke-NativeLine -FilePath docker -ArgumentList (@('compose') + $Arguments) -OnLine {
            param($Line) $stepLines.Add($Line); Add-TaskLine $stepTask $Line
        }
    } finally {
        Pop-Location
    }
    [pscustomobject]@{ Ok = ($code -eq 0); Text = ($stepLines -join "`n") }
}

function Get-ComposeLog {
    param([string]$Root, [string]$Service, [int]$Lines = 80)
    Push-Location -LiteralPath $Root
    try { Invoke-NativeCapture -FilePath docker -ArgumentList @('compose', 'logs', '--no-color', '--tail', "$Lines", $Service) }
    finally { Pop-Location }
}

function Complete-ComposeFailure {
    # Completes $Task with the failing app named and what to do next.
    param($Task, [string]$Root, [string]$Text)
    $plain = ConvertTo-PlainError $Text
    $service = Get-FailedService $Text
    $label = Get-ServiceLabel $service
    if ($service -eq 'gluetun') {
        $advice = Get-GluetunAdvice (Get-ComposeLog $Root 'gluetun' 80).Text
        return Complete-PanelTask $Task $false 'The VPN did not connect, so the apps behind it could not start.' $advice
    }
    $message = if ($service) { "Setup stopped at $label." } else { 'Setup stopped.' }
    if ($plain) { return Complete-PanelTask $Task $false $message $plain }
    if ($service) {
        Add-TaskLine $Task "--- last lines from $label ---"
        foreach ($line in (Get-ComposeLog $Root $service 25).Lines) { Add-TaskLine $Task $line }
    }
    Complete-PanelTask $Task $false $message 'Press "Re-run setup". If it stops at the same place again, press "Download support file" and send the file to whoever set this up.'
}

function Get-ContainerRow {
    # This project's containers, or $null when Docker does not answer.
    $list = Invoke-NativeCapture -FilePath docker -ArgumentList @('ps', '-aq', '--filter', 'label=com.docker.compose.project=media-stack')
    if ($list.Code -ne 0) { return $null }
    $ids = @($list.Lines | Where-Object { $_ -match '^[0-9a-f]{12,64}$' })
    # The comma keeps an empty list a list; without it the caller would get $null (Docker down).
    if ($ids.Count -eq 0) { return , @() }
    $format = '{{.Name}}|{{.HostConfig.NetworkMode}}|{{.Id}}|{{json .State}}'
    $inspect = Invoke-NativeCapture -FilePath docker -ArgumentList (@('container', 'inspect', '--format', $format) + $ids)
    , @($inspect.Lines | ForEach-Object { ConvertFrom-ContainerLine $_ } | Where-Object { $_ })
}

function Get-DiskReport {
    param([string]$Root)
    $free = {
        param($Path)
        try {
            $drive = if ($Path -match '^([A-Za-z]):') { "$($Matches[1]):\" } else { '/' }
            [Math]::Round((New-Object IO.DriveInfo -ArgumentList $drive).AvailableFreeSpace / 1GB, 1)
        } catch { $null }
    }
    $system = if ($env:SystemDrive) { $env:SystemDrive } else { '/' }
    $systemFree = & $free $system
    $library = (Read-MediaStackEnv $Root)['DATA_DIR']
    [ordered]@{
        systemDrive = $system; systemFreeGb = $systemFree; low = ($null -ne $systemFree -and $systemFree -lt 5)
        libraryFreeGb = if ($library) { & $free $library } else { $null }
    }
}

function Get-DownloadSummary {
    # How many torrents qBittorrent has and how many are downloading, or $null when it does not
    # answer. Its page needs no login from this computer (configure.py whitelists local networks).
    param([string]$Root)
    try {
        $port = Get-PanelAppPort (Read-MediaStackEnv $Root) 'qbittorrent'
        $request = [Net.HttpWebRequest]::Create("http://127.0.0.1:$port/api/v2/torrents/info")
        $request.Proxy = $null
        $request.Timeout = 3000
        $response = $request.GetResponse()
        try { $text = (New-Object IO.StreamReader -ArgumentList $response.GetResponseStream()).ReadToEnd() } finally { $response.Close() }
        $parsed = ConvertFrom-Json -InputObject $text
        $items = @(foreach ($item in $parsed) { $item })
        $downloading = 'downloading', 'forcedDL', 'metaDL', 'stalledDL', 'queuedDL', 'checkingDL', 'allocating'
        [ordered]@{ total = $items.Count; active = @($items | Where-Object { $_.state -in $downloading }).Count }
    } catch {
        $null
    }
}

function Get-PanelState {
    param([string]$Root)
    $docker = Get-DockerState
    $version = Get-DockerDesktopVersion
    $rows = @()
    if ($docker -eq 'linux') {
        $rows = Get-ContainerRow
        if ($null -eq $rows) { $docker = 'stopped'; $rows = @() }
    }
    $services = @(if ($docker -eq 'linux') { ConvertTo-ServiceView $rows })
    $stale = @(Get-StaleVpnDependent $rows)
    [ordered]@{
        docker = [ordered]@{
            state = $docker; text = (Get-DockerText $docker); desktop = "$version"
            old = ($null -ne $version -and $version -lt $MediaStackDesktopCliVersion)
        }
        services = $services
        stale = $stale
        disk = (Get-DiskReport $Root)
        downloads = $(if ($docker -eq 'linux') { Get-DownloadSummary $Root } else { $null })
        summary = (Get-PanelSummary $docker $services $stale)
        checkedAt = (Get-Date -Format 'HH:mm:ss')
    }
}

function Get-VpnCheck {
    # Asks am.i.mullvad.net from inside the VPN container. Ok, Text, Next, Ip, Country, City, Server.
    param([string]$Root)
    Push-Location -LiteralPath $Root
    try {
        $answer = Invoke-NativeCapture -FilePath docker -ArgumentList @('compose', 'exec', '-T', 'gluetun', 'wget', '-qO-', '-T', '20', 'https://am.i.mullvad.net/json')
    } finally {
        Pop-Location
    }
    $json = $answer.Lines | Where-Object { $_ -match '^\s*\{' } | Select-Object -First 1
    $data = $null
    if ($json) { try { $data = ConvertFrom-Json -InputObject $json } catch { $data = $null } }
    if ($data) {
        $place = (@($data.country, $data.city) | Where-Object { $_ }) -join ', '
        if ($data.mullvad_exit_ip) {
            return [ordered]@{ Ok = $true; Text = "Protected by Mullvad: $place, address $($data.ip) (server $($data.mullvad_exit_ip_hostname))."; Next = ''
                Ip = "$($data.ip)"; Country = "$($data.country)"; City = "$($data.city)"; Server = "$($data.mullvad_exit_ip_hostname)" }
        }
        return [ordered]@{ Ok = $false; Text = "Mullvad does not see this connection as its own (address $($data.ip), $place). Downloads stay blocked until this is fixed."
            Next = 'Use "Replace VPN file" with a new file from mullvad.net.'; Ip = "$($data.ip)"; Country = "$($data.country)"; City = "$($data.city)"; Server = '' }
    }
    if ($answer.Text -match 'is not running|no container found|No such service|not running') {
        return [ordered]@{ Ok = $false; Text = 'The VPN is not running.'; Next = 'Press "Re-run setup".'; Ip = ''; Country = ''; City = ''; Server = '' }
    }
    $advice = Get-GluetunAdvice (Get-ComposeLog $Root 'gluetun' 80).Text
    [ordered]@{ Ok = $false; Text = 'The VPN is not connected.'; Next = $advice; Ip = ''; Country = ''; City = ''; Server = '' }
}

function Test-VpnDependentNetwork {
    # Whether qBittorrent, which shares gluetun's network, can reach the internet through it.
    param([string]$Root)
    Push-Location -LiteralPath $Root
    try {
        (Invoke-NativeCapture -FilePath docker -ArgumentList @('compose', 'exec', '-T', 'qbittorrent', 'curl', '-fsS', '-m', '20', '-o', '/dev/null', 'https://am.i.mullvad.net/connected')).Code -eq 0
    } finally {
        Pop-Location
    }
}

function Repair-VpnDependent {
    # Recreates the apps in gluetun's network when they lost it. True when nothing failed.
    param($Task, [string]$Root, [switch]$Force)
    $rows = Get-ContainerRow
    $stale = @(Get-StaleVpnDependent $rows)
    if (-not $Force -and $stale.Count -eq 0 -and (Test-VpnDependentNetwork $Root)) { return $true }
    Add-TaskLine $Task 'Reconnecting the downloads and search sites to the VPN.'
    (Invoke-ComposeStep $Task $Root (@('up', '-d', '--force-recreate') + @(Get-VpnDependentName $rows))).Ok
}

function Repair-StaleVpnDependent {
    <#
    Recreates only the apps that lost gluetun's network (it restarted after they started). Runs
    before anything that waits for them: the setup step waits up to 10 minutes for FlareSolverr,
    which never answers from a dead network. True when nothing needed it or the repair worked.
    #>
    param($Task, [string]$Root)
    $stale = @(Get-StaleVpnDependent (Get-ContainerRow))
    if ($stale.Count -eq 0) { return $true }
    Add-TaskLine $Task ('Reconnecting to the VPN: ' + (@($stale | ForEach-Object { Get-ServiceLabel $_ }) -join ', ') + '.')
    (Invoke-ComposeStep $Task $Root (@('up', '-d', '--force-recreate', '--no-deps') + $stale)).Ok
}

function Invoke-VpnWatch {
    # The panel's background check (about once a minute): reconnects apps stranded by a VPN restart.
    param($Task, [string]$Root)
    $rows = Get-ContainerRow
    $vpn = @($rows | Where-Object { $_ -and $_.Service -eq 'gluetun' }) | Select-Object -First 1
    $stale = @(Get-StaleVpnDependent $rows)
    if ($stale.Count -eq 0 -or -not $vpn -or $vpn.Health -ne 'healthy') { return Complete-PanelTask $Task $true 'ok' }
    Write-MediaStackLog "The VPN restarted; reconnecting $($stale -join ', ')"
    $up = Invoke-ComposeStep $Task $Root (@('up', '-d', '--force-recreate', '--no-deps') + $stale)
    Write-MediaStackLog "Reconnect after a VPN restart: $(if ($up.Ok) { 'ok' } else { 'failed: ' + (ConvertTo-PlainError $up.Text) })" -Secret $Task.Secrets
    Complete-PanelTask $Task $up.Ok 'reconnected'
}

function Wait-PanelVpn {
    # Starts the VPN and waits for Mullvad, with progress lines. False (task completed) on failure.
    param($Task, [string]$Root)
    Add-TaskLine $Task 'Connecting to Mullvad.'
    $vpn = Wait-VpnHealthy -Root $Root -OnLine (New-TaskSink $Task)
    if ($vpn.Ok) { return $true }
    Complete-PanelTask $Task $false $vpn.Message $vpn.Next
    $false
}

function Invoke-SitesScript {
    param($Task, [string]$Root, [string]$Mode)
    $encoded = [Convert]::ToBase64String([Text.Encoding]::ASCII.GetBytes($PanelSitesScript))
    # No spaces or double quotes in the code argument, so Windows PowerShell passes it unchanged.
    $code = "import base64;exec(base64.b64decode('$encoded'))"
    Push-Location -LiteralPath $Root
    try {
        $run = Invoke-NativeCapture -FilePath docker -ArgumentList @('compose', 'run', '--rm', '--no-deps', '-T', '--entrypoint', 'python3', 'configure', '-c', $code, $Mode)
    } finally {
        Pop-Location
    }
    $line = $run.Lines | Where-Object { $_ -like 'RESULT *' } | Select-Object -Last 1
    if (-not $line) {
        foreach ($item in $run.Lines | Select-Object -Last 15) { Add-TaskLine $Task $item }
        return $null
    }
    ConvertFrom-Json -InputObject $line.Substring(7)
}

function Complete-SetupTail {
    # After a successful `up`: reconnect stale VPN apps, check the VPN, complete $Task.
    param($Task, [string]$Root, [string]$Done)
    $null = Repair-VpnDependent $Task $Root
    Add-TaskLine $Task 'Checking the VPN (this takes up to 20 seconds).'
    $vpn = Get-VpnCheck $Root
    if ($vpn.Ok) { return Complete-PanelTask $Task $true "$Done $($vpn.Text)" '' $vpn }
    Complete-PanelTask $Task $false "$Done But: $($vpn.Text)" $vpn.Next $vpn
}

function Get-LatestReleaseTag {
    <#
    The newest published release (never a pre-release). Ok is false when GitHub did not answer;
    Tag is empty when the repository has no release yet (GitHub answers 404).
    #>
    try {
        [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
        $release = Invoke-RestMethod -UseBasicParsing -Uri "https://api.github.com/repos/$PanelRepo/releases/latest" -TimeoutSec 20 -ErrorAction Stop
        $tag = "$($release.tag_name)"
        return [pscustomobject]@{ Ok = $true; Tag = $(if ($tag -match '^v\d[\w.-]*$') { $tag } else { '' }) }
    } catch {
        $status = $null
        try { $status = [int]$_.Exception.Response.StatusCode } catch { $status = $null }
        if ($status -eq 404) { return [pscustomobject]@{ Ok = $true; Tag = '' } }
        Write-MediaStackLog "GitHub did not say which release is the latest: $($_.Exception.Message)"
        [pscustomobject]@{ Ok = $false; Tag = '' }
    }
}

function Get-InstalledRef([string]$Root) {
    $refFile = Join-Path $Root '.ref'
    if (-not (Test-Path -LiteralPath $refFile -PathType Leaf)) { return '' }
    $recorded = ([IO.File]::ReadAllText($refFile)).Trim()
    if ($recorded -match '^[\w./-]+$') { return $recorded }
    ''
}

function ConvertTo-ReleaseVersion {
    # v1.2.3 or v1.2.3-rc4 as a comparable [version]; a release candidate sorts before its release.
    param([string]$Tag)
    if ($Tag -notmatch '^v(\d+)\.(\d+)\.(\d+)(?:-rc(\d+))?$') { return $null }
    $candidate = if ($Matches[4]) { [int]$Matches[4] } else { 99999 }
    New-Object Version ([int]$Matches[1]), ([int]$Matches[2]), ([int]$Matches[3]), $candidate
}

function Get-PanelUpdateRef([string]$Root) {
    <#
    What Update installs. An install from a release tag follows the latest published release (never
    a pre-release, never main); an install from a branch follows that branch. MEDIA_STACK_REF wins.
    #>
    if ($env:MEDIA_STACK_REF -match '^[\w./-]+$') { return $env:MEDIA_STACK_REF }
    $recorded = Get-InstalledRef $Root
    if (-not $recorded) { return $PanelRef }
    if ($recorded -notmatch '^v\d') { return $recorded }
    $latest = Get-LatestReleaseTag
    if ($latest.Tag) { return $latest.Tag }
    $recorded
}

function Get-PanelUpdateState {
    <#
    What is installed and whether Update would bring something newer. Release installs compare
    version numbers (Update never goes back to an older release); branch installs compare commits.
    #>
    param([string]$Root)
    $installedRef = Get-InstalledRef $Root
    $installed = Get-InstalledCommit $Root
    $state = [ordered]@{ installedRef = $installedRef; installed = "$installed"; latestRef = ''; latest = ''; behind = $false; reachable = $true; release = $false }
    $have = ConvertTo-ReleaseVersion $installedRef
    if ($have -and -not ($env:MEDIA_STACK_REF -match '^[\w./-]+$')) {
        $state.release = $true
        $latest = Get-LatestReleaseTag
        $state.reachable = $latest.Ok
        $want = ConvertTo-ReleaseVersion $latest.Tag
        $state.latestRef = if ($latest.Tag) { $latest.Tag } else { $installedRef }
        $state.latest = $state.latestRef
        $state.behind = [bool]($want -and $want -gt $have)
        return $state
    }
    $target = Get-PanelUpdateRef $Root
    $commit = Get-LatestCommit $PanelRepo $target
    $state.latestRef = $target
    $state.latest = "$commit"
    $state.reachable = [bool]$commit
    $state.behind = [bool]($installed -and $commit -and $installed -ne $commit)
    $state
}

function Get-UpdateMessage {
    param($State)
    $have = if ($State.installedRef -match '^v\d') { $State.installedRef } else { 'this version' }
    if (-not $State.reachable) { return 'Could not reach GitHub to check for updates.' }
    if ($State.behind -and $State.release) { return "Version $($State.latestRef) is out (you have $have). Press ""Update""." }
    if ($State.behind) { return 'A newer version is available. Press "Update".' }
    if (-not $State.installed -and -not $State.release) { return 'The installed version is not recorded. Press "Update" to be sure you have the latest.' }
    "You have the latest version ($have)."
}

# ---------------------------------------------------------------------------------------------
# Automatic updates (settings in %LOCALAPPDATA%\media-stack\update.json; uninstall removes them)

function Get-UpdatePreferencePath { Join-Path (Get-MediaStackDataDir) 'update.json' }

function ConvertTo-PanelDate {
    # A saved time (round-trip text, or a date PowerShell 7 already parsed), or $null.
    param($Value)
    if ($Value -is [datetime]) { return $Value }
    $parsed = [datetime]::MinValue
    if ("$Value" -and [datetime]::TryParse("$Value", [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::RoundtripKind, [ref]$parsed)) { return $parsed }
    $null
}

function Get-UpdatePreference {
    $preference = [ordered]@{ auto = $true; checkedAt = ''; triedAt = ''; result = '' }
    $path = Get-UpdatePreferencePath
    if (Test-Path -LiteralPath $path -PathType Leaf) {
        try {
            $saved = ConvertFrom-Json -InputObject ([IO.File]::ReadAllText($path))
            foreach ($key in @($preference.Keys)) {
                if ($saved.PSObject.Properties[$key]) { $preference[$key] = $saved.$key }
            }
            $preference.auto = [bool]$preference.auto
        } catch {
            Write-MediaStackLog "update.json could not be read; using the defaults: $($_.Exception.Message)"
        }
    }
    $preference
}

function Set-UpdatePreference {
    param([hashtable]$Change)
    $preference = Get-UpdatePreference
    foreach ($key in $Change.Keys) { $preference[$key] = $Change[$key] }
    $path = Get-UpdatePreferencePath
    $null = New-Item -ItemType Directory -Force -Path (Split-Path $path -Parent)
    Write-Utf8NoBomFile $path (ConvertTo-Json -InputObject $preference -Compress)
}

function Test-AutoUpdateDue {
    <#
    Whether to look for a new release now: at most once a day, at night (02:00-06:00) or in the
    first half hour after the panel started (sign-in), so a computer that is off at night still
    gets updates, but never in the middle of an evening film. A failed try waits an hour.
    #>
    param([bool]$Auto, [datetime]$Now, $CheckedAt, $TriedAt, [datetime]$PanelStarted)
    if (-not $Auto) { return $false }
    if ($TriedAt -and ($Now - $TriedAt).TotalMinutes -lt 60) { return $false }
    if ($CheckedAt -and ($Now - $CheckedAt).TotalHours -lt 20) { return $false }
    ($Now.Hour -ge 2 -and $Now.Hour -lt 6) -or ($Now - $PanelStarted).TotalMinutes -lt 30
}

function Invoke-AutoUpdateTask {
    param($Task, [string]$Root)
    if ((Get-DockerState) -ne 'linux') { return Complete-PanelTask $Task $true 'Docker Desktop is not running; the update check waits.' }
    $state = Get-PanelUpdateState $Root
    if (-not $state.reachable) { return Complete-PanelTask $Task $true 'Could not reach GitHub; the update check tries again later.' }
    Set-UpdatePreference @{ checkedAt = (Get-Date).ToString('o') }
    # Only installs from a release update on their own; a branch install (testing) waits for a press.
    if (-not ($state.behind -and $state.release)) { return Complete-PanelTask $Task $true (Get-UpdateMessage $state) }
    Add-TaskLine $Task "Version $($state.latestRef) is out (you have $($state.installedRef)). Installing it; your settings, VPN file and library are kept."
    Invoke-UpdateTask $Task $Root
}

function Invoke-InstallerRef {
    <#
    Downloads install.ps1 of $Ref and runs it without questions (MEDIA_STACK_YES), leaving the
    panel to restart itself (MEDIA_STACK_PANEL_UPDATE). Environment variables are process-wide, so
    they are removed again; the action lock keeps other actions from starting meanwhile.
    Downloaded, Ok, Text.
    #>
    param($Task, [string]$Root, [string]$Ref)
    $dir = Get-MediaStackDataDir
    $installer = Join-Path $dir 'install-latest.ps1'
    $resultFile = Join-Path $dir 'install-result.json'
    Add-TaskLine $Task "Downloading the installer of $Ref."
    try {
        [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
        $bytes = (New-Object Net.WebClient).DownloadData("https://raw.githubusercontent.com/$PanelRepo/$Ref/install.ps1")
        [IO.File]::WriteAllBytes($installer, $bytes)
    } catch {
        return [pscustomobject]@{ Downloaded = $false; Ok = $false; Text = '' }
    }
    Remove-Item -LiteralPath $resultFile -Force -ErrorAction SilentlyContinue
    $updateLines = New-Object System.Collections.Generic.List[string]
    $updateTask = $Task
    $env:MEDIA_STACK_YES = '1'
    $env:MEDIA_STACK_PANEL_UPDATE = '1'
    $env:MEDIA_STACK_ROOT = $Root
    $env:MEDIA_STACK_RESULT_FILE = $resultFile
    try {
        $code = Invoke-NativeLine -FilePath (Get-WindowsPowerShellPath) -ArgumentList @('-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass', '-File', $installer) -OnLine {
            param($Line) $updateLines.Add($Line); Add-TaskLine $updateTask $Line
        }
    } finally {
        Remove-Item Env:MEDIA_STACK_YES, Env:MEDIA_STACK_PANEL_UPDATE, Env:MEDIA_STACK_ROOT, Env:MEDIA_STACK_RESULT_FILE -ErrorAction SilentlyContinue
        Remove-Item -LiteralPath $installer -Force -ErrorAction SilentlyContinue
    }
    $text = $updateLines -join "`n"
    $result = $null
    if (Test-Path -LiteralPath $resultFile) {
        try { $result = ConvertFrom-Json -InputObject ([IO.File]::ReadAllText($resultFile)) } catch { $result = $null }
        Remove-Item -LiteralPath $resultFile -Force -ErrorAction SilentlyContinue
    }
    $ok = if ($result) { "$($result.result)" -eq 'ok' } else { $code -eq 0 -and $text -match '(?m)^\s*Done\b' }
    [pscustomobject]@{ Downloaded = $true; Ok = [bool]$ok; Text = $text }
}

function Invoke-UpdateTask {
    # Installs what Update follows; when that fails, puts the release that was installed back.
    param($Task, [string]$Root)
    if (-not (Test-PanelDocker $Task)) { return }
    $previous = Get-InstalledRef $Root
    $target = Get-PanelUpdateRef $Root
    $stamp = Get-Date -Format 'yyyy-MM-dd HH:mm'
    $run = Invoke-InstallerRef $Task $Root $target
    if ($run.Ok) {
        Set-UpdatePreference @{ result = "$stamp`: updated to $target." }
        $Task.RestartPanel = $true
        return Complete-PanelTask $Task $true "Updated to $target. This page reloads itself in a moment."
    }
    if (-not $run.Downloaded) {
        Set-UpdatePreference @{ result = "$stamp`: the update to $target could not be downloaded." }
        return Complete-PanelTask $Task $false 'The update could not be downloaded.' 'Check that this computer is online, then press "Update" again.'
    }
    $plain = ConvertTo-PlainError $run.Text
    if ((ConvertTo-ReleaseVersion $previous) -and $previous -ne $target) {
        Add-TaskLine $Task "The update to $target did not finish. Putting $previous back."
        $back = Invoke-InstallerRef $Task $Root $previous
        if ($back.Ok) {
            Set-UpdatePreference @{ result = "$stamp`: the update to $target failed, so $previous was put back." }
            $Task.RestartPanel = $true
            return Complete-PanelTask $Task $false "The update to $target did not finish, so $previous was put back and works as before." 'Nothing to do now; it tries again tomorrow. If this keeps happening, press "Download support file" and send the file to whoever set this up.'
        }
    }
    Set-UpdatePreference @{ result = "$stamp`: the update to $target did not finish." }
    if (-not $plain) { $plain = 'Press "Update" again. If it fails again, press "Download support file" and send the file to whoever set this up.' }
    Complete-PanelTask $Task $false 'The update did not finish.' $plain
}

function Invoke-UninstallTask {
    param($Task, [string]$Root)
    $sink = New-TaskSink $Task
    if ((Get-DockerState) -ne 'linux') {
        $start = Start-DockerDesktop -OnLine $sink
        if (-not $start.Ok) { return Complete-PanelTask $Task $false "Docker Desktop must run to remove the apps. $($start.Message)" $start.Next }
    }
    $uninstaller = Join-Path $Root 'uninstall.ps1'
    if (-not (Test-Path -LiteralPath $uninstaller -PathType Leaf)) {
        return Complete-PanelTask $Task $false 'The uninstaller is missing from the install folder.' "Open PowerShell and run: irm https://raw.githubusercontent.com/$PanelRepo/$PanelRef/uninstall.ps1 | iex"
    }
    # Copies outside the install folder, because the uninstaller deletes that folder. The name does
    # not match the temp patterns uninstall.ps1 cleans up.
    $work = Join-Path ([IO.Path]::GetTempPath()) ('media-stack-uninstall-' + [guid]::NewGuid().ToString('N'))
    $null = New-Item -ItemType Directory -Force -Path $work
    Copy-Item -LiteralPath $uninstaller -Destination $work
    Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'common.ps1') -Destination $work
    Copy-Item -LiteralPath $PSCommandPath -Destination $work
    Add-TaskLine $Task 'Starting the uninstaller. It keeps going after this page stops.'
    Start-MediaStackUninstall -Root $Root -WorkDir $work
    $progress = Join-Path $work 'progress.log'
    $offset = 0
    $deadline = (Get-Date).AddMinutes(30)
    while ((Get-Date) -lt $deadline) {
        Start-Sleep -Seconds 1
        if (-not (Test-Path -LiteralPath $progress)) { continue }
        $text = Read-SharedText $progress $offset
        $complete = $text.LastIndexOf("`n")
        if ($complete -lt 0) { continue }
        foreach ($line in $text.Substring(0, $complete) -split "`n") {
            if ($line -eq 'MEDIA_STACK_UNINSTALL_FINISHED') { return Complete-PanelTask $Task $true 'The media stack is removed.' }
            Add-TaskLine $Task $line
        }
        $offset += [Text.Encoding]::UTF8.GetByteCount($text.Substring(0, $complete + 1))
    }
    Complete-PanelTask $Task $false 'The uninstaller is taking very long.' 'Restart the computer and check whether the Media Stack icon is gone.'
}

function Read-SharedText {
    # Text of $Path from byte $Offset, while another process may still be appending to it.
    param([string]$Path, [long]$Offset)
    $stream = [IO.File]::Open($Path, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::ReadWrite -bor [IO.FileShare]::Delete)
    try {
        $null = $stream.Seek($Offset, [IO.SeekOrigin]::Begin)
        (New-Object IO.StreamReader -ArgumentList $stream, (New-Object Text.UTF8Encoding $false)).ReadToEnd()
    } finally {
        $stream.Dispose()
    }
}

function Start-MediaStackUninstall {
    # Starts Invoke-MediaStackUninstall in a hidden process of its own that outlives the panel.
    param([string]$Root, [string]$WorkDir)
    $quote = { param($Text) "'" + ($Text -replace "'", "''") + "'" }
    $command = '$PanelNoRun = $true; . {0}; Invoke-MediaStackUninstall -Root {1} -WorkDir {2}' -f (& $quote (Join-Path $WorkDir 'panel.ps1')), (& $quote $Root), (& $quote $WorkDir)
    $encoded = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($command))
    Start-Process -FilePath (Get-WindowsPowerShellPath) -WindowStyle Hidden -WorkingDirectory ([IO.Path]::GetTempPath()) `
        -ArgumentList "-NoProfile -NonInteractive -ExecutionPolicy Bypass -WindowStyle Hidden -EncodedCommand $encoded"
}

function Invoke-MediaStackUninstall {
    <#
    Runs in the detached process from Start-MediaStackUninstall: uninstall.ps1 without questions
    (Docker Desktop is kept), then the panel's Run key, shortcuts and logs, then opens a page that
    lists what was kept. Progress goes to progress.log, which the panel shows while it still runs.
    #>
    param([string]$Root, [string]$WorkDir)
    $progress = Join-Path $WorkDir 'progress.log'
    $utf8 = New-Object Text.UTF8Encoding $false
    $say = { param($Line) [IO.File]::AppendAllText($progress, "$Line`n", $utf8) }
    $library = (Read-MediaStackEnv $Root)['DATA_DIR']
    if ($library) { $library = $library -replace '/', '\' }
    $env:MEDIA_STACK_YES = '1'
    $env:MEDIA_STACK_ROOT = $Root
    & $say 'Removing the apps, their settings and the install folder.'
    $removeLines = New-Object System.Collections.Generic.List[string]
    $code = Invoke-NativeLine -FilePath (Get-WindowsPowerShellPath) -ArgumentList @('-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass', '-File', (Join-Path $WorkDir 'uninstall.ps1')) -OnLine {
        param($Line) $removeLines.Add($Line); & $say $Line
    }
    & $say 'Removing the panel, its shortcuts and its logs. This page stops now.'
    Unregister-MediaStackPanel
    $problem = @()
    if ($code -ne 0 -or ($removeLines -match 'could not be removed|Refusing|Nothing was removed')) {
        $problem = @($removeLines | Where-Object { $_ -match '\S' } | Select-Object -Last 15)
    }
    $page = Join-Path $WorkDir 'removed.html'
    Write-Utf8NoBomFile $page (Get-RemovedPage -Library $library -Problem $problem)
    & $say 'MEDIA_STACK_UNINSTALL_FINISHED'
    Start-Process -FilePath $page
    Start-Sleep -Seconds 5
    foreach ($name in 'uninstall.ps1', 'common.ps1', 'panel.ps1', 'progress.log') {
        Remove-Item -LiteralPath (Join-Path $WorkDir $name) -Force -ErrorAction SilentlyContinue
    }
}

function Invoke-PanelTask {
    # Entry point inside a runspace. Every outcome ends with Done set and a message.
    param($Task, [string]$Root, [string]$Name, [hashtable]$Option = @{})
    try {
        $sink = New-TaskSink $Task
        switch ($Name) {
            'status' { Complete-PanelTask $Task $true 'ok' '' (Get-PanelState $Root) }
            'start-docker' {
                $start = Start-DockerDesktop -OnLine $sink
                Complete-PanelTask $Task $start.Ok $start.Message $start.Next
            }
            'logon' {
                $start = Start-DockerDesktop -OnLine $sink
                if (-not $start.Ok) { return Complete-PanelTask $Task $false $start.Message $start.Next }
                if (-not (Wait-PanelVpn $Task $Root)) { return }
                $null = Repair-StaleVpnDependent $Task $Root
                $up = Invoke-ComposeStep $Task $Root @('up', '-d', '--remove-orphans')
                if (-not $up.Ok) { return Complete-ComposeFailure $Task $Root $up.Text }
                Complete-SetupTail $Task $Root 'The apps are running.'
            }
            'setup' {
                if (-not (Test-PanelDocker $Task)) { return }
                if (-not (Wait-PanelVpn $Task $Root)) { return }
                $null = Repair-StaleVpnDependent $Task $Root
                Add-TaskLine $Task 'Starting and connecting the apps. This can take a few minutes.'
                $up = Invoke-ComposeStep $Task $Root @('up', '-d', '--remove-orphans')
                if (-not $up.Ok) { return Complete-ComposeFailure $Task $Root $up.Text }
                Add-TaskLine $Task 'Applying quality profiles.'
                $sync = Invoke-ComposeStep $Task $Root @('exec', '-T', 'recyclarr', 'recyclarr', 'sync')
                if (-not $sync.Ok) { Add-TaskLine $Task 'Quality profiles were not applied this time; they retry daily.' }
                Complete-SetupTail $Task $Root 'Setup finished.'
            }
            'restart' {
                if (-not (Test-PanelDocker $Task)) { return }
                $stop = Invoke-ComposeStep $Task $Root @('stop')
                if (-not $stop.Ok) { return Complete-PanelTask $Task $false 'The apps could not be stopped.' (ConvertTo-PlainError $stop.Text) }
                if (-not (Wait-PanelVpn $Task $Root)) { return }
                $up = Invoke-ComposeStep $Task $Root @('up', '-d', '--remove-orphans')
                if (-not $up.Ok) { return Complete-ComposeFailure $Task $Root $up.Text }
                Complete-SetupTail $Task $Root 'Everything restarted.'
            }
            'reconnect' {
                if (-not (Test-PanelDocker $Task)) { return }
                if (-not (Repair-VpnDependent $Task $Root -Force)) { return Complete-PanelTask $Task $false 'Reconnecting failed.' 'Press "Restart everything".' }
                Complete-SetupTail $Task $Root 'Reconnected.'
            }
            'vpn-replace' {
                if (-not (Test-PanelDocker $Task)) { return }
                $dir = Join-Path (Join-Path $Root 'gluetun') 'wireguard'
                $null = New-Item -ItemType Directory -Force -Path $dir
                $temporary = Join-Path $dir 'wg0.conf.new'
                Write-Utf8NoBomFile $temporary $Option.Text
                Move-Item -LiteralPath $temporary -Destination (Join-Path $dir 'wg0.conf') -Force
                $server = if ($Option.Server) { " (server $($Option.Server))" } else { '' }
                Add-TaskLine $Task "Saved the new VPN file$server. Restarting the VPN and the apps behind it."
                $deps = @(Get-VpnDependentName (Get-ContainerRow))
                # The VPN first, on its own: a brand-new Mullvad key can take minutes to work.
                $up = Invoke-ComposeStep $Task $Root @('up', '-d', '--force-recreate', 'gluetun')
                if (-not $up.Ok) { return Complete-ComposeFailure $Task $Root $up.Text }
                if (-not (Wait-PanelVpn $Task $Root)) { return }
                $up = Invoke-ComposeStep $Task $Root (@('up', '-d', '--force-recreate', '--no-deps') + $deps)
                if (-not $up.Ok) { return Complete-ComposeFailure $Task $Root $up.Text }
                $up = Invoke-ComposeStep $Task $Root @('up', '-d', '--remove-orphans')
                if (-not $up.Ok) { return Complete-ComposeFailure $Task $Root $up.Text }
                Complete-SetupTail $Task $Root 'The new VPN file is in use.'
            }
            'update' { Invoke-UpdateTask $Task $Root }
            'uninstall' { Invoke-UninstallTask $Task $Root }
            'vpn' {
                if (-not (Test-PanelDocker $Task)) { return }
                $vpn = Get-VpnCheck $Root
                Complete-PanelTask $Task $vpn.Ok $vpn.Text $vpn.Next $vpn
            }
            'logs' {
                if (-not (Test-PanelDocker $Task)) { return }
                $logs = Get-ComposeLog $Root $Option.Service $Option.Lines
                foreach ($line in $logs.Lines) { Add-TaskLine $Task $line }
                $label = Get-ServiceLabel $Option.Service
                if ($logs.Code -ne 0) { return Complete-PanelTask $Task $false "Could not read the log of $label." (ConvertTo-PlainError $logs.Text) }
                Complete-PanelTask $Task $true "The last $($Option.Lines) lines of $label."
            }
            'sites' {
                if (-not (Test-PanelDocker $Task)) { return }
                $sites = Invoke-SitesScript $Task $Root 'list'
                if (-not $sites) { return Complete-PanelTask $Task $false 'Could not ask Prowlarr about the search sites.' 'Check that the status above says Working for Search sites, then try again.' }
                $view = Get-SitesMessage $sites
                Complete-PanelTask $Task ($view.tone -ne 'bad') $view.text $view.next $view
            }
            'retry-sites' {
                if (-not (Test-PanelDocker $Task)) { return }
                Add-TaskLine $Task 'Asking each switched-off search site again. This can take a minute per site.'
                $sites = Invoke-SitesScript $Task $Root 'retry'
                if (-not $sites) { return Complete-PanelTask $Task $false 'Could not ask Prowlarr about the search sites.' 'Press "Re-run setup", then try again.' }
                $view = Get-SitesMessage $sites
                Complete-PanelTask $Task ($view.tone -ne 'bad') $view.text $view.next $view
            }
            'version' {
                $state = Get-PanelUpdateState $Root
                Complete-PanelTask $Task $state.reachable (Get-UpdateMessage $state) '' $state
            }
            'auto-update' { Invoke-AutoUpdateTask $Task $Root }
            'bundle' { Invoke-BundleTask $Task $Root }
            'watch' { Invoke-VpnWatch $Task $Root }
            default { Complete-PanelTask $Task $false "Unknown task $Name." }
        }
    } catch {
        Write-MediaStackLog "Task $Name failed: $($_.Exception.Message) $($_.ScriptStackTrace)" -Secret $Task.Secrets
        Complete-PanelTask $Task $false "Something went wrong: $($_.Exception.Message)" 'Try again. If it keeps happening, press "Download support file" and send the file to whoever set this up.'
    } finally {
        if (-not $Task.Message) { $Task.Message = 'Stopped without a result.' }
        $Task.Ended = Get-Date
        $Task.Done = $true
    }
}

function Invoke-BundleTask {
    param($Task, [string]$Root)
    $parts = New-Object System.Collections.Generic.List[string]
    $parts.Add('Media stack support file. Passwords, keys and the VPN file are not included.')
    $parts.Add("Made: $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss zzz')")
    $parts.Add("Panel version: $PanelVersion; installed commit: $(Get-InstalledCommit $Root)")
    $parts.Add("Windows: $([Environment]::OSVersion.VersionString); PowerShell $($PSVersionTable.PSVersion)")
    $parts.Add("Docker Desktop: $(Get-DockerDesktopVersion); state: $(Get-DockerState)")
    $parts.Add("Disk: $(ConvertTo-Json -InputObject (Get-DiskReport $Root) -Compress)")
    foreach ($command in @(@('version'), @('compose', 'ps', '-a'), @('compose', 'logs', '--no-color', '--tail', '200'))) {
        $title = 'docker ' + ($command -join ' ')
        Add-TaskLine $Task "Collecting: $title"
        Push-Location -LiteralPath $Root
        try { $out = Invoke-NativeCapture -FilePath docker -ArgumentList $command } finally { Pop-Location }
        $parts.Add("`n===== $title (exit code $($out.Code)) =====")
        $parts.Add($out.Text)
    }
    $log = Join-Path (Join-Path (Get-MediaStackDataDir) 'logs') 'panel.log'
    if (Test-Path -LiteralPath $log) {
        $parts.Add("`n===== panel log (last 200 lines) =====")
        $parts.Add((Get-Content -LiteralPath $log -Tail 200) -join "`n")
    }
    $text = ConvertTo-RedactedText ($parts -join "`n") $Task.Secrets
    $Task.Download = [ordered]@{ text = $text; fileName = "media-stack-support-$(Get-Date -Format 'yyyyMMdd-HHmm').txt" }
    Complete-PanelTask $Task $true 'The support file is ready. Send it to whoever set this up.'
}

# ---------------------------------------------------------------------------------------------
# Server

function New-PanelState {
    param([string]$Root, [int]$Port, [string]$Token)
    @{
        Root = $Root; Port = $Port; Token = $Token; Dir = $PSScriptRoot
        Files = @((Join-Path $PSScriptRoot 'common.ps1'), (Join-Path $PSScriptRoot 'panel.ps1'))
        Secrets = @(Get-MediaStackSecret $Root); Jobs = @{}; Action = $null; StatusJob = $null; Status = $null
        StatusAt = $null; Pool = $null; Quit = $false; Restart = $false; RestartAt = $null
        WatchJob = $null; WatchAt = (Get-Date); StartedAt = (Get-Date); AutoAt = (Get-Date)
    }
}

function Test-PanelBusy {
    param($Panel)
    [bool]($Panel.Action -and -not $Panel.Action.Task.Done)
}

function Start-PanelJob {
    param($Panel, [string]$Name, [string]$Kind, [hashtable]$Option = @{})
    $title = if ($PanelActions.Contains($Name)) { $PanelActions[$Name] } else { $PanelReads[$Name] }
    $task = [hashtable]::Synchronized(@{
            Id = [guid]::NewGuid().ToString('N').Substring(0, 16); Name = $Name; Kind = $Kind; Title = $title
            Lines = [Collections.ArrayList]::Synchronized((New-Object Collections.ArrayList))
            Done = $false; Ok = $false; Message = ''; Next = ''; Result = $null; Download = $null; RestartPanel = $false
            Secrets = $Panel.Secrets; Started = (Get-Date); Ended = $null
        })
    $powershell = [powershell]::Create()
    $powershell.RunspacePool = $Panel.Pool
    $null = $powershell.AddScript($PanelJobScript).AddArgument($Panel.Files).AddArgument($task).AddArgument($Panel.Root).AddArgument($Name).AddArgument($Option)
    $job = @{ Id = $task.Id; Task = $task; PowerShell = $powershell; Handle = $powershell.BeginInvoke(); Collected = $false }
    $Panel.Jobs[$task.Id] = $job
    if ($Kind -eq 'action') { Write-MediaStackLog "Started: $title" }
    $job
}

function Get-PanelTaskView {
    param($Job, [int]$From)
    $task = $Job.Task
    [Threading.Monitor]::Enter($task.Lines.SyncRoot)
    try {
        $count = $task.Lines.Count
        $start = [Math]::Min([Math]::Max($From, 0), $count)
        $take = [Math]::Min($count - $start, 2000)
        $lines = @($task.Lines.GetRange($start, $take).ToArray())
    } finally {
        [Threading.Monitor]::Exit($task.Lines.SyncRoot)
    }
    $done = [bool]$task.Done -and ($start + $take) -ge $count
    [ordered]@{
        id = $task.Id; name = $task.Name; title = $task.Title; lines = $lines; next = $start + $take
        done = $done; ok = [bool]$task.Ok; message = $(if ($done) { $task.Message } else { '' })
        nextStep = $(if ($done) { $task.Next } else { '' }); result = $(if ($done) { $task.Result } else { $null })
        download = [bool]$task.Download; restarting = [bool]$task.RestartPanel
    }
}

function Get-PanelActionView {
    param($Panel)
    if (-not $Panel.Action) { return $null }
    $task = $Panel.Action.Task
    [ordered]@{ id = $task.Id; name = $task.Name; title = $task.Title; done = [bool]$task.Done }
}

function ConvertFrom-PanelJson {
    param([byte[]]$Body)
    try { ConvertFrom-Json -InputObject ([Text.Encoding]::UTF8.GetString($Body)) } catch { $null }
}

function Get-PanelFolder {
    # A folder the page may open in Explorer, by name only: library, downloads or install.
    param([string]$Root, [string]$Name)
    $library = (Read-MediaStackEnv $Root)['DATA_DIR']
    if ($library) { $library = $library -replace '/', '\' }
    switch ($Name) {
        'library' { if ($library) { return $library } }
        'downloads' { if ($library) { return (Join-Path $library 'torrents') } }
        'install' { return $Root }
    }
    $null
}

function Get-PanelAppPort {
    param($Settings, [string]$Name)
    $value = "$($Settings[$Name.ToUpper() + '_PORT'])"
    if ($value -match '^\d{2,5}$') { return [int]$value }
    $PanelApps[$Name]
}

function Get-PanelAppUrl {
    # Each app's address, in install.ps1's order: https://<app>.<domain> when HTTPS is on,
    # http://<app>.localhost when Caddy is in the compose file, else http://localhost:<port>.
    param($Settings, [bool]$Caddy)
    $urls = [ordered]@{}
    $httpPort = "$($Settings['HTTP_PORT'])"
    $httpsPort = "$($Settings['HTTPS_PORT'])"
    foreach ($name in $PanelApps.Keys) {
        $urls[$name] = if ($Settings['HTTPS_DOMAIN'] -match '^[A-Za-z0-9.-]+$') {
            "https://$name.$($Settings['HTTPS_DOMAIN'])" + $(if ($httpsPort -match '^\d+$' -and $httpsPort -ne '443') { ":$httpsPort" })
        } elseif ($Caddy) {
            "http://$name.localhost" + $(if ($httpPort -match '^\d+$' -and $httpPort -ne '80') { ":$httpPort" })
        } else {
            "http://localhost:$(Get-PanelAppPort $Settings $name)"
        }
    }
    $urls
}

function Test-PanelCaddy {
    param([string]$Root)
    $compose = Join-Path $Root 'docker-compose.yml'
    (Test-Path -LiteralPath $compose -PathType Leaf) -and ((Get-Content -LiteralPath $compose -Raw) -match '(?m)^  caddy:')
}

function Get-PanelInfo {
    param($Panel)
    $settings = Read-MediaStackEnv $Panel.Root
    $lan = @()
    if ("$($settings['JELLYFIN_BIND'])" -notmatch '^127\.') { $lan = @(Get-LanIPv4) }
    $library = if ($settings['DATA_DIR']) { $settings['DATA_DIR'] -replace '/', '\' } else { '' }
    [ordered]@{
        user = $(if ($settings['JELLYFIN_USER']) { $settings['JELLYFIN_USER'] } else { 'admin' })
        hasPassword = [bool]$settings['JELLYFIN_PASSWORD']
        viewer = $(if ($settings['JELLYFIN_VIEWER_USER']) { $settings['JELLYFIN_VIEWER_USER'] } else { 'tv' })
        hasViewerPassword = [bool]$settings['JELLYFIN_VIEWER_PASSWORD']
        autoUpdate = (Get-UpdatePreference).auto
        updateResult = "$((Get-UpdatePreference).result)"
        passwordFile = (Join-Path $Panel.Root '.env')
        library = $library; root = $Panel.Root
        lan = @($lan | ForEach-Object { "http://${_}:$(Get-PanelAppPort $settings 'jellyfin')" })
        apps = (Get-PanelAppUrl $settings (Test-PanelCaddy $Panel.Root))
        services = @($PanelServices.Keys | ForEach-Object { [ordered]@{ name = $_; label = $PanelServices[$_] } })
        version = $PanelVersion
    }
}

function Start-PanelAction {
    # Starts a state-changing task, one at a time. Returns a response.
    param($Panel, [string]$Name, [hashtable]$Option = @{})
    if (Test-PanelBusy $Panel) {
        return New-PanelResponse 409 ([ordered]@{ error = "Please wait until ""$($Panel.Action.Task.Title)"" has finished."; task = $Panel.Action.Id })
    }
    $Panel.Action = Start-PanelJob $Panel $Name 'action' $Option
    New-PanelResponse 202 ([ordered]@{ task = $Panel.Action.Id })
}

function Invoke-PanelRequest {
    # Routes one checked request to its handler and returns a response table.
    param($Panel, $Request, [bool]$Loopback = $true)
    $problem = Test-PanelRequest -Request $Request -Port $Panel.Port -Token $Panel.Token -Loopback $Loopback
    if ($problem) { return New-PanelResponse $problem.Status ([ordered]@{ error = $problem.Text }) }
    $route = Get-PanelRoute $Request.Method $Request.Path
    if ($route.Status -eq 404) { return New-PanelResponse 404 ([ordered]@{ error = 'Not found.' }) }
    if ($route.Status -eq 405) { return New-PanelResponse 405 ([ordered]@{ error = 'Method not allowed.' }) }
    $files = @{
        page = 'index.html', 'text/html; charset=utf-8'; css = 'panel.css', 'text/css; charset=utf-8'
        js = 'panel.js', 'text/javascript; charset=utf-8'; gull = 'gull.svg', 'image/svg+xml'
    }
    switch ($route.Name) {
        { $files.ContainsKey($_) } {
            $path = Join-Path $Panel.Dir $files[$_][0]
            if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { return New-PanelResponse 404 ([ordered]@{ error = 'Not found.' }) }
            return New-PanelResponse 200 ([IO.File]::ReadAllBytes($path)) $files[$_][1]
        }
        'favicon' { return New-PanelResponse 204 $null }
        'hello' { return New-PanelResponse 200 ([ordered]@{ app = 'media-stack-panel'; version = $PanelVersion }) }
        'status' {
            if (-not $Panel.StatusJob -and $Panel.Pool -and (-not $Panel.StatusAt -or ((Get-Date) - $Panel.StatusAt).TotalSeconds -ge 4)) {
                $Panel.StatusJob = Start-PanelJob $Panel 'status' 'status'
            }
            return New-PanelResponse 200 ([ordered]@{ status = $Panel.Status; checking = [bool]$Panel.StatusJob; action = (Get-PanelActionView $Panel) })
        }
        'info' { return New-PanelResponse 200 (Get-PanelInfo $Panel) }
        'reveal' {
            $body = ConvertFrom-PanelJson $Request.Body
            $viewer = "$($body.who)" -eq 'viewer'
            $setting = if ($viewer) { 'JELLYFIN_VIEWER_PASSWORD' } else { 'JELLYFIN_PASSWORD' }
            Write-MediaStackLog "The Jellyfin $(if ($viewer) { 'TV' } else { 'admin' }) password was shown on the page."
            return New-PanelResponse 200 ([ordered]@{ password = "$((Read-MediaStackEnv $Panel.Root)[$setting])" })
        }
        'task' {
            $id = "$($Request.Query['id'])"
            $from = 0
            if ($id -notmatch '^[0-9a-f]{16}$' -or -not $Panel.Jobs.ContainsKey($id) -or -not [int]::TryParse("$($Request.Query['from'])", [ref]$from)) {
                return New-PanelResponse 404 ([ordered]@{ error = 'This task is no longer known. Reload the page.' })
            }
            return New-PanelResponse 200 (Get-PanelTaskView $Panel.Jobs[$id] $from)
        }
        'bundle' {
            $id = "$($Request.Query['id'])"
            $job = if ($id -match '^[0-9a-f]{16}$') { $Panel.Jobs[$id] } else { $null }
            if (-not $job -or -not $job.Task.Download) { return New-PanelResponse 404 ([ordered]@{ error = 'Make the support file first.' }) }
            $download = $job.Task.Download
            return New-PanelResponse 200 $download.text 'text/plain; charset=utf-8' @{ 'Content-Disposition' = "attachment; filename=""$($download.fileName)""" }
        }
        'action' {
            $body = ConvertFrom-PanelJson $Request.Body
            $name = "$($body.name)"
            if ($name -notin 'start-docker', 'setup', 'restart', 'reconnect', 'update', 'retry-sites', 'uninstall') {
                return New-PanelResponse 400 ([ordered]@{ error = 'Unknown action.' })
            }
            if ($name -eq 'uninstall' -and "$($body.confirm)" -cne 'REMOVE') {
                return New-PanelResponse 400 ([ordered]@{ error = 'Type REMOVE to confirm.' })
            }
            return Start-PanelAction $Panel $name
        }
        'read' {
            $body = ConvertFrom-PanelJson $Request.Body
            $name = "$($body.name)"
            if ($name -notin 'vpn', 'logs', 'bundle', 'sites', 'version') { return New-PanelResponse 400 ([ordered]@{ error = 'Unknown request.' }) }
            $option = @{}
            if ($name -eq 'logs') {
                $lines = 0
                if (-not $PanelServices.Contains("$($body.service)") -or -not [int]::TryParse("$($body.lines)", [ref]$lines) -or $lines -lt 1 -or $lines -gt 2000) {
                    return New-PanelResponse 400 ([ordered]@{ error = 'Pick an app and a number of lines from the lists.' })
                }
                $option = @{ Service = "$($body.service)"; Lines = $lines }
            }
            $active = @($Panel.Jobs.Values | Where-Object { $_.Task.Kind -eq 'read' -and -not $_.Task.Done })
            # The same question already being answered (the page asks for the VPN and sites on load).
            $same = $active | Where-Object { $_.Task.Name -eq $name -and $name -ne 'logs' } | Select-Object -First 1
            if ($same) { return New-PanelResponse 202 ([ordered]@{ task = $same.Id }) }
            if ($active.Count -ge 4) { return New-PanelResponse 429 ([ordered]@{ error = 'The panel is busy. Try again in a moment.' }) }
            return New-PanelResponse 202 ([ordered]@{ task = (Start-PanelJob $Panel $name 'read' $option).Id })
        }
        'settings' {
            $body = ConvertFrom-PanelJson $Request.Body
            if (-not $body -or -not $body.PSObject.Properties['autoUpdate'] -or $body.autoUpdate -isnot [bool]) {
                return New-PanelResponse 400 ([ordered]@{ error = 'Unknown setting.' })
            }
            Set-UpdatePreference @{ auto = [bool]$body.autoUpdate }
            Write-MediaStackLog "Automatic updates turned $(if ($body.autoUpdate) { 'on' } else { 'off' })."
            return New-PanelResponse 200 ([ordered]@{ autoUpdate = [bool]$body.autoUpdate })
        }
        'open-folder' {
            $body = ConvertFrom-PanelJson $Request.Body
            $folder = Get-PanelFolder $Panel.Root "$($body.folder)"
            if (-not $folder) { return New-PanelResponse 400 ([ordered]@{ error = 'Unknown folder.' }) }
            if (-not (Test-Path -LiteralPath $folder -PathType Container)) { return New-PanelResponse 400 ([ordered]@{ error = "The folder $folder does not exist yet. Press ""Re-run setup"" on the Fix problems page." }) }
            try {
                # The path comes from .env, never from the request; quoted because it may hold spaces.
                Start-Process -FilePath 'explorer.exe' -ArgumentList ('"{0}"' -f $folder)
            } catch {
                return New-PanelResponse 400 ([ordered]@{ error = "Could not open the folder. Open File Explorer and go to $folder." })
            }
            return New-PanelResponse 200 ([ordered]@{ opened = $folder })
        }
        'vpn-file' {
            if (Test-PanelBusy $Panel) { return Start-PanelAction $Panel 'vpn-replace' }
            try {
                $upload = Read-MullvadUpload -Bytes $Request.Body -ServerFilter "$($Request.Headers['X-Server-Filter'])"
            } catch {
                return New-PanelResponse 400 ([ordered]@{ error = $_.Exception.Message })
            }
            return Start-PanelAction $Panel 'vpn-replace' @{ Text = $upload.Text; Server = $upload.Server }
        }
    }
    New-PanelResponse 404 ([ordered]@{ error = 'Not found.' })
}

function Invoke-PanelConnection {
    param($Panel, [Net.Sockets.TcpClient]$Client)
    $method = '-'
    $path = '-'
    $status = 0
    try {
        $Client.ReceiveTimeout = 10000
        $Client.SendTimeout = 10000
        $stream = $Client.GetStream()
        $remote = $Client.Client.RemoteEndPoint
        $loopback = $null -ne $remote -and [Net.IPAddress]::IsLoopback($remote.Address)
        $request = Read-HttpRequest $stream
        if ($null -eq $request) { return }
        if ($request.Error) {
            $response = New-PanelResponse $request.Error ([ordered]@{ error = 'Bad request.' })
        } else {
            $method = $request.Method
            $path = $request.Path
            try {
                $response = Invoke-PanelRequest -Panel $Panel -Request $request -Loopback $loopback
            } catch {
                Write-MediaStackLog "Error in $method ${path}: $($_.Exception.Message) $($_.ScriptStackTrace)" -Secret $Panel.Secrets
                $response = New-PanelResponse 500 ([ordered]@{ error = 'The panel hit an unexpected problem; it is in the log.' })
            }
        }
        $status = $response.Status
        $bytes = ConvertTo-HttpMessage $response
        $stream.Write($bytes, 0, $bytes.Length)
        $stream.Flush()
    } catch {
        Write-MediaStackLog "Connection problem: $($_.Exception.Message)"
    } finally {
        $Client.Close()
    }
    if ($path -notin '/api/status', '/api/task', '-' -or $status -ge 400) { Write-MediaStackLog "$method $path $status" }
}

function Update-PanelHousekeeping {
    param($Panel)
    $now = Get-Date
    foreach ($id in @($Panel.Jobs.Keys)) {
        $job = $Panel.Jobs[$id]
        if (-not $job.Collected -and $job.Handle.IsCompleted) {
            try {
                $null = $job.PowerShell.EndInvoke($job.Handle)
            } catch {
                if (-not $job.Task.Message) { $job.Task.Message = "Stopped: $($_.Exception.Message)" }
            }
            $job.Task.Done = $true
            if (-not $job.Task.Ended) { $job.Task.Ended = $now }
            $job.PowerShell.Dispose()
            $job.Collected = $true
            if ($job.Task.Kind -eq 'action') {
                Write-MediaStackLog "Finished: $($job.Task.Title): $(if ($job.Task.Ok) { 'ok' } else { 'failed' }): $($job.Task.Message) $($job.Task.Next)" -Secret $Panel.Secrets
                if ($job.Task.RestartPanel) { $Panel.RestartAt = $now.AddSeconds(4) }
                if ($job.Task.Name -eq 'vpn-replace') { $Panel.Secrets = @(Get-MediaStackSecret $Panel.Root) }
            }
        }
        $isAction = $Panel.Action -and $Panel.Action.Id -eq $id
        if ($job.Collected -and -not $isAction -and ($now - $job.Task.Ended).TotalMinutes -gt 15) { $Panel.Jobs.Remove($id) }
    }
    $statusJob = $Panel.StatusJob
    if ($statusJob) {
        if ($statusJob.Collected) {
            if ($statusJob.Task.Ok) { $Panel.Status = $statusJob.Task.Result }
            $Panel.StatusAt = $now
            $Panel.StatusJob = $null
            $Panel.Jobs.Remove($statusJob.Id)
        } elseif (($now - $statusJob.Task.Started).TotalSeconds -gt 90) {
            # Docker hangs now and then while it starts; give up on this check and try a new one.
            try { $null = $statusJob.PowerShell.BeginStop($null, $null) } catch { $null = $_ }
            $Panel.StatusJob = $null
            $Panel.StatusAt = $now
        }
    }
    # About once a minute, while no action runs: reconnect apps a VPN restart left without network.
    $watchJob = $Panel.WatchJob
    if ($watchJob) {
        if ($watchJob.Collected -or ($now - $watchJob.Task.Started).TotalMinutes -gt 5) {
            if (-not $watchJob.Collected) { try { $null = $watchJob.PowerShell.BeginStop($null, $null) } catch { $null = $_ } }
            $Panel.Jobs.Remove($watchJob.Id)
            $Panel.WatchJob = $null
            $Panel.WatchAt = $now
        }
    } elseif ($Panel.Pool -and -not (Test-PanelBusy $Panel) -and -not $Panel.RestartAt -and ($now - $Panel.WatchAt).TotalSeconds -ge 60) {
        $Panel.WatchJob = Start-PanelJob $Panel 'watch' 'watch'
    }
    # Automatic updates: looked at once a minute; Test-AutoUpdateDue says when to actually check.
    if ($Panel.Pool -and -not $Panel.WatchJob -and -not (Test-PanelBusy $Panel) -and -not $Panel.RestartAt -and ($now - $Panel.AutoAt).TotalSeconds -ge 60) {
        $Panel.AutoAt = $now
        $preference = Get-UpdatePreference
        # Only installs from a release update on their own (a branch install is someone testing).
        $release = [bool](ConvertTo-ReleaseVersion (Get-InstalledRef $Panel.Root))
        if ($release -and (Test-AutoUpdateDue $preference.auto $now (ConvertTo-PanelDate $preference.checkedAt) (ConvertTo-PanelDate $preference.triedAt) $Panel.StartedAt)) {
            Set-UpdatePreference @{ triedAt = $now.ToString('o') }
            $Panel.Action = Start-PanelJob $Panel 'auto-update' 'action'
        }
    }
    if ($Panel.RestartAt -and $now -ge $Panel.RestartAt -and -not (Test-PanelBusy $Panel)) {
        $Panel.Quit = $true
        $Panel.Restart = $true
    }
}

function Start-PanelServer {
    param([string]$Root, [int]$Port, [switch]$Logon)
    try { [Console]::OutputEncoding = New-Object Text.UTF8Encoding $false } catch { $null = $_ }
    # Never stand inside the install folder: the uninstaller deletes it while the panel runs.
    Set-Location -LiteralPath ([IO.Path]::GetTempPath())
    [Environment]::CurrentDirectory = [IO.Path]::GetTempPath()
    $panel = New-PanelState -Root $Root -Port $Port -Token (Get-PanelToken -Create)
    $listeners = New-Object System.Collections.Generic.List[Net.Sockets.TcpListener]
    foreach ($address in [Net.IPAddress]::Loopback, [Net.IPAddress]::IPv6Loopback) {
        try {
            $listener = New-Object Net.Sockets.TcpListener -ArgumentList $address, $Port
            # Windows lets another program bind the same port with SO_REUSEADDR unless this is set.
            try { $listener.ExclusiveAddressUse = $true } catch { $null = $_ }
            $listener.Start()
            $listeners.Add($listener)
        } catch {
            Write-MediaStackLog "Cannot listen on ${address} port ${Port}: $($_.Exception.Message)"
            if ($address -eq [Net.IPAddress]::Loopback) {
                foreach ($started in $listeners) { $started.Stop() }
                Write-Host "Port $Port is in use (another panel is probably running)."
                return
            }
        }
    }
    $panel.Pool = [runspacefactory]::CreateRunspacePool(1, 6)
    $panel.Pool.Open()
    Write-MediaStackLog "Panel $PanelVersion started on http://localhost:$Port for $Root"
    Write-Host "Panel listening on http://localhost:$Port"
    if ($Logon) { $panel.Action = Start-PanelJob $panel 'logon' 'action' }
    $pending = New-Object 'object[]' $listeners.Count
    try {
        while (-not $panel.Quit) {
            for ($i = 0; $i -lt $listeners.Count; $i++) {
                if (-not $pending[$i]) { $pending[$i] = $listeners[$i].AcceptTcpClientAsync() }
            }
            $index = [Threading.Tasks.Task]::WaitAny([Threading.Tasks.Task[]]$pending, 500)
            Update-PanelHousekeeping $panel
            if ($index -lt 0) { continue }
            $accepted = $pending[$index]
            $pending[$index] = $null
            if ($accepted.Status -eq 'RanToCompletion') {
                Invoke-PanelConnection $panel $accepted.Result
            } else {
                Write-MediaStackLog "Accept failed: $($accepted.Exception.InnerException.Message)"
                Start-Sleep -Milliseconds 200
            }
        }
    } finally {
        foreach ($listener in $listeners) { $listener.Stop() }
        $panel.Pool.Close()
        Write-MediaStackLog 'Panel stopped'
    }
    if ($panel.Restart) {
        Write-MediaStackLog 'Restarting the panel after an update'
        Start-Process -FilePath (Get-WindowsPowerShellPath) -ArgumentList (Get-PanelArgument $Root) -WindowStyle Hidden -WorkingDirectory ([IO.Path]::GetTempPath())
    }
}

function Resolve-PanelRoot {
    param([string]$Given)
    if ($Given) { return [IO.Path]::GetFullPath($Given) }
    if ($env:MEDIA_STACK_ROOT) { return [IO.Path]::GetFullPath($env:MEDIA_STACK_ROOT) }
    Split-Path $PSScriptRoot -Parent
}

function Invoke-PanelMain {
    param([string]$GivenRoot, [bool]$OpenPage, [bool]$AtLogon, [bool]$Register, [bool]$StopAll)
    $stackRoot = Resolve-PanelRoot $GivenRoot
    if ($StopAll) { $null = Stop-MediaStackPanel; return }
    if ($Register) {
        Register-MediaStackPanel $stackRoot
        # During an update from the panel, the running panel restarts itself when the update ends.
        if ($env:MEDIA_STACK_PANEL_UPDATE -ne '1') {
            $null = Stop-MediaStackPanel
            Open-MediaStackPanel $stackRoot
        }
        return
    }
    if ($OpenPage) { Open-MediaStackPanel $stackRoot; return }
    Start-PanelServer -Root $stackRoot -Port (Get-PanelPort) -Logon:$AtLogon
}

if ($env:MEDIA_STACK_NO_RUN -ne '1' -and -not $PanelNoRun) {
    Invoke-PanelMain -GivenRoot $Root -OpenPage $Open -AtLogon $Logon -Register $Install -StopAll $Stop
}
