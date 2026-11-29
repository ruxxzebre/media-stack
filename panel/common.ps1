# Helpers shared by the panel (panel.ps1), install.ps1 and uninstall.ps1. Dot-source this file: it
# only defines functions and runs nothing. Windows PowerShell 5.1 and pwsh 7.
#
#   Docker:      Get-DockerState, Get-DockerDesktopVersion, Start-DockerDesktop, Invoke-ComposePull
#   Plain words: ConvertTo-PlainError, Get-FailedService, Get-GluetunAdvice
#   VPN file:    ConvertTo-GluetunWireGuard (same as install.ps1's), Read-MullvadUpload
#   Logs:        ConvertTo-RedactedText, Get-MediaStackSecret, Write-MediaStackLog
#   Updates:     Get-LatestCommit, Get-InstalledCommit, Set-InstalledCommit
#   Panel:       Register-MediaStackPanel, Unregister-MediaStackPanel, Stop-MediaStackPanel,
#                Open-MediaStackPanel, Test-PanelRunning, Get-PanelToken, Get-PanelPort
#
# Callbacks ($OnLine) receive one output line each. They must not use the variable names
# FilePath, ArgumentList or OnLine: PowerShell resolves those in the calling function first.

$MediaStackDesktopCliVersion = [version]'4.39.0'
$MediaStackRunValue = 'MediaStackPanel'

function New-MediaStackResult {
    param([bool]$Ok, [string]$Message, [string]$Next = '')
    [pscustomobject]@{ Ok = $Ok; Message = $Message; Next = $Next }
}

function Write-Utf8NoBomFile {
    param([string]$Path, [string]$Text)
    # No byte-order mark: Docker Compose and gluetun read these files as plain UTF-8.
    [IO.File]::WriteAllText($Path, $Text, (New-Object Text.UTF8Encoding $false))
}

function Get-MediaStackDataDir {
    # Per-user files outside the install folder: the panel's token and the logs.
    if ($env:MEDIA_STACK_DATA) { return $env:MEDIA_STACK_DATA }
    if ($env:LOCALAPPDATA) { return (Join-Path $env:LOCALAPPDATA 'media-stack') }
    Join-Path $HOME '.local/share/media-stack'
}

# ---------------------------------------------------------------------------------------------
# Running programs

function ConvertTo-LineText {
    param($Item)
    $text = if ($Item -is [System.Management.Automation.ErrorRecord]) { $Item.Exception.Message } else { "$Item" }
    ($text -replace '\x1b\[[0-9;?]*[A-Za-z]', '').TrimEnd("`r")
}

function Invoke-NativeLine {
    <#
    Runs a program with an argument array (never a command string) and hands each output line,
    stdout and stderr together, to $OnLine. Returns the exit code, or 127 when it cannot start.
    #>
    param([string]$FilePath, [string[]]$ArgumentList = @(), [scriptblock]$OnLine = {})
    # Continue, not Stop: Windows PowerShell 5.1 turns redirected stderr lines into error records,
    # and Stop would end the command at its first progress message.
    $ErrorActionPreference = 'Continue'
    try {
        & $FilePath @ArgumentList 2>&1 | ForEach-Object { $null = & $OnLine (ConvertTo-LineText $_) }
        return [int]$LASTEXITCODE
    } catch {
        $null = & $OnLine $_.Exception.Message
        return 127
    }
}

function Invoke-NativeCapture {
    param([string]$FilePath, [string[]]$ArgumentList = @())
    $captureSink = New-Object System.Collections.Generic.List[string]
    $code = Invoke-NativeLine -FilePath $FilePath -ArgumentList $ArgumentList -OnLine { param($Line) $captureSink.Add($Line) }
    [pscustomobject]@{ Code = $code; Lines = $captureSink.ToArray(); Text = ($captureSink -join "`n") }
}

# ---------------------------------------------------------------------------------------------
# Docker Desktop

function Get-DockerState {
    # 'missing' (no docker command), 'stopped', 'windows' (Windows containers) or 'linux' (ready).
    if (-not (Get-Command docker -ErrorAction SilentlyContinue)) { return 'missing' }
    $info = Invoke-NativeCapture -FilePath docker -ArgumentList @('info', '--format', '{{.OSType}}')
    if ($info.Code -ne 0) { return 'stopped' }
    $os = @($info.Lines | Where-Object { $_ -match '^(linux|windows)$' })
    if ($os -contains 'linux') { return 'linux' }
    if ($os -contains 'windows') { return 'windows' }
    'stopped'
}

function Get-DockerDesktopPath {
    if (-not $env:ProgramFiles) { return $null }
    Join-Path $env:ProgramFiles 'Docker\Docker\Docker Desktop.exe'
}

function ConvertTo-DockerVersion {
    param([string]$Text)
    if ($Text -match '(\d+)\.(\d+)(?:\.(\d+))?') {
        $patch = if ($Matches[3]) { $Matches[3] } else { '0' }
        return [version]('{0}.{1}.{2}' -f $Matches[1], $Matches[2], $patch)
    }
    $null
}

function Get-DockerDesktopVersion {
    # The installed Docker Desktop version, or $null when it cannot be found.
    $keys = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\Docker Desktop',
        'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\Docker Desktop'
    foreach ($key in $keys) {
        try {
            if (-not (Test-Path -LiteralPath $key)) { continue }
            $parsed = ConvertTo-DockerVersion (Get-ItemProperty -LiteralPath $key -ErrorAction Stop).DisplayVersion
            if ($parsed) { return $parsed }
        } catch { $null = $_ }
    }
    $exe = Get-DockerDesktopPath
    if ($exe -and (Test-Path -LiteralPath $exe)) {
        return ConvertTo-DockerVersion (Get-Item -LiteralPath $exe).VersionInfo.ProductVersion
    }
    $null
}

function Wait-DockerState {
    param([datetime]$Deadline, [string[]]$Want)
    while ($true) {
        $state = Get-DockerState
        if ($state -in $Want -or (Get-Date) -ge $Deadline) { return $state }
        Start-Sleep -Seconds 3
    }
}

function Start-DockerDesktop {
    <#
    Starts Docker Desktop and switches it to Linux containers. Uses `docker desktop start` (Docker
    Desktop 4.39 or newer) and falls back to running Docker Desktop.exe. Returns Ok, Message and
    Next (what to do on failure, or a hint to update Docker Desktop).
    #>
    param([int]$TimeoutSeconds = 300, [scriptblock]$OnLine = {})
    $startSink = $OnLine
    $state = Get-DockerState
    if ($state -eq 'missing') {
        return New-MediaStackResult $false 'Docker Desktop is not installed.' 'Run the install line again: it installs Docker Desktop.'
    }
    $version = Get-DockerDesktopVersion
    $hasCli = $null -ne $version -and $version -ge $MediaStackDesktopCliVersion
    $hint = ''
    if ($null -ne $version -and -not $hasCli) {
        $hint = "Docker Desktop $version is older than 4.39. Update it (Docker Desktop > Settings > Software updates) so this page can start it reliably."
    }
    $deadline = (Get-Date).AddSeconds($TimeoutSeconds)
    $exe = Get-DockerDesktopPath

    if ($state -eq 'stopped') {
        $null = & $startSink 'Starting Docker Desktop. This can take a few minutes.'
        $started = $false
        if ($hasCli) {
            $code = Invoke-NativeLine -FilePath docker -ArgumentList @('desktop', 'start', '--timeout', "$TimeoutSeconds") -OnLine { param($Line) $null = & $startSink $Line }
            $started = $code -eq 0
        }
        if (-not $started) {
            if ($exe -and (Test-Path -LiteralPath $exe)) {
                Start-Process -FilePath $exe
            } elseif (-not $hasCli) {
                return New-MediaStackResult $false 'Docker Desktop could not be found.' 'Open Docker Desktop from the Start menu.'
            }
        }
        $state = Wait-DockerState -Deadline $deadline -Want 'linux', 'windows'
    }

    if ($state -eq 'windows') {
        $null = & $startSink 'Docker Desktop runs Windows containers. Switching it to Linux containers.'
        $cli = if ($exe) { Join-Path (Split-Path $exe -Parent) 'DockerCli.exe' } else { $null }
        if ($hasCli) {
            $null = Invoke-NativeLine -FilePath docker -ArgumentList @('desktop', 'engine', 'use', 'linux') -OnLine { param($Line) $null = & $startSink $Line }
        } elseif ($cli -and (Test-Path -LiteralPath $cli)) {
            $null = Invoke-NativeLine -FilePath $cli -ArgumentList @('-SwitchLinuxEngine') -OnLine { param($Line) $null = & $startSink $Line }
        }
        $state = Wait-DockerState -Deadline $deadline -Want 'linux'
    }

    if ($state -eq 'linux') { return New-MediaStackResult $true 'Docker Desktop is running.' $hint }
    if ($state -eq 'windows') {
        return New-MediaStackResult $false 'Docker Desktop is still set to Windows containers.' ('Right-click the whale icon next to the clock and choose "Switch to Linux containers". ' + $hint).Trim()
    }
    New-MediaStackResult $false 'Docker Desktop did not start in time.' ('Open Docker Desktop from the Start menu. If it asks you to accept its terms or to restart, do that, then try again. ' + $hint).Trim()
}

function Invoke-ComposePull {
    # `docker compose pull` in $Root, retried 3 times with growing waits. Returns Ok, Message, Next.
    param([string]$Root, [scriptblock]$OnLine = {}, [int[]]$WaitSeconds = @(10, 30, 60))
    $pullForward = $OnLine
    Push-Location -LiteralPath $Root
    try {
        $attempt = 0
        while ($true) {
            $attempt++
            $pullLines = New-Object System.Collections.Generic.List[string]
            $code = Invoke-NativeLine -FilePath docker -ArgumentList @('compose', 'pull') -OnLine {
                param($Line) $pullLines.Add($Line); $null = & $pullForward $Line
            }
            if ($code -eq 0) { return New-MediaStackResult $true 'The apps are downloaded.' }
            $plain = ConvertTo-PlainError ($pullLines -join "`n")
            if ($attempt -gt $WaitSeconds.Count -or $plain -like '*disk is full*') {
                if (-not $plain) { $plain = 'Downloading the apps failed.' }
                return New-MediaStackResult $false $plain 'Try again later. If it keeps failing, download the support file and send it to whoever set this up.'
            }
            $wait = $WaitSeconds[$attempt - 1]
            $null = & $pullForward "Download failed. Trying again in $wait seconds (try $($attempt + 1) of $($WaitSeconds.Count + 1))."
            Start-Sleep -Seconds $wait
        }
    } finally {
        Pop-Location
    }
}

# ---------------------------------------------------------------------------------------------
# Plain words

function ConvertTo-PlainError {
    # A plain-words explanation of a Docker or download failure, or $null when none fits.
    param([string]$Text)
    if (-not $Text) { return $null }
    $rules = @(
        @('no space left on device|not enough space on the disk|There is not enough space',
            'The disk is full. Free some space on drive C: (Docker keeps its data there) and on the library drive, then try again.'),
        @('toomanyrequests|rate limit|pull rate',
            'Docker Hub refused: it limits how many downloads one internet address can make. Wait an hour, or sign in to Docker Desktop, then try again.'),
        @('error during connect|dockerDesktopLinuxEngine|Is the docker daemon running|Cannot connect to the Docker daemon',
            'Docker Desktop is not running. Press "Start Docker Desktop", wait until it is running, then try again.'),
        @('port is already allocated|address already in use|Only one usage of each socket address',
            'Another program already uses one of the stack''s ports (8080, 8096, 8989, 7878 or 9696). Close it or restart the computer, then try again.'),
        @('i/o timeout|TLS handshake timeout|context deadline exceeded|connection reset by peer|no such host|Temporary failure in name resolution|network is unreachable|Unable to connect to the remote server|remote name could not be resolved|operation has timed out|net/http: request canceled',
            'The internet connection dropped. Check that this computer is online, then try again.')
    )
    foreach ($rule in $rules) {
        if ($Text -match $rule[0]) { return $rule[1] }
    }
    $null
}

function Get-FailedService {
    # The Compose service named in a failed `docker compose up`, or $null.
    param([string]$Text)
    $patterns = @(
        'service "([a-z0-9_-]+)" didn''t complete successfully',
        'dependency failed to start: container (?:/)?media-stack[-_]([a-z0-9_-]+?)[-_]\d+ ',
        'container (?:/)?media-stack[-_]([a-z0-9_-]+?)[-_]\d+ (?:is unhealthy|exited)',
        'Container media-stack[-_]([a-z0-9_-]+?)[-_]\d+\s+Error'
    )
    foreach ($pattern in $patterns) {
        if ($Text -match $pattern) { return $Matches[1] }
    }
    $null
}

function Get-GluetunAdvice {
    # Plain words for a VPN container that will not connect, from its recent log lines.
    param([string]$LogText)
    if ($LogText -match 'wg0\.conf.*(no such file|not found)|no such file.*wg0\.conf') {
        return 'The Mullvad file is missing. Use "Replace VPN file" with a file from mullvad.net.'
    }
    if ($LogText -match '/dev/net/tun|operation not permitted') {
        return 'Docker could not create the VPN connection. Restart Docker Desktop (or the computer), then press "Re-run setup".'
    }
    if ($LogText -match 'network is unreachable|no route to host') {
        return 'The internet connection seems to be down. Check that this computer is online.'
    }
    if ($LogText -match 'lookup \S+.*i/o timeout|PMTUD failed|failed to pass the healthcheck') {
        # The tunnel came up but nothing goes through it (seen on the first test install).
        return 'Mullvad is not answering through this VPN file yet. A file made in the last few minutes can take up to 5 minutes to start working: wait, then try again. If the same file is switched on somewhere else (the WireGuard or Mullvad app, on this or another device), turn it off there; one file works in one place at a time. Still failing? The account may be out of time or the key was removed (Mullvad allows 5 devices): make a new file at mullvad.net and use "Replace VPN file".'
    }
    'Mullvad did not answer. The account may be out of time, or this key was removed (Mullvad allows 5 devices). Make a new WireGuard file at mullvad.net, then use "Replace VPN file".'
}

# ---------------------------------------------------------------------------------------------
# The Mullvad file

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

function Read-MullvadUpload {
    <#
    A Mullvad .conf, or a .zip of them, as bytes; returns Text (ready for gluetun) and Server. A
    zip is read in memory, so no unpacked keys are left in the temp folder. $ServerFilter is a
    country or city code such as se or nl-ams; a random matching server is picked.
    #>
    param([byte[]]$Bytes, [string]$ServerFilter = '')
    if ($ServerFilter -notmatch '^[A-Za-z0-9-]{0,20}$') { throw 'The server code may only have letters, digits and dashes, like se or nl-ams.' }
    if (-not $Bytes -or $Bytes.Length -eq 0) { throw 'The file is empty.' }
    $isZip = $Bytes.Length -ge 4 -and $Bytes[0] -eq 0x50 -and $Bytes[1] -eq 0x4B -and $Bytes[2] -eq 3 -and $Bytes[3] -eq 4
    if (-not $isZip) {
        if ($Bytes.Length -gt 65536) { throw 'This file is too big to be a WireGuard file.' }
        $text = (New-Object Text.UTF8Encoding $false).GetString($Bytes).TrimStart([char]0xFEFF)
        return [pscustomobject]@{ Text = (ConvertTo-GluetunWireGuard $text); Server = '' }
    }
    Add-Type -AssemblyName System.IO.Compression
    $stream = New-Object System.IO.MemoryStream -ArgumentList (, $Bytes)
    try {
        $zip = New-Object System.IO.Compression.ZipArchive -ArgumentList $stream, ([System.IO.Compression.ZipArchiveMode]::Read)
    } catch {
        throw 'The zip file is damaged. Download it again from mullvad.net.'
    }
    try {
        $confs = @($zip.Entries | Where-Object { $_.Name -like '*.conf' })
        if ($confs.Count -eq 0) { throw 'The zip file has no .conf files in it.' }
        if ($confs.Count -gt 3000) { throw 'The zip file has too many files in it.' }
        if ($ServerFilter) {
            $confs = @($confs | Where-Object { $_.Name -like "*$ServerFilter*" })
            if ($confs.Count -eq 0) { throw "No server in the zip matches '$ServerFilter'. Leave the code empty to pick any." }
        }
        $entry = Get-Random -InputObject $confs
        $reader = New-Object IO.StreamReader -ArgumentList $entry.Open()
        try {
            $buffer = New-Object char[] 16385
            $count = $reader.ReadBlock($buffer, 0, $buffer.Length)
            if ($count -ge $buffer.Length) { throw 'A file in the zip is too big to be a WireGuard file.' }
            $text = New-Object string -ArgumentList $buffer, 0, $count
        } finally {
            $reader.Dispose()
        }
        [pscustomobject]@{ Text = (ConvertTo-GluetunWireGuard $text); Server = [IO.Path]::GetFileNameWithoutExtension($entry.Name) }
    } finally {
        $zip.Dispose()
    }
}

# ---------------------------------------------------------------------------------------------
# Logs without secrets

function ConvertTo-RedactedText {
    <#
    $Text with secrets hidden: each literal in $Secret (the Jellyfin password, the VPN key, the
    panel token), WireGuard keys, Servarr API keys (32 hex digits) and values after api_key=,
    password=, token= and similar. Also personal details: the Windows user and computer name, the
    user folder and email addresses.
    #>
    param([string]$Text, [string[]]$Secret = @())
    if (-not $Text) { return $Text }
    $out = $Text
    foreach ($literal in @($Secret | Where-Object { $_ -and $_.Length -ge 3 } | Sort-Object Length -Descending)) {
        $out = $out.Replace($literal, '[hidden]')
    }
    if ($env:USERPROFILE -and $env:USERPROFILE.Length -ge 4) {
        foreach ($form in @($env:USERPROFILE, ($env:USERPROFILE -replace '\\', '/'))) {
            $out = [regex]::Replace($out, [regex]::Escape($form), '%USERPROFILE%', 'IgnoreCase')
        }
    }
    $out = $out -replace '(?i)([\\/]Users[\\/])(?!Public\b|Default\b)[^\\/\s"'':;|]+', '$1[user]'
    foreach ($name in @($env:USERNAME, $env:COMPUTERNAME) | Where-Object { $_ -and $_.Length -ge 3 }) {
        $out = [regex]::Replace($out, '(?<![\w-])' + [regex]::Escape($name) + '(?![\w-])', '[name]', 'IgnoreCase')
    }
    $out = $out -replace '[A-Za-z0-9._%+-]+@[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)*\.[A-Za-z]{2,}', '[email]'
    $out = $out -replace '(?i)\b(private key|preshared key)(\s*:\s*)\S+', '$1$2[hidden]'
    $out = $out -replace '(?im)^(\s*(PrivateKey|PresharedKey)\s*=\s*).+$', '$1[hidden]'
    $out = $out -replace '(?i)(x-api-key|authorization|x-emby-token|x-mediabrowser-token)(\s*[:=]\s*)\S+', '$1$2[hidden]'
    $out = $out -replace '(?i)\b(api[_-]?key|apikey|password|passwd|pw|token|access_token|secret|privatekey)(["'']?\s*[:=]\s*["'']?)[^\s"''&,;}]+', '$1$2[hidden]'
    $out = $out -replace '(?<![A-Za-z0-9+/])[A-Za-z0-9+/]{43}=(?![A-Za-z0-9+/=])', '[hidden-key]'
    $out -replace '(?<![0-9A-Fa-f])[0-9A-Fa-f]{32}(?![0-9A-Fa-f])', '[hidden-key]'
}

function Wait-VpnHealthy {
    <#
    Starts the VPN container and waits until gluetun says it is connected. A brand-new Mullvad key
    can take a few minutes to work on every server (the first test install failed after 40 s on
    exactly that), so this waits up to $TimeoutSeconds, saying so every 30 s. Ok, Message, Next.
    #>
    param([string]$Root, [int]$TimeoutSeconds = 420, [scriptblock]$OnLine = {})
    Push-Location -LiteralPath $Root
    try {
        $up = Invoke-NativeCapture -FilePath docker -ArgumentList @('compose', 'up', '-d', 'gluetun')
        if ($up.Code -ne 0) { return New-MediaStackResult $false 'The VPN could not start.' (ConvertTo-PlainError $up.Text) }
        $started = Get-Date
        $said = $started
        while ($true) {
            $health = ''
            $id = @((Invoke-NativeCapture -FilePath docker -ArgumentList @('compose', 'ps', '-q', 'gluetun')).Lines | Where-Object { $_ -match '^[0-9a-f]{12,64}$' }) | Select-Object -First 1
            if ($id) {
                $json = @((Invoke-NativeCapture -FilePath docker -ArgumentList @('container', 'inspect', '--format', '{{json .State}}', $id)).Lines | Where-Object { $_ -match '^\s*\{' }) | Select-Object -First 1
                if ($json) {
                    try {
                        $state = ConvertFrom-Json -InputObject $json
                        if ($state.PSObject.Properties['Health'] -and $state.Health) { $health = "$($state.Health.Status)" }
                        elseif ("$($state.Status)" -eq 'running') { $health = 'healthy' }
                    } catch { $health = '' }
                }
            }
            if ($health -eq 'healthy') { return New-MediaStackResult $true 'Connected to Mullvad.' }
            $elapsed = ((Get-Date) - $started).TotalSeconds
            if ($elapsed -ge $TimeoutSeconds) { break }
            if (((Get-Date) - $said).TotalSeconds -ge 30) {
                & $OnLine ('Still connecting to Mullvad ({0:N0} s). A Mullvad file made in the last few minutes can take up to 5 minutes to start working.' -f $elapsed)
                $said = Get-Date
            }
            Start-Sleep -Seconds 5
        }
        $logs = Invoke-NativeCapture -FilePath docker -ArgumentList @('compose', 'logs', '--no-color', '--tail', '80', 'gluetun')
        New-MediaStackResult $false 'The VPN did not connect to Mullvad.' (Get-GluetunAdvice $logs.Text)
    } finally {
        Pop-Location
    }
}

function Read-MediaStackEnv {
    param([string]$Root)
    $values = [ordered]@{}
    $path = Join-Path $Root '.env'
    if (Test-Path -LiteralPath $path -PathType Leaf) {
        foreach ($line in Get-Content -LiteralPath $path) {
            if ($line -match "^\s*([A-Z_]+)='?(.*?)'?\s*$") { $values[$Matches[1]] = $Matches[2] }
        }
    }
    $values
}

function Get-MediaStackSecret {
    # The literal secrets of an install, for ConvertTo-RedactedText. Never written anywhere.
    param([string]$Root)
    $found = New-Object System.Collections.Generic.List[string]
    $settings = Read-MediaStackEnv $Root
    foreach ($name in @($settings.Keys)) {
        if ($name -match 'PASSWORD|KEY|TOKEN|SECRET' -and $settings[$name]) { $found.Add($settings[$name]) }
    }
    $wg = Join-Path (Join-Path (Join-Path $Root 'gluetun') 'wireguard') 'wg0.conf'
    if (Test-Path -LiteralPath $wg -PathType Leaf) {
        foreach ($line in Get-Content -LiteralPath $wg) {
            if ($line -match '^\s*(PrivateKey|PresharedKey)\s*=\s*(\S+)') { $found.Add($Matches[2]) }
        }
    }
    $token = Get-PanelToken
    if ($token) { $found.Add($token) }
    $found.ToArray()
}

function Write-MediaStackLog {
    # Appends a redacted line to %LOCALAPPDATA%\media-stack\logs\<Name>.log. Never throws.
    param([string]$Message, [string]$Name = 'panel', [string[]]$Secret = @())
    try {
        $dir = Join-Path (Get-MediaStackDataDir) 'logs'
        if (-not (Test-Path -LiteralPath $dir)) { $null = New-Item -ItemType Directory -Force -Path $dir }
        $path = Join-Path $dir "$Name.log"
        if ((Test-Path -LiteralPath $path) -and (Get-Item -LiteralPath $path).Length -gt 1MB) {
            Move-Item -LiteralPath $path -Destination "$path.1" -Force
        }
        $line = '{0} {1}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), (ConvertTo-RedactedText $Message $Secret)
        [IO.File]::AppendAllText($path, $line + [Environment]::NewLine, (New-Object Text.UTF8Encoding $false))
    } catch {
        $null = $_
    }
}

# ---------------------------------------------------------------------------------------------
# Updates

function Get-LatestCommit {
    # The commit $Ref points to on GitHub, or $null when GitHub cannot be reached.
    param([string]$Repo = 'ruxxzebre/media-stack', [string]$Ref = 'main')
    try {
        [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
        $client = New-Object Net.WebClient
        $client.Headers['User-Agent'] = 'media-stack'
        $client.Headers['Accept'] = 'application/vnd.github.sha'
        $sha = $client.DownloadString("https://api.github.com/repos/$Repo/commits/$Ref").Trim()
        if ($sha -match '^[0-9a-f]{40}$') { return $sha }
    } catch {
        $null = $_
    }
    $null
}

function Get-InstalledCommit {
    param([string]$Root)
    $path = Join-Path $Root '.commit'
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { return $null }
    $sha = (Get-Content -LiteralPath $path -Raw).Trim()
    if ($sha -match '^[0-9a-f]{40}$') { return $sha }
    $null
}

function Set-InstalledCommit {
    param([string]$Root, [string]$Commit)
    if ($Commit -match '^[0-9a-f]{40}$') { Write-Utf8NoBomFile (Join-Path $Root '.commit') "$Commit`n" }
}

# ---------------------------------------------------------------------------------------------
# The panel: autostart, shortcuts, opening it

function Get-PanelPort {
    if ($env:MEDIA_STACK_PANEL_PORT -match '^\d{2,5}$') { return [int]$env:MEDIA_STACK_PANEL_PORT }
    8765
}

function Get-PanelToken {
    # The per-user secret that every panel request must carry. -Create makes one if missing.
    param([switch]$Create)
    $path = Join-Path (Get-MediaStackDataDir) 'panel-token'
    if (Test-Path -LiteralPath $path -PathType Leaf) {
        $token = (Get-Content -LiteralPath $path -Raw).Trim()
        if ($token -match '^[0-9a-f]{64}$') { return $token }
    }
    if (-not $Create) { return $null }
    $bytes = New-Object byte[] 32
    $rng = [Security.Cryptography.RandomNumberGenerator]::Create()
    try { $rng.GetBytes($bytes) } finally { $rng.Dispose() }
    $token = -join ($bytes | ForEach-Object { $_.ToString('x2') })
    $null = New-Item -ItemType Directory -Force -Path (Split-Path $path -Parent)
    Write-Utf8NoBomFile $path $token
    $token
}

function Get-WindowsPowerShellPath {
    Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
}

function Get-PanelArgument {
    # Arguments for powershell.exe. Bypass: the default Restricted policy blocks a plain -File.
    param([string]$Root, [string]$Mode = '')
    $script = Join-Path (Join-Path $Root 'panel') 'panel.ps1'
    $arguments = '-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "{0}"' -f $script
    if ($Mode) { $arguments += " -$Mode" }
    $arguments
}

function Get-PanelShortcutPath {
    foreach ($folder in [Environment]::GetFolderPath('Programs'), [Environment]::GetFolderPath('Desktop')) {
        if ($folder) { Join-Path $folder 'Media Stack.lnk' }
    }
}

function Register-MediaStackPanel {
    <#
    Makes the panel start at logon (HKCU Run key, no admin) and adds "Media Stack" shortcuts to
    the Start menu and the desktop, which open the panel with its token.
    #>
    param([string]$Root)
    $null = Get-PanelToken -Create
    $powershell = Get-WindowsPowerShellPath
    $run = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'
    if (-not (Test-Path -LiteralPath $run)) { $null = New-Item -Path $run -Force }
    Set-ItemProperty -LiteralPath $run -Name $MediaStackRunValue -Value ('"{0}" {1}' -f $powershell, (Get-PanelArgument $Root 'Logon'))
    $shell = New-Object -ComObject WScript.Shell
    foreach ($path in Get-PanelShortcutPath) {
        $link = $shell.CreateShortcut($path)
        $link.TargetPath = $powershell
        $link.Arguments = Get-PanelArgument $Root 'Open'
        $link.WorkingDirectory = $env:USERPROFILE
        $link.WindowStyle = 7
        $link.IconLocation = "$env:SystemRoot\System32\shell32.dll,13"
        $link.Description = 'Check and fix the media stack'
        $link.Save()
    }
}

function Stop-MediaStackPanel {
    # Stops running panel servers (never this process). Returns how many were stopped.
    $stopped = 0
    # Windows only: elsewhere (the CI runner) there are no panel processes to look for.
    if (-not (Get-Command Get-CimInstance -ErrorAction Ignore)) { return $stopped }
    try {
        $found = @(Get-CimInstance -ClassName Win32_Process -Filter "Name = 'powershell.exe'" -ErrorAction Stop |
            Where-Object { $_.ProcessId -ne $PID -and $_.CommandLine -match '\\panel\\panel\.ps1"?(\s+-Logon)?\s*$' })
        foreach ($process in $found) {
            Stop-Process -Id $process.ProcessId -Force -ErrorAction SilentlyContinue
            $stopped++
        }
    } catch {
        $null = $_
    }
    $stopped
}

function Unregister-MediaStackPanel {
    # For the uninstaller: stops the panel, removes the Run key, the shortcuts, the token and logs.
    $null = Stop-MediaStackPanel
    Remove-ItemProperty -LiteralPath 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run' -Name $MediaStackRunValue -ErrorAction SilentlyContinue
    foreach ($path in Get-PanelShortcutPath) { Remove-Item -LiteralPath $path -Force -ErrorAction SilentlyContinue }
    $data = Get-MediaStackDataDir
    if (Test-Path -LiteralPath $data) { Remove-Item -LiteralPath $data -Recurse -Force -ErrorAction SilentlyContinue }
}

function Test-PanelRunning {
    param([int]$Port = (Get-PanelPort))
    try {
        $request = [Net.HttpWebRequest]::Create("http://127.0.0.1:$Port/api/hello")
        $request.Proxy = $null
        $request.Timeout = 2000
        $response = $request.GetResponse()
        try {
            $reader = New-Object IO.StreamReader -ArgumentList $response.GetResponseStream()
            return $reader.ReadToEnd() -match 'media-stack-panel'
        } finally {
            $response.Close()
        }
    } catch {
        return $false
    }
}

function Open-MediaStackPanel {
    # Starts the panel if it is not running, then opens it in the default browser with its token.
    param([string]$Root)
    $port = Get-PanelPort
    $token = Get-PanelToken -Create
    if (-not (Test-PanelRunning $port)) {
        Start-Process -FilePath (Get-WindowsPowerShellPath) -ArgumentList (Get-PanelArgument $Root) -WindowStyle Hidden -WorkingDirectory $env:USERPROFILE
        $deadline = (Get-Date).AddSeconds(20)
        while (-not (Test-PanelRunning $port) -and (Get-Date) -lt $deadline) { Start-Sleep -Milliseconds 500 }
    }
    # The token goes in the fragment, which the browser never sends; the page moves it to
    # sessionStorage and removes it from the address bar.
    Start-Process "http://localhost:$port/#t=$token"
}
