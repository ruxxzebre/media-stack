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
