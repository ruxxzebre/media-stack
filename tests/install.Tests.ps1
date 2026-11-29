BeforeAll {
    $env:MEDIA_STACK_NO_RUN = '1'
    . (Join-Path $PSScriptRoot '..\install.ps1')
    # The shape of a Mullvad WireGuard file; the keys are fake.
    $script:sample = @"
[Interface]
# Device: Fake Device
PrivateKey = AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=
Address = 10.64.1.2/32,fc00:bbbb:bbbb:bb01::1:102/128
DNS = 10.64.0.1

[Peer]
PublicKey = BBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBB=
AllowedIPs = 0.0.0.0/0,::0/0
Endpoint = 185.213.154.68:51820
"@
}

Describe 'ConvertTo-GluetunWireGuard' {
    It 'keeps the IPv4 address and route and drops IPv6 and DNS' {
        $out = ConvertTo-GluetunWireGuard $sample
        $out | Should -Match '(?m)^Address = 10\.64\.1\.2/32$'
        $out | Should -Match '(?m)^AllowedIPs = 0\.0\.0\.0/0$'
        $out | Should -Not -Match 'DNS'
        $out | Should -Not -Match 'fc00'
        $out | Should -Match '(?m)^Endpoint = 185\.213\.154\.68:51820$'
        $out | Should -Match '(?m)^PrivateKey = A{43}=$'
    }

    It 'accepts Windows line endings' {
        ConvertTo-GluetunWireGuard ($sample -replace "`r?`n", "`r`n") | Should -Match '(?m)^Address = 10\.64\.1\.2/32$'
    }

    It 'refuses a file without a <Name> line' -ForEach @(
        @{ Name = 'PrivateKey' }, @{ Name = 'Address' }, @{ Name = 'PublicKey' }, @{ Name = 'Endpoint' }
    ) {
        $broken = ($sample -split "`n" | Where-Object { $_ -notmatch "^$Name\s*=" }) -join "`n"
        { ConvertTo-GluetunWireGuard $broken } | Should -Throw "*$Name*"
    }

    It 'refuses a key that is not a WireGuard key' {
        { ConvertTo-GluetunWireGuard ($sample -replace 'PrivateKey = A+=', 'PrivateKey = nope') } | Should -Throw '*PrivateKey*'
    }
}

Describe 'Read-EnvFile' {
    It 'reads quoted and unquoted values' {
        $path = Join-Path $TestDrive '.env'
        Set-Content -LiteralPath $path -Value "DATA_DIR='D:/Media'", 'TZ=Etc/UTC', "JELLYFIN_PASSWORD='a`$b'"
        $values = Read-EnvFile $path
        $values['DATA_DIR'] | Should -Be 'D:/Media'
        $values['TZ'] | Should -Be 'Etc/UTC'
        $values['JELLYFIN_PASSWORD'] | Should -Be 'a$b'
    }
}

Describe 'Format-EnvFile' {
    It 'writes single-quoted values that Read-EnvFile reads back' {
        $settings = [ordered]@{ DATA_DIR = 'D:/Media'; JELLYFIN_PASSWORD = 'a$b c'; HTTPS_DOMAIN = 'media.app' }
        $text = Format-EnvFile $settings
        $text | Should -Be "DATA_DIR='D:/Media'`nJELLYFIN_PASSWORD='a`$b c'`nHTTPS_DOMAIN='media.app'`n"
        $path = Join-Path $TestDrive '.env'
        [IO.File]::WriteAllText($path, $text)
        $back = Read-EnvFile $path
        @($back.Keys) | Should -Be @('DATA_DIR', 'JELLYFIN_PASSWORD', 'HTTPS_DOMAIN')
        $back['JELLYFIN_PASSWORD'] | Should -Be 'a$b c'
    }

    It 'leaves out a setting that was removed, so turning HTTPS off clears it' {
        $settings = [ordered]@{ TZ = 'Etc/UTC'; HTTPS_DOMAIN = 'media.app'; HTTPS_PORT = '443' }
        $settings.Remove('HTTPS_DOMAIN')
        $settings.Remove('HTTPS_PORT')
        Format-EnvFile $settings | Should -Be "TZ='Etc/UTC'`n"
    }

    It 'refuses a value with a single quote' {
        { Format-EnvFile ([ordered]@{ DATA_DIR = "D:/O'Brien" }) } | Should -Throw '*DATA_DIR*'
    }
}

Describe 'Get-DomainProblem' {
    It 'accepts <Domain>' -ForEach @(
        @{ Domain = 'media.app' }, @{ Domain = 'mystuff.home.arpa' }, @{ Domain = 'a-b.example.com' },
        @{ Domain = 'xn--bcher-kva.example' }, @{ Domain = '1password.example' }
    ) {
        Get-DomainProblem $Domain | Should -BeNullOrEmpty
    }

    It 'refuses <Domain>' -ForEach @(
        @{ Domain = '' }, @{ Domain = 'media' }, @{ Domain = 'localhost' }, @{ Domain = 'stack.localhost' },
        @{ Domain = '192.168.1.10' }, @{ Domain = '-media.app' }, @{ Domain = 'media-.app' }, @{ Domain = 'my_stuff.app' },
        @{ Domain = 'my stuff.app' }, @{ Domain = 'media..app' }, @{ Domain = "o'neil.app" }, @{ Domain = 'MEDIA.app' },
        @{ Domain = 'media.app/' }, @{ Domain = "media.app`nevil.com" }, @{ Domain = ('a' * 64) + '.app' },
        @{ Domain = ((1..70 | ForEach-Object { 'abc' }) -join '.') }, @{ Domain = "media.app`n" }
    ) {
        Get-DomainProblem $Domain | Should -Not -BeNullOrEmpty
    }

    It 'gets a typed domain into shape first' {
        ConvertTo-StackDomain '  Media.App. ' | Should -Be 'media.app'
        Get-DomainProblem (ConvertTo-StackDomain 'MyStuff.Home.Arpa') | Should -BeNullOrEmpty
    }
}

Describe 'Get-StackHostName' {
    It 'names every app under the domain' {
        Get-StackHostName 'media.app' | Should -Be @(
            'jellyfin.media.app', 'sonarr.media.app', 'radarr.media.app', 'prowlarr.media.app', 'qbittorrent.media.app')
    }
}

Describe 'Set-HostsBlock' {
    BeforeAll {
        $script:names = 'sonarr.media.app', 'radarr.media.app'
        $script:begin = '# BEGIN media-stack: install.ps1 adds these lines and uninstall.ps1 removes them'
        $script:block = "$begin`r`n127.0.0.1 sonarr.media.app`r`n127.0.0.1 radarr.media.app`r`n# END media-stack"
    }

    It 'appends the block and keeps the file''s lines and Windows line endings' {
        $text = "# Copyright`r`n127.0.0.1 localhost`r`n"
        Set-HostsBlock $text $names | Should -BeExactly "# Copyright`r`n127.0.0.1 localhost`r`n$block`r`n"
    }

    It 'adds a final newline before the block when the file has none' {
        Set-HostsBlock '10.0.0.1 nas' $names | Should -BeExactly "10.0.0.1 nas`r`n$block`r`n"
    }

    It 'writes the block into an empty file' {
        Set-HostsBlock '' $names | Should -BeExactly "$block`r`n"
    }

    It 'keeps Unix line endings in a file that has them' {
        Set-HostsBlock "10.0.0.1 nas`n" @('sonarr.media.app') |
            Should -BeExactly "10.0.0.1 nas`n$begin`n127.0.0.1 sonarr.media.app`n# END media-stack`n"
    }

    It 'leaves the text exactly as it was when the block is already right' {
        $text = "10.0.0.1 nas`r`n$block`r`n10.0.0.2 printer`r`n"
        Set-HostsBlock $text $names | Should -BeExactly $text
        Set-HostsBlock "no block here`r`n" @() | Should -BeExactly "no block here`r`n"
    }

    It 'replaces the block where it is, and drops any second one' {
        $text = "a`r`n# BEGIN media-stack: older`r`n127.0.0.1 sonarr.old.app`r`n# END media-stack`r`nb`r`n# BEGIN media-stack`r`n127.0.0.1 x.old.app`r`n# END media-stack`r`n"
        Set-HostsBlock $text $names | Should -BeExactly "a`r`n$block`r`nb`r`n"
    }

    It 'takes the block out and gives back the file from before it was added' {
        $text = "# Copyright`r`n127.0.0.1 localhost`r`n"
        Set-HostsBlock (Set-HostsBlock $text $names) @() | Should -BeExactly $text
        Set-HostsBlock "a`r`n$block`r`nb`r`n" $null | Should -BeExactly "a`r`nb`r`n"
    }

    It 'keeps the lines after a BEGIN marker that has no END' {
        Set-HostsBlock "a`r`n# BEGIN media-stack`r`n10.0.0.1 nas`r`n" @() | Should -BeExactly "a`r`n10.0.0.1 nas`r`n"
    }
}

Describe 'Ports' {
    It 'reads the ranges Windows reserves from netsh' {
        $lines = 'Protocol tcp Port Exclusion Ranges', '', 'Start Port    End Port', '----------    --------',
            '      5357        5357', '      7843        7942', '     50000       50059     *', '', '* - Administered port exclusions.'
        $ranges = @(ConvertFrom-ExcludedPortRange $lines)
        $ranges.Count | Should -Be 3
        $ranges[1].Start | Should -Be 7843
        $ranges[1].End | Should -Be 7942
    }

    It 'takes the usual port when it is free, otherwise the next free one up' {
        Get-FreePort 8080 @() @() | Should -Be 8080
        Get-FreePort 8080 @(8080, 8081) @() | Should -Be 8082
        Get-FreePort 7878 @() @([pscustomobject]@{ Start = 7843; End = 7942 }) | Should -Be 7943
    }

    It 'fills in missing ports, keeps recorded ones and never gives two settings the same port' {
        $settings = [ordered]@{ SONARR_PORT = '8080' }
        $use = [pscustomobject]@{ Taken = @(80, 8096); Excluded = @() }
        Set-StackPort $settings $use @('HTTP_PORT', 'SONARR_PORT', 'JELLYFIN_PORT', 'QBITTORRENT_PORT')
        $settings['SONARR_PORT'] | Should -Be '8080'
        $settings['HTTP_PORT'] | Should -Be '81'
        $settings['JELLYFIN_PORT'] | Should -Be '8097'
        $settings['QBITTORRENT_PORT'] | Should -Be '8081'
    }
}

Describe 'Get-StackAddress' {
    It 'shows the localhost name first, then the port' {
        $sonarr = Get-StackAddress ([ordered]@{}) | Where-Object Name -EQ 'sonarr'
        $sonarr.Urls | Should -Be @('http://sonarr.localhost', 'http://localhost:8989')
    }

    It 'shows the HTTPS name first when it is on, with the ports that were picked' {
        $settings = [ordered]@{ HTTPS_DOMAIN = 'media.app'; HTTPS_PORT = '443'; HTTP_PORT = '81'; QBITTORRENT_PORT = '8081' }
        $qbit = Get-StackAddress $settings | Where-Object Name -EQ 'qbittorrent'
        $qbit.Urls | Should -Be @('https://qbittorrent.media.app', 'http://qbittorrent.localhost:81', 'http://localhost:8081')
        $settings['HTTPS_PORT'] = '444'
        (Get-StackAddress $settings | Where-Object Name -EQ 'jellyfin').Urls[0] | Should -Be 'https://jellyfin.media.app:444'
    }
}

Describe 'Unattended answers' {
    BeforeEach {
        $script:conf = Join-Path $TestDrive 'mullvad-se.conf'
        [IO.File]::WriteAllText($conf, $sample)
        $env:MEDIA_STACK_VPN_FILE = $conf
    }
    AfterEach {
        Remove-Item Env:MEDIA_STACK_VPN_FILE, Env:MEDIA_STACK_HTTPS, Env:MEDIA_STACK_HTTPS_CERT -ErrorAction SilentlyContinue
    }

    It 'takes the VPN file from MEDIA_STACK_VPN_FILE without asking' {
        Read-MullvadFile | Should -Match '(?m)^Address = 10\.64\.1\.2/32$'
    }

    It 'stops with a message instead of asking again when that file is wrong' {
        $env:MEDIA_STACK_VPN_FILE = Join-Path $TestDrive 'missing.conf'
        { Read-MullvadFile } | Should -Throw '*No file*'
    }

    It 'reads the HTTPS choice from MEDIA_STACK_HTTPS' {
        $env:MEDIA_STACK_HTTPS = 'Media.App'
        (Read-HttpsChoice ([ordered]@{})).Domain | Should -Be 'media.app'
        $env:MEDIA_STACK_HTTPS = 'off'
        (Read-HttpsChoice ([ordered]@{ HTTPS_DOMAIN = 'media.app' })).Domain | Should -Be ''
        # Unattended with no MEDIA_STACK_HTTPS (an empty value deletes the variable): keep as is.
        Remove-Item Env:MEDIA_STACK_HTTPS
        $MediaStackUnattended = $true
        Read-HttpsChoice ([ordered]@{}) | Should -BeNullOrEmpty
        $MediaStackUnattended = $false
        $env:MEDIA_STACK_HTTPS = 'not a domain'
        { Read-HttpsChoice ([ordered]@{}) } | Should -Throw '*MEDIA_STACK_HTTPS*'
    }
}

Describe 'New-StackPassword' {
    It 'makes passwords of the asked length from unambiguous characters, different each time' {
        $one = New-StackPassword
        $one.Length | Should -Be 16
        $one | Should -Match '^[a-km-zA-HJ-NP-Z2-9]+$'
        New-StackPassword 10 | Should -HaveCount 1
        (New-StackPassword).Length | Should -Be 16
        New-StackPassword | Should -Not -Be $one
    }
}
