BeforeAll {
    $env:MEDIA_STACK_NO_RUN = '1'
    . (Join-Path $PSScriptRoot '..\uninstall.ps1')
    function New-Install([string]$Path) {
        New-Item -ItemType Directory -Force -Path (Join-Path $Path 'gluetun') | Out-Null
        Set-Content -LiteralPath (Join-Path $Path 'docker-compose.yml') -Value 'name: media-stack'
    }
}

Describe 'Get-DataDir' {
    It 'reads a quoted value and normalises forward slashes' {
        $dir = (Join-Path $TestDrive 'Library') -replace '\\', '/'
        $path = Join-Path $TestDrive '.env'
        Set-Content -LiteralPath $path -Value "TZ='Etc/UTC'", "DATA_DIR='$dir'", "JELLYFIN_PASSWORD='x'"
        Get-DataDir $path $TestDrive | Should -Be ([IO.Path]::GetFullPath($dir))
    }

    It 'reads an unquoted value' {
        $dir = Join-Path $TestDrive 'Library'
        $path = Join-Path $TestDrive '.env'
        Set-Content -LiteralPath $path -Value "DATA_DIR=$dir"
        Get-DataDir $path $TestDrive | Should -Be ([IO.Path]::GetFullPath($dir))
    }

    It 'resolves a relative value against the install folder' {
        $path = Join-Path $TestDrive '.env'
        Set-Content -LiteralPath $path -Value "DATA_DIR='Media'"
        Get-DataDir $path $TestDrive | Should -Be (Join-Path ([IO.Path]::GetFullPath($TestDrive)) 'Media')
    }

    It 'returns nothing without a file, a DATA_DIR line or a value' {
        Get-DataDir (Join-Path $TestDrive 'missing.env') $TestDrive | Should -BeNullOrEmpty
        $path = Join-Path $TestDrive '.env'
        Set-Content -LiteralPath $path -Value "TZ='Etc/UTC'"
        Get-DataDir $path $TestDrive | Should -BeNullOrEmpty
        Set-Content -LiteralPath $path -Value "DATA_DIR=''"
        Get-DataDir $path $TestDrive | Should -BeNullOrEmpty
    }
}

Describe 'Test-PathInside' {
    It 'is true for the folder itself and for what is below it' {
        $root = Join-Path $TestDrive 'media-stack'
        Test-PathInside $root $root | Should -BeTrue
        Test-PathInside "$root\" $root | Should -BeTrue
        Test-PathInside (Join-Path $root 'Media') $root | Should -BeTrue
    }

    It 'is false for a sibling that only shares the name prefix, and for a parent' {
        $root = Join-Path $TestDrive 'media-stack'
        Test-PathInside (Join-Path $TestDrive 'media-stack2') $root | Should -BeFalse
        Test-PathInside $TestDrive $root | Should -BeFalse
    }
}

Describe 'Get-RootProblem' {
    It 'refuses a drive root and the user folder' {
        Get-RootProblem ([IO.Path]::GetPathRoot($TestDrive)) | Should -Match 'drive root'
        Get-RootProblem (Get-UserFolder) | Should -Match 'user folder'
    }

    It 'refuses a folder that is not an install' {
        $other = Join-Path $TestDrive 'other'
        New-Item -ItemType Directory -Path $other | Out-Null
        Get-RootProblem $other | Should -Match 'does not look like'
    }

    It 'accepts an install and a folder that is already gone' {
        $root = Join-Path $TestDrive 'media-stack'
        New-Install $root
        Get-RootProblem $root | Should -BeNullOrEmpty
        Get-RootProblem (Join-Path $TestDrive 'gone') | Should -BeNullOrEmpty
    }
}

Describe 'Get-RemovalPlan' {
    BeforeAll {
        $script:root = Join-Path $TestDrive 'media-stack'
        $script:children = '.env', 'gluetun', 'docker-compose.yml', 'Media', 'notes.txt'
    }

    It 'deletes the whole folder when the library is elsewhere' {
        (Get-RemovalPlan $root (Join-Path $TestDrive 'Library') $children).WholeFolder | Should -BeTrue
        (Get-RemovalPlan $root $null $children).WholeFolder | Should -BeTrue
    }

    It 'deletes the whole folder when it sits inside the library folder' {
        (Get-RemovalPlan $root $TestDrive $children).WholeFolder | Should -BeTrue
    }

    It 'spares the entry that holds a library inside the install folder' {
        $plan = Get-RemovalPlan $root (Join-Path $root 'Media\tv') $children
        $plan.WholeFolder | Should -BeFalse
        $plan.Delete | Should -Not -Contain 'Media'
        $plan.Delete | Should -Contain '.env'
        $plan.Delete | Should -Contain 'gluetun'
    }

    It 'deletes only known stack files when the library is the install folder itself' {
        $plan = Get-RemovalPlan $root $root $children
        $plan.WholeFolder | Should -BeFalse
        @($plan.Delete) | Should -Be @('.env', 'gluetun', 'docker-compose.yml')
    }
}

Describe 'Remove-Tree' {
    It 'removes the folder' {
        $root = Join-Path $TestDrive 'media-stack'
        New-Install $root
        $problems = New-Object 'System.Collections.Generic.List[string]'
        Remove-Tree $root $problems
        $root | Should -Not -Exist
        $problems.Count | Should -Be 0
    }

    It 'removes a link to the library without touching the library' {
        $library = Join-Path $TestDrive 'Library'
        New-Item -ItemType Directory -Path (Join-Path $library 'tv') | Out-Null
        Set-Content -LiteralPath (Join-Path $library 'tv\episode.mkv') -Value 'keep'
        $root = Join-Path $TestDrive 'media-stack'
        New-Install $root
        try {
            New-Item -ItemType SymbolicLink -Path (Join-Path $root 'Media') -Target $library -ErrorAction Stop | Out-Null
        } catch {
            Set-ItResult -Skipped -Because 'symbolic links need elevation on this machine'
            return
        }
        $problems = New-Object 'System.Collections.Generic.List[string]'
        Remove-Tree $root $problems
        $root | Should -Not -Exist
        (Join-Path $library 'tv\episode.mkv') | Should -Exist
        $problems.Count | Should -Be 0
    }
}

Describe 'Get-EnvValue' {
    It 'reads one setting and nothing for a missing or empty one' {
        $path = Join-Path $TestDrive '.env'
        Set-Content -LiteralPath $path -Value "HTTPS_DOMAIN='media.app'", "HTTPS_CA_THUMBPRINT='0123456789ABCDEF0123456789ABCDEF01234567'", "HTTPS_PORT=''"
        Get-EnvValue $path 'HTTPS_CA_THUMBPRINT' | Should -Be '0123456789ABCDEF0123456789ABCDEF01234567'
        Get-EnvValue $path 'HTTPS_PORT' | Should -BeNullOrEmpty
        Get-EnvValue $path 'DATA_DIR' | Should -BeNullOrEmpty
        Get-EnvValue (Join-Path $TestDrive 'missing.env') 'DATA_DIR' | Should -BeNullOrEmpty
    }
}

Describe 'HTTPS helpers shared with install.ps1' {
    It '<Name> is the same in both scripts' -ForEach @(
        @{ Name = 'Test-Windows' }, @{ Name = 'Get-HostsPath' }, @{ Name = 'Set-HostsBlock' }, @{ Name = 'Update-HostsFile' },
        @{ Name = 'Get-PemCertificate' }, @{ Name = 'Open-UserRootStore' }, @{ Name = 'Test-TrustedCa' }, @{ Name = 'Remove-TrustedCa' }
    ) {
        $here = (Get-Command $Name).Definition
        $there = & {
            . (Join-Path $PSScriptRoot '..\install.ps1')
            (Get-Command $Name).Definition
        }
        $here | Should -BeExactly $there
    }

    It 'removes the block the installer writes' {
        $text = "127.0.0.1 localhost`r`n"
        $withBlock = & {
            . (Join-Path $PSScriptRoot '..\install.ps1')
            Set-HostsBlock $text (Get-StackHostName 'media.app')
        }
        $withBlock | Should -Match 'qbittorrent\.media\.app'
        Set-HostsBlock $withBlock @() | Should -BeExactly $text
    }
}
