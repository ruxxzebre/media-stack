BeforeAll {
    $env:MEDIA_STACK_NO_RUN = '1'
    $env:MEDIA_STACK_DATA = Join-Path ([IO.Path]::GetTempPath()) ('panel-test-' + [guid]::NewGuid())
    . (Join-Path $PSScriptRoot '..\panel\panel.ps1')
    $script:token = 'ab' * 32
    function New-TestRequest {
        param([string]$Method = 'GET', [string]$Path = '/api/status', [hashtable]$Header = @{}, [byte[]]$Body = @())
        $headers = @{ Host = 'localhost:8765'; 'X-Panel-Token' = $token }
        foreach ($name in $Header.Keys) {
            if ($null -eq $Header[$name]) { $headers.Remove($name) } else { $headers[$name] = $Header[$name] }
        }
        @{ Method = $Method; Path = $Path; Target = $Path; Query = @{}; Headers = $headers; Body = $Body }
    }
    # The shape of a Mullvad WireGuard file; the keys are fake.
    $script:sample = @"
[Interface]
PrivateKey = AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=
Address = 10.64.1.2/32,fc00:bbbb:bbbb:bb01::1:102/128
DNS = 10.64.0.1

[Peer]
PublicKey = BBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBB=
AllowedIPs = 0.0.0.0/0,::0/0
Endpoint = 185.213.154.68:51820
"@
}

AfterAll {
    Remove-Item -LiteralPath $env:MEDIA_STACK_DATA -Recurse -Force -ErrorAction SilentlyContinue
    Remove-Item Env:MEDIA_STACK_DATA -ErrorAction SilentlyContinue
}

Describe 'Host and Origin checks' {
    It 'accepts <Value>' -ForEach @(@{ Value = 'localhost:8765' }, @{ Value = '127.0.0.1:8765' }, @{ Value = '[::1]:8765' }, @{ Value = 'LOCALHOST:8765' }) {
        Test-PanelHost $Value 8765 | Should -BeTrue
    }
    It 'refuses Host <Value>' -ForEach @(
        @{ Value = 'evil.example:8765' }, @{ Value = 'localhost' }, @{ Value = 'localhost:8766' }, @{ Value = 'localhost.evil.example:8765' },
        @{ Value = '127.0.0.2:8765' }, @{ Value = '' }, @{ Value = 'localhost:8765 ' }, @{ Value = 'localhost:8765@evil' }
    ) {
        Test-PanelHost $Value 8765 | Should -BeFalse
    }
    It 'accepts the panel origin and refuses <Value>' -ForEach @(
        @{ Value = 'http://evil.example' }, @{ Value = 'null' }, @{ Value = '' }, @{ Value = 'https://localhost:8765' }, @{ Value = 'http://localhost:8765/' }
    ) {
        Test-PanelOrigin 'http://localhost:8765' 8765 | Should -BeTrue
        Test-PanelOrigin $Value 8765 | Should -BeFalse
    }
}

Describe 'Test-TokenMatch' {
    It 'matches only the same token' {
        Test-TokenMatch $token $token | Should -BeTrue
        Test-TokenMatch ('ac' * 32) $token | Should -BeFalse
        Test-TokenMatch '' $token | Should -BeFalse
        Test-TokenMatch $null $token | Should -BeFalse
        Test-TokenMatch ($token + '0') $token | Should -BeFalse
        Test-TokenMatch $token '' | Should -BeFalse
    }
}

Describe 'Test-PanelRequest' {
    It 'lets a same-origin request with the token through' {
        Test-PanelRequest (New-TestRequest) 8765 $token | Should -BeNullOrEmpty
        $post = New-TestRequest -Method POST -Path '/api/action' -Header @{ Origin = 'http://localhost:8765'; 'Sec-Fetch-Site' = 'same-origin' }
        Test-PanelRequest $post 8765 $token | Should -BeNullOrEmpty
    }
    It 'refuses a request from another computer' {
        (Test-PanelRequest (New-TestRequest) 8765 $token -Loopback $false).Status | Should -Be 403
    }
    It 'refuses a rebound Host (DNS rebinding)' {
        (Test-PanelRequest (New-TestRequest -Header @{ Host = 'attacker.example:8765' }) 8765 $token).Status | Should -Be 403
        (Test-PanelRequest (New-TestRequest -Path '/' -Header @{ Host = $null }) 8765 $token).Status | Should -Be 403
    }
    It 'refuses an API call without the right token' {
        (Test-PanelRequest (New-TestRequest -Header @{ 'X-Panel-Token' = $null }) 8765 $token).Status | Should -Be 401
        (Test-PanelRequest (New-TestRequest -Header @{ 'X-Panel-Token' = ('cd' * 32) }) 8765 $token).Status | Should -Be 401
    }
    It 'checks the token whatever the case of the path' {
        (Test-PanelRequest (New-TestRequest -Path '/API/status' -Header @{ 'X-Panel-Token' = $null }) 8765 $token).Status | Should -Be 401
    }
    It 'refuses cross-site API calls even with the token' {
        (Test-PanelRequest (New-TestRequest -Header @{ 'Sec-Fetch-Site' = 'cross-site' }) 8765 $token).Status | Should -Be 403
    }
    It 'refuses a POST without this panel as Origin' -ForEach @(@{ Origin = $null }, @{ Origin = 'http://evil.example' }, @{ Origin = 'null' }) {
        $post = New-TestRequest -Method POST -Path '/api/action' -Header @{ Origin = $Origin }
        (Test-PanelRequest $post 8765 $token).Status | Should -Be 403
    }
    It 'serves the page itself without a token, and hello' {
        Test-PanelRequest (New-TestRequest -Path '/' -Header @{ 'X-Panel-Token' = $null; 'Sec-Fetch-Site' = 'cross-site' }) 8765 $token | Should -BeNullOrEmpty
        Test-PanelRequest (New-TestRequest -Path '/api/hello' -Header @{ 'X-Panel-Token' = $null }) 8765 $token | Should -BeNullOrEmpty
    }
}

Describe 'ConvertFrom-HttpHead' {
    It 'parses the request line, query and headers' {
        $request = ConvertFrom-HttpHead "GET /api/task?id=0123456789abcdef&from=5 HTTP/1.1`r`nHost: localhost:8765`r`nX-Panel-Token:  abc  "
        $request.Method | Should -Be 'GET'
        $request.Path | Should -Be '/api/task'
        $request.Query['id'] | Should -Be '0123456789abcdef'
        $request.Query['from'] | Should -Be '5'
        $request.Headers['host'] | Should -Be 'localhost:8765'
        $request.Headers['X-Panel-Token'] | Should -Be 'abc'
    }
    It 'refuses <Name>' -ForEach @(
        @{ Name = 'a bad request line'; Text = 'GET  / HTTP/1.1' },
        @{ Name = 'an absolute target'; Text = 'GET http://evil/ HTTP/1.1' },
        @{ Name = 'a lowercase method'; Text = 'get / HTTP/1.1' },
        @{ Name = 'HTTP/2'; Text = 'GET / HTTP/2.0' },
        @{ Name = 'a header without a colon'; Text = "GET / HTTP/1.1`r`nHost localhost" },
        @{ Name = 'two Host headers'; Text = "GET / HTTP/1.1`r`nHost: localhost:8765`r`nHost: evil.example:8765" },
        @{ Name = 'two Content-Length headers'; Text = "POST / HTTP/1.1`r`nContent-Length: 1`r`nContent-Length: 2" }
    ) {
        ConvertFrom-HttpHead $Text | Should -BeNullOrEmpty
    }
}

Describe 'Read-HttpRequest' {
    It 'reads a body of the declared length' {
        $bytes = [Text.Encoding]::ASCII.GetBytes("POST /api/action HTTP/1.1`r`nHost: localhost:8765`r`nContent-Length: 4`r`n`r`nabcdEXTRA")
        $request = Read-HttpRequest (New-Object IO.MemoryStream -ArgumentList (, $bytes))
        [Text.Encoding]::ASCII.GetString($request.Body) | Should -Be 'abcd'
    }
    It 'refuses <Name> with <Status>' -ForEach @(
        @{ Name = 'a body over the limit'; Status = 413; Text = "POST /api/action HTTP/1.1`r`nContent-Length: 999999`r`n`r`n" },
        @{ Name = 'chunked bodies'; Status = 411; Text = "POST /api/action HTTP/1.1`r`nTransfer-Encoding: chunked`r`n`r`n" },
        @{ Name = 'a bad length'; Status = 400; Text = "POST /api/action HTTP/1.1`r`nContent-Length: -1`r`n`r`n" },
        @{ Name = 'a short body'; Status = 400; Text = "POST /api/action HTTP/1.1`r`nContent-Length: 10`r`n`r`nabc" },
        @{ Name = 'garbage'; Status = 400; Text = "GARBAGE`r`n`r`n" },
        @{ Name = 'huge headers'; Status = 431; Text = 'GET / HTTP/1.1' + "`r`nX: " + ('a' * 20000) }
    ) {
        $bytes = [Text.Encoding]::ASCII.GetBytes($Text)
        (Read-HttpRequest (New-Object IO.MemoryStream -ArgumentList (, $bytes))).Error | Should -Be $Status
    }
    It 'allows a 2 MB body only for the VPN upload' {
        Get-PanelBodyLimit '/api/vpn-file' | Should -Be 2MB
        Get-PanelBodyLimit '/api/action' | Should -Be 16KB
    }
}

Describe 'Routing' {
    It 'routes <Method> <Path> to <Name>' -ForEach @(
        @{ Method = 'GET'; Path = '/'; Name = 'page' }, @{ Method = 'GET'; Path = '/panel.js'; Name = 'js' },
        @{ Method = 'GET'; Path = '/api/status'; Name = 'status' }, @{ Method = 'POST'; Path = '/api/action'; Name = 'action' },
        @{ Method = 'POST'; Path = '/api/vpn-file'; Name = 'vpn-file' }, @{ Method = 'POST'; Path = '/api/open-folder'; Name = 'open-folder' }
    ) {
        $route = Get-PanelRoute $Method $Path
        $route.Status | Should -Be 200
        $route.Name | Should -Be $Name
    }
    It 'answers 405 for <Method> <Path>' -ForEach @(
        @{ Method = 'POST'; Path = '/api/status' }, @{ Method = 'GET'; Path = '/api/action' }, @{ Method = 'OPTIONS'; Path = '/api/action' },
        @{ Method = 'DELETE'; Path = '/' }
    ) {
        (Get-PanelRoute $Method $Path).Status | Should -Be 405
    }
    It 'answers 404 for <Path>' -ForEach @(@{ Path = '/panel.ps1' }, @{ Path = '/../.env' }, @{ Path = '/API/status' }, @{ Path = '/common.ps1' }) {
        (Get-PanelRoute 'GET' $Path).Status | Should -Be 404
    }
}

Describe 'Invoke-PanelRequest' {
    BeforeAll {
        $script:stackRoot = Join-Path $TestDrive 'stack'
        $null = New-Item -ItemType Directory -Force -Path $stackRoot
        Set-Content -LiteralPath (Join-Path $stackRoot '.env') -Value "DATA_DIR='D:/Media'", "JELLYFIN_USER='admin'", "JELLYFIN_PASSWORD='s3cret`$pw'"
        $script:panel = @{
            Root = $stackRoot; Port = 8765; Token = $token; Dir = (Join-Path $PSScriptRoot '..\panel'); Jobs = @{}; Action = $null
            StatusJob = $null; Status = $null; StatusAt = $null; Pool = $null; Secrets = @()
        }
        function Read-Json($Response) { [Text.Encoding]::UTF8.GetString($Response.Body) | ConvertFrom-Json }
    }
    BeforeEach { $panel.Action = $null; $panel.Jobs = @{} }

    It 'serves the page with restrictive headers and no CORS' {
        $response = Invoke-PanelRequest $panel (New-TestRequest -Path '/')
        $response.Status | Should -Be 200
        $response.Type | Should -BeLike 'text/html*'
        $http = [Text.Encoding]::ASCII.GetString((ConvertTo-HttpMessage $response))
        $http | Should -Match "Content-Security-Policy: default-src 'self'"
        $http | Should -Match 'X-Frame-Options: DENY'
        $http | Should -Match 'Connection: close'
        $http | Should -Not -Match 'Access-Control'
    }
    It 'refuses a foreign Host before routing' {
        (Invoke-PanelRequest $panel (New-TestRequest -Path '/' -Header @{ Host = 'evil.example:8765' })).Status | Should -Be 403
    }
    It 'refuses unknown actions and an uninstall without REMOVE' {
        $origin = @{ Origin = 'http://localhost:8765' }
        $body = [Text.Encoding]::UTF8.GetBytes('{"name":"rm -rf"}')
        (Invoke-PanelRequest $panel (New-TestRequest -Method POST -Path '/api/action' -Header $origin -Body $body)).Status | Should -Be 400
        $body = [Text.Encoding]::UTF8.GetBytes('{"name":"uninstall","confirm":"remove"}')
        (Invoke-PanelRequest $panel (New-TestRequest -Method POST -Path '/api/action' -Header $origin -Body $body)).Status | Should -Be 400
        $body = [Text.Encoding]::UTF8.GetBytes('not json')
        (Invoke-PanelRequest $panel (New-TestRequest -Method POST -Path '/api/action' -Header $origin -Body $body)).Status | Should -Be 400
    }
    It 'starts one action and refuses a second while it runs' {
        Mock Start-PanelJob { @{ Id = '0123456789abcdef'; Task = @{ Done = $false; Title = 'Re-run setup'; Kind = 'action' } } }
        $origin = @{ Origin = 'http://localhost:8765' }
        $body = [Text.Encoding]::UTF8.GetBytes('{"name":"setup"}')
        $first = Invoke-PanelRequest $panel (New-TestRequest -Method POST -Path '/api/action' -Header $origin -Body $body)
        $first.Status | Should -Be 202
        (Read-Json $first).task | Should -Be '0123456789abcdef'
        $second = Invoke-PanelRequest $panel (New-TestRequest -Method POST -Path '/api/action' -Header $origin -Body $body)
        $second.Status | Should -Be 409
        (Read-Json $second).error | Should -Match 'Re-run setup'
        Should -Invoke Start-PanelJob -Times 1 -Exactly
    }
    It 'checks the log request against the app list' {
        Mock Start-PanelJob { @{ Id = 'fedcba9876543210'; Task = @{ Done = $false; Kind = 'read' } } }
        $origin = @{ Origin = 'http://localhost:8765' }
        foreach ($bad in '{"name":"logs","service":"sonarr; calc","lines":50}', '{"name":"logs","service":"sonarr","lines":99999}', '{"name":"logs","service":"--help","lines":5}') {
            $response = Invoke-PanelRequest $panel (New-TestRequest -Method POST -Path '/api/read' -Header $origin -Body ([Text.Encoding]::UTF8.GetBytes($bad)))
            $response.Status | Should -Be 400
        }
        $good = '{"name":"logs","service":"sonarr","lines":200}'
        (Invoke-PanelRequest $panel (New-TestRequest -Method POST -Path '/api/read' -Header $origin -Body ([Text.Encoding]::UTF8.GetBytes($good)))).Status | Should -Be 202
        Should -Invoke Start-PanelJob -Times 1 -Exactly -ParameterFilter { $Option.Service -eq 'sonarr' -and $Option.Lines -eq 200 }
    }
    It 'refuses a VPN upload that is not a WireGuard file, with the reason' {
        $origin = @{ Origin = 'http://localhost:8765' }
        $response = Invoke-PanelRequest $panel (New-TestRequest -Method POST -Path '/api/vpn-file' -Header $origin -Body ([Text.Encoding]::UTF8.GetBytes('hello')))
        $response.Status | Should -Be 400
        (Read-Json $response).error | Should -Match 'not a WireGuard file'
    }
    It 'reveals the Jellyfin password only on POST' {
        (Invoke-PanelRequest $panel (New-TestRequest -Path '/api/reveal')).Status | Should -Be 405
        $response = Invoke-PanelRequest $panel (New-TestRequest -Method POST -Path '/api/reveal' -Header @{ Origin = 'http://localhost:8765' })
        (Read-Json $response).password | Should -Be 's3cret$pw'
    }
    It 'does not put the password in the info' {
        $response = Invoke-PanelRequest $panel (New-TestRequest -Path '/api/info')
        $text = [Text.Encoding]::UTF8.GetString($response.Body)
        $text | Should -Not -Match 's3cret'
        (Read-Json $response).library | Should -Be 'D:\Media'
    }
    It 'answers 404 for an unknown task' {
        $request = New-TestRequest -Path '/api/task'
        $request.Query = @{ id = '0123456789abcdef'; from = '0' }
        (Invoke-PanelRequest $panel $request).Status | Should -Be 404
    }
}

Describe 'ConvertTo-RedactedText' {
    It 'hides <Name>' -ForEach @(
        @{ Name = 'the literal password'; Text = 'login with s3cret$pw failed'; Gone = 's3cret$pw' },
        @{ Name = 'a WireGuard private key line'; Text = "PrivateKey = AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA="; Gone = 'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=' },
        @{ Name = 'a bare WireGuard key'; Text = 'key BBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBB= here'; Gone = 'BBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBB=' },
        @{ Name = 'an API key in a URL'; Text = 'GET /api/v3/series?apikey=0123456789abcdef0123456789abcdef'; Gone = '0123456789abcdef0123456789abcdef' },
        @{ Name = 'an X-Api-Key header'; Text = 'X-Api-Key: 0123456789ABCDEF0123456789ABCDEF'; Gone = '0123456789ABCDEF0123456789ABCDEF' },
        @{ Name = 'a bare 32-hex key'; Text = 'key 00112233445566778899aabbccddeeff done'; Gone = '00112233445566778899aabbccddeeff' },
        @{ Name = 'a password field'; Text = '{"Pw": "hunter2", "Username": "admin"}'; Gone = 'hunter2' },
        @{ Name = 'a token attribute'; Text = 'MediaBrowser Client="x", Token="tok123"'; Gone = 'tok123' },
        @{ Name = 'a panel token'; Text = "token $('ab' * 32)"; Gone = ('ab' * 32) }
    ) {
        $out = ConvertTo-RedactedText $Text @('s3cret$pw', ('ab' * 32))
        $out | Should -Not -Match ([regex]::Escape($Gone))
        $out | Should -Match 'hidden'
    }
    It 'keeps ordinary log lines and 64-hex container ids' {
        $line = 'Container media-stack-sonarr-1  Started 4f1c2d3e4f1c2d3e4f1c2d3e4f1c2d3e4f1c2d3e4f1c2d3e4f1c2d3e4f1c2d3e'
        ConvertTo-RedactedText $line @() | Should -Be $line
    }
    It 'ignores secrets shorter than 3 characters' {
        ConvertTo-RedactedText 'a b c' @('a', '') | Should -Be 'a b c'
    }
    It 'hides personal details: user folders, email addresses, partial keys' {
        $out = ConvertTo-RedactedText 'C:\Users\someone\media-stack and /c/Users/someone/x, mail me@example.com, Private key: iLz...EI=' @()
        $out | Should -Not -Match 'someone'
        $out | Should -Not -Match 'me@example'
        $out | Should -Not -Match 'iLz'
        $out | Should -Match '\[user\]'
        $out | Should -Match '\[email\]'
    }
    It 'keeps image digests and Public folders' {
        $line = 'lscr.io/linuxserver/radarr:6.3.0@sha256:' + ('ab' * 32) + ' C:\Users\Public\x'
        ConvertTo-RedactedText $line @() | Should -Be $line
    }
}

Describe 'Updates' {
    It 'orders release tags, a candidate before its release' {
        (ConvertTo-ReleaseVersion 'v1.0.0-rc1') -lt (ConvertTo-ReleaseVersion 'v1.0.0-rc2') | Should -BeTrue
        (ConvertTo-ReleaseVersion 'v1.0.0-rc2') -lt (ConvertTo-ReleaseVersion 'v1.0.0') | Should -BeTrue
        (ConvertTo-ReleaseVersion 'v1.0.0') -lt (ConvertTo-ReleaseVersion 'v1.0.1') | Should -BeTrue
        (ConvertTo-ReleaseVersion 'v1.9.0') -lt (ConvertTo-ReleaseVersion 'v1.10.0') | Should -BeTrue
        ConvertTo-ReleaseVersion 'main' | Should -BeNullOrEmpty
        ConvertTo-ReleaseVersion 'v1.0' | Should -BeNullOrEmpty
    }
    It 'checks at night or just after sign-in, at most once a day, and never when off' {
        $night = [datetime]'2026-12-01T03:00:00'
        $evening = [datetime]'2026-12-01T20:00:00'
        $longAgo = $evening.AddDays(-3)
        Test-AutoUpdateDue $true $night $null $null $longAgo | Should -BeTrue
        Test-AutoUpdateDue $false $night $null $null $longAgo | Should -BeFalse
        Test-AutoUpdateDue $true $evening $null $null $longAgo | Should -BeFalse
        Test-AutoUpdateDue $true $evening $null $null $evening.AddMinutes(-10) | Should -BeTrue
        Test-AutoUpdateDue $true $night $night.AddHours(-5) $null $longAgo | Should -BeFalse
        Test-AutoUpdateDue $true $night $night.AddHours(-30) $night.AddMinutes(-20) $longAgo | Should -BeFalse
        Test-AutoUpdateDue $true $night $night.AddHours(-30) $night.AddHours(-2) $longAgo | Should -BeTrue
    }
    It 'reads a saved time in either form' {
        $now = [datetime]::SpecifyKind([datetime]'2026-12-01T03:00:00', [DateTimeKind]::Utc)
        (ConvertTo-PanelDate $now.ToString('o')) | Should -Be $now
        ConvertTo-PanelDate $now | Should -Be $now
        ConvertTo-PanelDate '' | Should -BeNullOrEmpty
        ConvertTo-PanelDate 'soon' | Should -BeNullOrEmpty
    }
    It 'keeps the automatic-update choice and defaults to on' {
        (Get-UpdatePreference).auto | Should -BeTrue
        Set-UpdatePreference @{ auto = $false }
        (Get-UpdatePreference).auto | Should -BeFalse
        Set-UpdatePreference @{ auto = $true; result = 'x' }
        (Get-UpdatePreference).result | Should -Be 'x'
    }
    It 'says plainly whether an update is out' {
        Get-UpdateMessage ([ordered]@{ installedRef = 'v1.0.0'; installed = 'a'; latestRef = 'v1.0.1'; behind = $true; reachable = $true; release = $true }) | Should -Match 'v1.0.1 is out'
        Get-UpdateMessage ([ordered]@{ installedRef = 'v1.0.1'; installed = 'a'; latestRef = 'v1.0.1'; behind = $false; reachable = $true; release = $true }) | Should -Match 'latest version \(v1.0.1\)'
        Get-UpdateMessage ([ordered]@{ installedRef = 'v1.0.1'; installed = 'a'; latestRef = ''; behind = $false; reachable = $false; release = $true }) | Should -Match 'Could not reach'
    }
}

Describe 'Get-MediaStackSecret' {
    It 'reads the password, keys and the WireGuard key, and the bundle text loses them' {
        $secretRoot = Join-Path $TestDrive 'secrets'
        $null = New-Item -ItemType Directory -Force -Path (Join-Path $secretRoot 'gluetun/wireguard')
        Set-Content -LiteralPath (Join-Path $secretRoot '.env') -Value "DATA_DIR='D:/Media'", "JELLYFIN_PASSWORD='pa''ss'", "SOME_API_KEY='k3y-value'"
        Set-Content -LiteralPath (Join-Path $secretRoot 'gluetun/wireguard/wg0.conf') -Value 'PrivateKey = CCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCC='
        $secrets = @(Get-MediaStackSecret $secretRoot)
        $secrets | Should -Contain 'k3y-value'
        $secrets | Should -Contain 'CCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCC='
        $secrets | Should -Not -Contain 'D:/Media'
        ConvertTo-RedactedText 'value k3y-value end' $secrets | Should -Be 'value [hidden] end'
    }
}

Describe 'Write-MediaStackLog' {
    It 'writes redacted lines without a byte-order mark' {
        Write-MediaStackLog 'login with s3cret failed, PrivateKey = DDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDD=' -Name 'test' -Secret @('s3cret')
        $path = Join-Path (Join-Path $env:MEDIA_STACK_DATA 'logs') 'test.log'
        $bytes = [IO.File]::ReadAllBytes($path)
        $bytes[0] | Should -Not -Be 0xEF
        $text = [IO.File]::ReadAllText($path)
        $text | Should -Not -Match 's3cret'
        $text | Should -Not -Match 'DDDD'
    }
}

Describe 'Plain-words failures' {
    It 'explains <Want>' -ForEach @(
        @{ Text = 'write /var/lib/docker/x: no space left on device'; Want = 'disk is full' },
        @{ Text = 'Error response from daemon: toomanyrequests: You have reached your pull rate limit'; Want = 'Docker Hub' },
        @{ Text = 'Get "https://registry-1.docker.io/v2/": net/http: TLS handshake timeout'; Want = 'internet connection' },
        @{ Text = 'error during connect: open //./pipe/dockerDesktopLinuxEngine: The system cannot find the file specified.'; Want = 'not running' },
        @{ Text = 'Bind for 127.0.0.1:8080 failed: port is already allocated'; Want = 'ports' }
    ) {
        ConvertTo-PlainError $Text | Should -Match $Want
    }
    It 'returns nothing for an unknown error' {
        ConvertTo-PlainError 'something odd' | Should -BeNullOrEmpty
    }
    It 'names the failing service in <Text>' -ForEach @(
        @{ Text = 'service "configure" didn''t complete successfully: exit 1'; Want = 'configure' },
        @{ Text = 'dependency failed to start: container media-stack-gluetun-1 is unhealthy'; Want = 'gluetun' },
        @{ Text = ' Container media-stack-sonarr-1  Error'; Want = 'sonarr' }
    ) {
        Get-FailedService $Text | Should -Be $Want
    }
    It 'tells a dead Mullvad key from a missing file' {
        Get-GluetunAdvice 'INFO [healthcheck] unhealthy' | Should -Match '5 devices'
        Get-GluetunAdvice 'ERROR reading /gluetun/wireguard/wg0.conf: no such file or directory' | Should -Match 'missing'
        # rc1's first install: the tunnel was up and passed nothing; the old advice said "offline".
        $silent = 'WARN [vpn] restarting VPN because it failed to pass the healthcheck: startup check: dial tcp4: lookup github.com: i/o timeout'
        Get-GluetunAdvice $silent | Should -Match 'one place at a time'
        Get-GluetunAdvice $silent | Should -Not -Match 'online'
        Get-GluetunAdvice 'dial udp: connect: network is unreachable' | Should -Match 'online'
    }
}

Describe 'Containers' {
    BeforeAll {
        # The format Get-ContainerRow asks Docker for: name|network mode|id|state as JSON. A
        # container without a health check has no Health key at all (FlareSolverr, recyclarr).
        function New-InspectLine([string]$Name, [string]$Status, [string]$Health, [int]$Code, [string]$Started, [string]$Mode, [string]$Id) {
            $state = [ordered]@{ Status = $Status; Running = ($Status -eq 'running'); ExitCode = $Code; StartedAt = $Started }
            if ($Health) { $state.Health = [ordered]@{ Status = $Health; FailingStreak = 0 } }
            '{0}|{1}|{2}|{3}' -f $Name, $Mode, $Id, (ConvertTo-Json -InputObject $state -Compress)
        }
        $script:vpnId = 'a' * 64
        $script:rows = @(
            ConvertFrom-ContainerLine (New-InspectLine '/media-stack-gluetun-1' running healthy 0 '2026-11-29T10:05:00.123456789Z' 'media-stack_media' $vpnId)
            ConvertFrom-ContainerLine (New-InspectLine '/media-stack-qbittorrent-1' running healthy 0 '2026-11-29T10:06:00.5Z' "container:$vpnId" ('b' * 64))
            ConvertFrom-ContainerLine (New-InspectLine '/media-stack-prowlarr-1' running healthy 0 '2026-11-29T10:01:00Z' "container:$vpnId" ('c' * 64))
            ConvertFrom-ContainerLine (New-InspectLine '/media-stack-flaresolverr-1' running '' 0 '2026-11-29T10:06:00Z' "container:$('d' * 64)" ('e' * 64))
            ConvertFrom-ContainerLine (New-InspectLine '/media-stack-configure-1' exited '' 1 '2026-11-29T10:06:00Z' "container:$vpnId" ('f' * 64))
            ConvertFrom-ContainerLine (New-InspectLine '/media-stack-sonarr-1' running unhealthy 0 '2026-11-29T10:00:00Z' 'media-stack_media' ('1' * 64))
        )
    }
    It 'parses inspect lines and skips run containers' {
        $rows.Count | Should -Be 6
        $rows[0].Service | Should -Be 'gluetun'
        $rows[0].Health | Should -Be 'healthy'
        $rows[0].StartedAt.ToUniversalTime() | Should -Be ([datetime]::SpecifyKind([datetime]'2026-11-29T10:05:00', [DateTimeKind]::Utc).AddTicks(1234567))
        ConvertFrom-ContainerLine (New-InspectLine '/media-stack-configure-run-1a2b3c4d' exited '' 0 'x' 'none' ('2' * 64)) | Should -BeNullOrEmpty
        ConvertFrom-ContainerLine 'not|enough' | Should -BeNullOrEmpty
        ConvertFrom-ContainerLine 'a|b|c|not json' | Should -BeNullOrEmpty
    }
    It 'keeps a running container that has no health check (rc1: it was dropped)' {
        $flare = $rows | Where-Object Service -EQ 'flaresolverr'
        $flare | Should -Not -BeNullOrEmpty
        $flare.State | Should -Be 'running'
        $flare.Health | Should -Be ''
        $rows[4].ExitCode | Should -Be 1
    }
    It 'finds apps that lost the VPN network (gluetun #405)' {
        $stale = @(Get-StaleVpnDependent $rows)
        $stale | Should -Contain 'prowlarr'
        $stale | Should -Contain 'flaresolverr'
        $stale | Should -Not -Contain 'qbittorrent'
        $stale | Should -Not -Contain 'configure'
    }
    It 'reports nothing stale while the VPN itself is down' {
        $down = @($rows | ForEach-Object { $_.PSObject.Copy() })
        $down[0].State = 'exited'
        @(Get-StaleVpnDependent $down).Count | Should -Be 0
    }
    It 'lists the VPN apps, or the default three' {
        @(Get-VpnDependentName $rows) | Should -Be @('qbittorrent', 'prowlarr', 'flaresolverr')
        @(Get-VpnDependentName @()) | Should -Be @('qbittorrent', 'prowlarr', 'flaresolverr')
    }
    It 'describes each service in plain words and lists missing core apps' {
        $views = @(ConvertTo-ServiceView $rows)
        ($views | Where-Object name -eq 'gluetun').text | Should -Be 'Working'
        ($views | Where-Object name -eq 'sonarr').text | Should -Be 'Having trouble'
        ($views | Where-Object name -eq 'configure').text | Should -Be 'Failed'
        ($views | Where-Object name -eq 'jellyfin').text | Should -Be 'Not set up'
        ($views | Where-Object name -eq 'flaresolverr').tone | Should -Be 'ok'
    }
    It 'sums it up in one line' {
        $views = @(ConvertTo-ServiceView $rows)
        (Get-PanelSummary 'stopped' @() @()).text | Should -Match 'not running'
        (Get-PanelSummary 'linux' @(ConvertTo-ServiceView @()) @()).text | Should -Match 'not set up'
        (Get-PanelSummary 'linux' $views @()).text | Should -Match 'TV shows'
        $healthy = @([ordered]@{ name = 'sonarr'; label = 'TV'; tone = 'ok'; text = 'Working' })
        (Get-PanelSummary 'linux' $healthy @('prowlarr')).text | Should -Match 'Reconnect'
        (Get-PanelSummary 'linux' $healthy @()).text | Should -Be 'Everything is working.'
    }
}

Describe 'Get-SitesMessage' {
    It 'counts refused sites' {
        (Get-SitesMessage @{ working = @('a', 'b'); refused = @('c', 'd', 'e') }).text | Should -Be '3 of 5 search sites refused (c, d, e); the other 2 work.'
        (Get-SitesMessage @{ working = @(); refused = @('a', 'b', 'c', 'd', 'e') }).tone | Should -Be 'bad'
        (Get-SitesMessage @{ working = @('a'); refused = @() }).tone | Should -Be 'ok'
    }
}

Describe 'Select-LanIPv4' {
    It 'keeps private addresses of real adapters with a gateway' {
        $adapters = @(
            [pscustomobject]@{ Name = 'Wi-Fi'; Description = 'Intel'; Up = $true; Gateway = $true; Addresses = @('192.168.1.20', '169.254.1.1') }
            [pscustomobject]@{ Name = 'vEthernet (WSL)'; Description = 'Hyper-V'; Up = $true; Gateway = $true; Addresses = @('172.20.0.1') }
            [pscustomobject]@{ Name = 'Ethernet 2'; Description = 'Realtek'; Up = $false; Gateway = $true; Addresses = @('10.0.0.5') }
            [pscustomobject]@{ Name = 'Ethernet'; Description = 'Realtek'; Up = $true; Gateway = $false; Addresses = @('10.0.0.6') }
        )
        @(Select-LanIPv4 $adapters) | Should -Be @('192.168.1.20')
    }
}

Describe 'Read-MullvadUpload' {
    It 'reads a .conf' {
        (Read-MullvadUpload ([Text.Encoding]::UTF8.GetBytes($sample))).Text | Should -Match '(?m)^Address = 10\.64\.1\.2/32$'
    }
    It 'reads a zip in memory and picks a matching server' {
        Add-Type -AssemblyName System.IO.Compression
        $memory = New-Object IO.MemoryStream
        $zip = New-Object IO.Compression.ZipArchive -ArgumentList $memory, ([IO.Compression.ZipArchiveMode]::Create), $true
        foreach ($name in 'se-sto-wg-001.conf', 'nl-ams-wg-002.conf') {
            $writer = New-Object IO.StreamWriter -ArgumentList $zip.CreateEntry($name).Open()
            $writer.Write($sample)
            $writer.Dispose()
        }
        $zip.Dispose()
        $result = Read-MullvadUpload $memory.ToArray() 'nl-ams'
        $result.Server | Should -Be 'nl-ams-wg-002'
        { Read-MullvadUpload $memory.ToArray() 'us' } | Should -Throw '*No server*'
    }
    It 'refuses <Name>' -ForEach @(
        @{ Name = 'a wildcard server code'; Filter = '*'; Bytes = [byte[]](1, 2, 3) },
        @{ Name = 'an empty file'; Filter = ''; Bytes = [byte[]]@() },
        @{ Name = 'a damaged zip'; Filter = ''; Bytes = [byte[]](0x50, 0x4B, 3, 4, 0, 0) }
    ) {
        { Read-MullvadUpload $Bytes $Filter } | Should -Throw
    }
}

Describe 'ConvertTo-GluetunWireGuard copies' {
    It 'is the same in panel/common.ps1 and install.ps1' {
        $read = {
            param($Path)
            $ast = [Management.Automation.Language.Parser]::ParseFile($Path, [ref]$null, [ref]$null)
            $function = $ast.Find({ param($node) $node -is [Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq 'ConvertTo-GluetunWireGuard' }, $true)
            if ($function) { $function.Extent.Text -replace "`r", '' }
        }
        $install = & $read (Join-Path $PSScriptRoot '..\install.ps1')
        if (-not $install) { Set-ItResult -Skipped -Because 'install.ps1 uses the shared copy'; return }
        & $read (Join-Path $PSScriptRoot '..\panel\common.ps1') | Should -Be $install
    }
}

Describe 'Get-RemovedPage' {
    It 'lists the kept library, the Mullvad steps and escapes the path' {
        $page = Get-RemovedPage -Library 'D:\Media <&>'
        $page | Should -Match 'D:\\Media &lt;&amp;&gt;'
        $page | Should -Match 'mullvad.net/account'
        $page | Should -Not -Match 'Not removed'
        Get-RemovedPage -Library 'D:\Media' -Problem @('x could not be removed') | Should -Match 'Not removed'
    }
}

Describe 'App addresses' {
    It 'follows the ports, Caddy and HTTPS settings like install.ps1' {
        (Get-PanelAppUrl @{} $false)['jellyfin'] | Should -Be 'http://localhost:8096'
        (Get-PanelAppUrl @{ JELLYFIN_PORT = '8097' } $false)['jellyfin'] | Should -Be 'http://localhost:8097'
        (Get-PanelAppUrl @{ HTTP_PORT = '81' } $true)['sonarr'] | Should -Be 'http://sonarr.localhost:81'
        (Get-PanelAppUrl @{} $true)['radarr'] | Should -Be 'http://radarr.localhost'
        (Get-PanelAppUrl @{ HTTPS_DOMAIN = 'media.example'; HTTPS_PORT = '443' } $true)['prowlarr'] | Should -Be 'https://prowlarr.media.example'
        (Get-PanelAppUrl @{ HTTPS_DOMAIN = 'bad domain/' } $false)['prowlarr'] | Should -Be 'http://localhost:9696'
    }
}

Describe 'Docker Desktop version' {
    It 'parses <Text>' -ForEach @(@{ Text = '4.39.0'; Want = '4.39.0' }, @{ Text = '4.38'; Want = '4.38.0' }, @{ Text = 'Docker Desktop 4.40.1 (1234)'; Want = '4.40.1' }) {
        ConvertTo-DockerVersion $Text | Should -Be ([version]$Want)
    }
}
