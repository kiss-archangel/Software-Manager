# tests\SoftwareManager.Tests.ps1 — модульні й інтеграційні тести (сумісні з Pester 3.4+)

$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$repoRoot = Split-Path -Parent $here

# Підключаємо всі бекенд-модулі (явно як UTF-8 для стабільної роботи в PS 5.1 навіть без BOM)
foreach ($rel in @(
    'src\Core\Common.ps1',
    'src\Core\Catalog.ps1',
    'src\Core\Async.ps1',
    'src\Logging\Logger.ps1',
    'src\Settings\Settings.ps1',
    'src\Detection\Detection.ps1',
    'src\Update\Update.ps1',
    'src\Download\Download.ps1',
    'src\Install\Install.ps1',
    'src\Profiles\Profiles.ps1'
)) {
    $modPath = Join-Path $repoRoot $rel
    $modCode = [System.IO.File]::ReadAllText($modPath, [System.Text.Encoding]::UTF8)
    if ($modCode.Length -gt 0 -and [int]$modCode[0] -eq 0xFEFF) {
        $modCode = $modCode.Substring(1)
    }
    . ([scriptblock]::Create($modCode))
}

Describe 'PowerShell 5.1 Syntax & Encoding' {
    It 'Start.ps1 is pure ASCII without BOM (for irm | iex), other .ps1 files have UTF-8 BOM, and all parse cleanly' {
        $psFiles = Get-ChildItem -Path $repoRoot -Filter '*.ps1' -Recurse -File
        $psFiles.Count | Should BeGreaterThan 10
        $startPath = [System.IO.Path]::GetFullPath((Join-Path $repoRoot 'scripts\Start.ps1'))
        foreach ($f in $psFiles) {
            $bytes = [System.IO.File]::ReadAllBytes($f.FullName)
            $full = [System.IO.Path]::GetFullPath($f.FullName)
            $hasBom = ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF)
            if ([string]::Equals($full, $startPath, [System.StringComparison]::OrdinalIgnoreCase)) {
                $hasBom | Should Be $false
                ($bytes | Where-Object { $_ -gt 127 }).Count | Should Be 0
            } else {
                $hasBom | Should Be $true
            }
            $tokens = $null
            $errors = $null
            [System.Management.Automation.Language.Parser]::ParseFile($f.FullName, [ref]$tokens, [ref]$errors) | Out-Null
            if ($errors -and $errors.Count -gt 0) {
                throw "Syntax error in $($f.FullName): $($errors[0].Message)"
            }
        }
    }
}

Describe 'JSON Files Validation' {
    It 'All JSON files parse cleanly' {
        $jsonFiles = Get-ChildItem -Path $repoRoot -Filter '*.json' -Recurse -File
        $jsonFiles.Count | Should BeGreaterThan 6
        foreach ($f in $jsonFiles) {
            $obj = Read-SMJsonFile -Path $f.FullName
            $obj | Should Not BeNullOrEmpty
        }
    }

    It 'Catalog entries pass schema validation with unique IDs' {
        $catalog = Load-SMCatalog -CatalogPath (Join-Path $repoRoot 'catalog\programs.json')
        @($catalog).Count | Should BeGreaterThan 15
        $ids = @{}
        foreach ($entry in $catalog) {
            @($entry.validationErrors).Count | Should Be 0
            $ids.ContainsKey($entry.id) | Should Be $false
            $ids[$entry.id] = $true
        }
    }

    It 'Hides removed catalog IDs when loading catalog' {
        $full = Load-SMCatalog -CatalogPath (Join-Path $repoRoot 'catalog\programs.json')
        $filtered = Load-SMCatalog -CatalogPath (Join-Path $repoRoot 'catalog\programs.json') -HiddenIds @('7zip', 'rufus')
        @($filtered).Count | Should Be (@($full).Count - 2)
        (Get-SMCatalogEntryById -Catalog $filtered -Id '7zip') | Should Be $null
        (Get-SMCatalogEntryById -Catalog $filtered -Id 'rufus') | Should Be $null
    }

    It 'All bundled profiles reference valid catalog IDs' {
        $catalog = Load-SMCatalog -CatalogPath (Join-Path $repoRoot 'catalog\programs.json')
        $profiles = Load-SMProfiles -BundledProfilesDir (Join-Path $repoRoot 'profiles') -DataRoot (Join-Path $env:TEMP "sm-test-none-$([guid]::NewGuid().ToString('N'))")
        @($profiles).Count | Should BeGreaterThan 4
        foreach ($p in $profiles) {
            foreach ($pidVal in @($p.programIds)) {
                (Get-SMCatalogEntryById -Catalog $catalog -Id $pidVal) | Should Not BeNullOrEmpty
            }
        }
    }
}

Describe 'Core Utilities' {
    It 'Compares versions accurately' {
        (Compare-SMVersion '1.2.3' '1.2.4') | Should Be -1
        (Compare-SMVersion '2.0.0' '1.9.9') | Should Be 1
        (Compare-SMVersion 'v1.2' '1.2.0') | Should Be 0
        (Compare-SMVersion '1.0.0-beta' '1.0.0') | Should Be -1
        (Compare-SMVersion '' '1.0.0') | Should Be $null
    }

    It 'Validates trusted HTTPS URLs and blocks unsafe schemes' {
        (Test-SMUrlTrusted -Url 'https://github.com/user/repo/releases/download/v1/app.exe' -TrustedDomains @('github.com') -RequireHttps).Trusted | Should Be $true
        (Test-SMUrlTrusted -Url 'http://github.com/app.exe' -TrustedDomains @('github.com') -RequireHttps).Trusted | Should Be $false
        (Test-SMUrlTrusted -Url 'https://evil.example.com/app.exe' -TrustedDomains @('github.com') -RequireHttps).Trusted | Should Be $false
        (Test-SMUrlValid -Url 'javascript:alert(1)') | Should Be $false
    }

    It 'Protects critical Windows components from uninstallation' {
        (Test-SMIsCriticalWindowsComponent -DisplayName 'Microsoft Windows Update Health Tools' -Publisher 'Microsoft Corporation' -SystemComponentFlag '0' -PackageId '').IsCritical | Should Be $true
        (Test-SMIsCriticalWindowsComponent -DisplayName 'Security Update for Windows (KB5034441)' -Publisher 'Microsoft Corporation' -SystemComponentFlag '0' -PackageId '').IsCritical | Should Be $true
        (Test-SMIsCriticalWindowsComponent -DisplayName 'Some Internal' -Publisher 'Microsoft' -SystemComponentFlag '1' -PackageId '').IsCritical | Should Be $true
        (Test-SMIsCriticalWindowsComponent -DisplayName '7-Zip 24.08 (x64)' -Publisher 'Igor Pavlov' -SystemComponentFlag '0' -PackageId '').IsCritical | Should Be $false
    }
}

Describe 'Catalog Matching & Ambiguity Detection' {
    $catalog = Load-SMCatalog -CatalogPath (Join-Path $repoRoot 'catalog\programs.json')

    It 'Matches reliably by WinGet ID' {
        $inst = [PSCustomObject]@{
            Name = '7-Zip Custom Name'; Version = '24.08'; Publisher = ''; PackageId = '7zip.7zip'; WinGetId = '7zip.7zip'
            MatchStatus = 'Unmatched'; CatalogId = ''; MatchConfidence = 0; MatchMethod = ''; AmbiguityReason = ''
        }
        $m = Match-SMInstalledAppToCatalog -InstalledApp $inst -Catalog $catalog
        $m.MatchStatus | Should Be 'Matched'
        $m.CatalogId | Should Be '7zip'
        $m.MatchMethod | Should Be 'WinGetId'
    }

    It 'Flags ambiguous match when publisher conflicts' {
        $inst = [PSCustomObject]@{
            Name = 'Everything'; Version = '1.0'; Publisher = 'Completely Unknown Fake Corp'; PackageId = ''; WinGetId = ''
            MatchStatus = 'Unmatched'; CatalogId = ''; MatchConfidence = 0; MatchMethod = ''; AmbiguityReason = ''
        }
        $m = Match-SMInstalledAppToCatalog -InstalledApp $inst -Catalog $catalog
        $m.MatchStatus | Should Be 'Ambiguous'
    }

    It 'Does not falsely match unrelated apps' {
        $inst = [PSCustomObject]@{
            Name = 'My Random Accounting Utility'; Version = '3.1'; Publisher = 'ACME'; PackageId = ''; WinGetId = ''
            MatchStatus = 'Unmatched'; CatalogId = ''; MatchConfidence = 0; MatchMethod = ''; AmbiguityReason = ''
        }
        $m = Match-SMInstalledAppToCatalog -InstalledApp $inst -Catalog $catalog
        $m.MatchStatus | Should Be 'Unmatched'
    }
}

Describe 'WinGet Table Parsing' {
    It 'Parses winget upgrade table columns cleanly' {
        $sample = @"
Name                   Id                        Version   Available  Source
-----------------------------------------------------------------------------
7-Zip 23.01 (x64)      7zip.7zip                 23.01     24.08      winget
Visual Studio Code     Microsoft.VisualStudioCode 1.90.0   1.95.0     winget
2 upgrades available.
"@
        $rows = Parse-SMWinGetTable -RawOutput $sample
        @($rows).Count | Should Be 2
        $rows[0].Id | Should Be '7zip.7zip'
        $rows[0].Available | Should Be '24.08'
        $rows[1].Id | Should Be 'Microsoft.VisualStudioCode'
    }
}

Describe 'Install Plan & Safety' {
    $catalog = Load-SMCatalog -CatalogPath (Join-Path $repoRoot 'catalog\programs.json')

    It 'Skips already installed apps and does not invent silent flags for non-silent apps' {
        $docker = Get-SMCatalogEntryById -Catalog $catalog -Id 'docker-desktop'
        $zip7 = Get-SMCatalogEntryById -Catalog $catalog -Id '7zip'
        $installed = @(
            [PSCustomObject]@{ CatalogId = '7zip'; MatchStatus = 'Matched'; Version = '24.08'; Name = '7-Zip' }
        )
        $plan = New-SMInstallPlan -Programs @($zip7, $docker) -InstalledApps $installed -RequestedMode 'Silent' -SkipInstalled $true -WinGetAvailable $true
        $plan[0].Action | Should Be 'SkipInstalled'
        $plan[1].Action | Should Be 'Install'
        $plan[1].Mode | Should Be 'Interactive'
    }

    It 'Explains WinGet exit code -1978335107 (0x8A15007D) and falls back to StdOut' {
        $m1 = Get-SMExitCodeDescription -ExitCode -1978335107
        $m1 | Should Match '0x8A15007D'
        $m2 = Get-SMExitCodeDescription -ExitCode 42 -StdErr '' -StdOut "Line 1`nReal winget error text"
        $m2 | Should Match 'Real winget error text'
    }

    It 'Blocks uninstallation without confirmation and blocks critical Windows components' {
        $critApp = [PSCustomObject]@{
            Name = 'Microsoft Windows Security Update (KB5001234)'
            Publisher = 'Microsoft Corporation'
            Source = 'Registry'
            IsSystemComponent = $false
            IsCriticalWindows = $true
            CriticalReason = 'System'
            PackageId = ''
            WinGetId = ''
        }
        $r1 = Invoke-SMAppUninstall -InstalledApp $critApp -UserConfirmed $false
        $r1.Success | Should Be $false
        $r2 = Invoke-SMAppUninstall -InstalledApp $critApp -UserConfirmed $true -DataRoot (Join-Path $env:TEMP "sm-test-crit-$([guid]::NewGuid().ToString('N'))")
        $r2.Success | Should Be $false
        $r2.ExitCode | Should Be -2
    }
}

Describe 'Profiles, Recovery, Logging, DPAPI Token & Backups' {
    $tmpRoot = Join-Path $env:TEMP "sm-integration-$([guid]::NewGuid().ToString('N'))"
    Initialize-SMDirectories -DataRoot $tmpRoot | Out-Null

    It 'Creates, exports, imports, and deletes both user and bundled profiles' {
        $fakeBundled = Join-Path $tmpRoot 'bundled-profiles'
        New-Item -ItemType Directory -Path $fakeBundled -Force | Out-Null
        $bundledJson = Join-Path $fakeBundled 'essential.json'
        Write-SMJsonFile -Path $bundledJson -Data ([ordered]@{ schemaVersion = 1; id = 'essential'; name = 'Essential'; description = 'd'; defaultMode = 'Silent'; programIds = @('7zip') })

        $p = New-SMProfile -Name 'QA Profile' -Description 'Test desc' -ProgramIds @('7zip', 'git') -DefaultMode 'Silent' -DataRoot $tmpRoot
        $p.id | Should Be 'qa-profile'
        $exportPath = Join-Path $tmpRoot 'qa-export.json'
        Export-SMProfileToFile -Profile $p -DestinationPath $exportPath | Out-Null
        (Test-Path -LiteralPath $exportPath) | Should Be $true
        (Remove-SMProfile -ProfileId $p.id -DataRoot $tmpRoot) | Should Be $true
        $imp = Import-SMProfileFromFile -SourcePath $exportPath -DataRoot $tmpRoot
        $imp.Name | Should Be 'QA Profile'

        # Delete a bundled profile and verify it stays hidden on reload
        (Remove-SMProfile -ProfileId 'essential' -BundledProfilesDir $fakeBundled -DataRoot $tmpRoot) | Should Be $true
        $afterDel = Load-SMProfiles -BundledProfilesDir $fakeBundled -DataRoot $tmpRoot
        @($afterDel | Where-Object { $_.id -eq 'essential' }).Count | Should Be 0
    }

    It 'Persists and resumes recovery session state' {
        $plan = @(
            [PSCustomObject]@{ CatalogId = '7zip'; Name = '7-Zip'; Action = 'Install'; Reason = '' },
            [PSCustomObject]@{ CatalogId = 'git'; Name = 'Git'; Action = 'Install'; Reason = '' }
        )
        $sess = New-SMRecoverySession -ProfileId 'essential' -ProfileName 'Essential' -PlanItems $plan -Mode 'Silent' -DataRoot $tmpRoot
        Update-SMRecoveryItemStatus -Session $sess -CatalogId '7zip' -Status 'Success' -ExitCode 0 -Message 'OK' -DataRoot $tmpRoot
        $loaded = Get-SMRecoverySession -DataRoot $tmpRoot
        $loaded | Should Not BeNullOrEmpty
        @($loaded.items | Where-Object { $_.status -eq 'Pending' }).Count | Should Be 1
        Update-SMRecoveryItemStatus -Session $loaded -CatalogId 'git' -Status 'Success' -ExitCode 0 -Message 'OK' -DataRoot $tmpRoot
        (Get-SMRecoverySession -DataRoot $tmpRoot) | Should Be $null
    }

    It 'Writes, reads, and exports operation logs to TXT' {
        Write-SMLog -Operation 'Install' -AppName '7-Zip' -Source 'WinGet' -Result 'Success' -ExitCode 0 -Details 'Test OK' -DataRoot $tmpRoot | Out-Null
        $entries = Get-SMLogEntries -Operation 'Install' -DataRoot $tmpRoot
        @($entries).Count | Should Be 1
        $txtPath = Join-Path $tmpRoot 'log-export.txt'
        Export-SMLogToTxt -DestinationPath $txtPath -DataRoot $tmpRoot | Out-Null
        (Test-Path -LiteralPath $txtPath) | Should Be $true
        $content = [System.IO.File]::ReadAllText($txtPath, [System.Text.Encoding]::UTF8)
        $content | Should Match '7-Zip'
    }

    It 'Encrypts and decrypts GitHub token with DPAPI without storing plaintext in settings.json' {
        $secret = 'ghp_TestToken_1234567890ABCDEF'
        Save-SMGitHubToken -Token $secret -DataRoot $tmpRoot | Out-Null
        (Test-SMGitHubTokenStored -DataRoot $tmpRoot) | Should Be $true
        (Get-SMGitHubToken -DataRoot $tmpRoot) | Should Be $secret
        $settings = Load-SMSettings -DefaultSettingsPath (Join-Path $repoRoot 'config\default-settings.json') -DataRoot $tmpRoot
        $settings['githubToken'] = $secret
        $sPath = Save-SMSettings -Settings $settings -DataRoot $tmpRoot
        $rawSettings = [System.IO.File]::ReadAllText($sPath, [System.Text.Encoding]::UTF8)
        ($rawSettings -like "*$secret*") | Should Be $false
        Remove-SMGitHubToken -DataRoot $tmpRoot | Out-Null
        (Test-SMGitHubTokenStored -DataRoot $tmpRoot) | Should Be $false
    }

    It 'Creates and restores configuration backup' {
        $settings = Load-SMSettings -DefaultSettingsPath (Join-Path $repoRoot 'config\default-settings.json') -DataRoot $tmpRoot
        $settings.theme = 'Light'
        $bak = New-SMConfigBackup -Settings $settings -DataRoot $tmpRoot
        (Test-Path -LiteralPath $bak) | Should Be $true
        $rest = Restore-SMConfigBackup -BackupPath $bak -DataRoot $tmpRoot
        $rest.Settings.theme | Should Be 'Light'
    }

    It 'Normalizes navigation (rename, hide, reorder) while protecting Settings and Interface tabs' {
        $customNav = @{
            mainTabs = @(
                @{ id = 'Catalog';  label = 'Мої програми'; visible = $true;  order = 0 },
                @{ id = 'Settings'; label = 'Параметри';    visible = $false; order = 1 },
                @{ id = 'Home';     label = 'Старт';        visible = $false; order = 2 }
            )
            settingsTabs = @(
                @{ id = 'Interface'; label = 'Вигляд'; visible = $false; order = 0 },
                @{ id = 'Logs';      label = 'Логи';   visible = $false; order = 1 }
            )
        }
        $norm = Normalize-SMNavigation -Navigation $customNav
        $norm.mainTabs[0].id | Should Be 'Catalog'
        $norm.mainTabs[0].label | Should Be 'Мої програми'
        $settingsTab = $norm.mainTabs | Where-Object { $_.id -eq 'Settings' } | Select-Object -First 1
        $settingsTab.visible | Should Be $true
        $settingsTab.label | Should Be 'Параметри'
        $homeTab = $norm.mainTabs | Where-Object { $_.id -eq 'Home' } | Select-Object -First 1
        $homeTab.visible | Should Be $false
        $ifaceTab = $norm.settingsTabs | Where-Object { $_.id -eq 'Interface' } | Select-Object -First 1
        $ifaceTab.visible | Should Be $true
        $ifaceTab.label | Should Be 'Вигляд'
        $logsTab = $norm.settingsTabs | Where-Object { $_.id -eq 'Logs' } | Select-Object -First 1
        $logsTab.visible | Should Be $false
    }

    It 'Caches and loads catalog latest versions cleanly' {
        Save-SMCatalogVersionCache -Versions @{ '7zip' = '24.09'; 'git' = '2.48.1' } -DataRoot $tmpRoot
        $loaded = Load-SMCatalogVersionCache -DataRoot $tmpRoot
        $loaded['7zip'] | Should Be '24.09'
        $loaded['git'] | Should Be '2.48.1'
    }

    It 'Normalizes, renames, hides, reorders, and deletes catalog categories' {
        $cat = Load-SMCatalog -CatalogPath (Join-Path $repoRoot 'catalog\programs.json')
        $saved = @(
            @{ id = 'Browsers';      label = 'Браузери';  visible = $true;  order = 0; deleted = $false },
            @{ id = 'Media';         label = 'Медіа';     visible = $true;  order = 1; deleted = $false },
            @{ id = 'Gaming';        label = 'Ігри';      visible = $false; order = 2; deleted = $true  },
            @{ id = 'Communication'; label = 'Зв''язок';  visible = $false; order = 3; deleted = $false }
        )
        $norm = @(Normalize-SMCatalogCategories -SavedCategories $saved -Catalog $cat)
        $norm[0].id | Should Be 'Browsers'
        $norm[0].label | Should Be 'Браузери'
        ($norm | Where-Object { $_.id -eq 'Gaming' }).deleted | Should Be $true
        ($norm | Where-Object { $_.id -eq 'Communication' }).visible | Should Be $false
        ($norm | Where-Object { $_.id -eq 'Media' }).label | Should Be 'Медіа'
        # Auto-discovered category from catalog should also be included
        (@($norm | Where-Object { $_.id -eq 'Utilities' }).Count) | Should Be 1
    }

    It 'Cleans up test directory' {
        if (Test-Path -LiteralPath $tmpRoot) {
            Remove-Item -LiteralPath $tmpRoot -Recurse -Force -ErrorAction SilentlyContinue
        }
        (Test-Path -LiteralPath $tmpRoot) | Should Be $false
    }
}

Describe 'WPF XAML Validation' {
    It 'Loads MainWindow.xaml, Icons.xaml, Dark.xaml, and Light.xaml cleanly' {
        Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase
        $uiDirUri = ([System.Uri]((Join-Path $repoRoot 'src\UI') + '\')).AbsoluteUri
        foreach ($theme in @('Dark.xaml', 'Light.xaml')) {
            $tReader = [System.Xml.XmlReader]::Create((Join-Path $repoRoot "src\UI\Themes\$theme"))
            $tObj = [System.Windows.Markup.XamlReader]::Load($tReader)
            $tReader.Close()
            $tObj | Should Not BeNullOrEmpty
        }
        $iReader = [System.Xml.XmlReader]::Create((Join-Path $repoRoot 'src\UI\Icons.xaml'))
        $iObj = [System.Windows.Markup.XamlReader]::Load($iReader)
        $iReader.Close()
        $iObj | Should Not BeNullOrEmpty

        $xamlRaw = [System.IO.File]::ReadAllText((Join-Path $repoRoot 'src\UI\MainWindow.xaml'), [System.Text.Encoding]::UTF8)
        $xamlRaw = $xamlRaw -replace 'Source="Themes/Dark\.xaml"', "Source=`"${uiDirUri}Themes/Dark.xaml`""
        $xamlRaw = $xamlRaw -replace 'Source="Icons\.xaml"', "Source=`"${uiDirUri}Icons.xaml`""
        $wReader = [System.Xml.XmlReader]::Create((New-Object System.IO.StringReader($xamlRaw)))
        $win = [System.Windows.Markup.XamlReader]::Load($wReader)
        $wReader.Close()
        $win | Should Not BeNullOrEmpty
        $win.FindName('GridCatalog') | Should Not BeNullOrEmpty
        $win.FindName('GridInstalled') | Should Not BeNullOrEmpty
        $win.FindName('GridUpdates') | Should Not BeNullOrEmpty
        $win.FindName('GridDownloads') | Should Not BeNullOrEmpty
        $win.FindName('GridLogs') | Should Not BeNullOrEmpty
    }
}
