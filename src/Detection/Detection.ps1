# Detection\Detection.ps1 — виявлення встановлених програм і надійне зіставлення з каталогом

function Parse-SMWinGetTable {
    param([string]$RawOutput)
    if ([string]::IsNullOrWhiteSpace($RawOutput)) { return ,@() }

    $lines = $RawOutput -split "`r?`n"
    $headerIdx = -1
    $sepIdx = -1

    for ($i = 0; $i -lt $lines.Count; $i++) {
        if ($lines[$i] -match '^\s*-{10,}\s*$') {
            $sepIdx = $i
            $headerIdx = $i - 1
            break
        }
    }
    if ($headerIdx -lt 0 -or $sepIdx -lt 1) { return ,@() }

    $headerLine = $lines[$headerIdx]
    # Визначаємо позиції колонок за заголовками WinGet (Name Id Version Available Source)
    $colMatches = [regex]::Matches($headerLine, '(\S+)')
    if ($colMatches.Count -lt 2) { return ,@() }

    $cols = @()
    for ($c = 0; $c -lt $colMatches.Count; $c++) {
        $start = $colMatches[$c].Index
        $end = if ($c -lt ($colMatches.Count - 1)) { $colMatches[$c + 1].Index } else { -1 }
        $cols += [PSCustomObject]@{
            Index = $c
            Start = $start
            End   = $end
        }
    }

    $results = New-Object System.Collections.Generic.List[object]
    for ($r = $sepIdx + 1; $r -lt $lines.Count; $r++) {
        $line = $lines[$r]
        if ([string]::IsNullOrWhiteSpace($line)) { continue }
        # Ігноруємо рядки на кшталт "12 upgrades available." або прогрес-спінери
        if ($line -match '^\d+\s+upgrade' -or $line.Length -lt $cols[1].Start) { continue }

        $values = @()
        for ($c = 0; $c -lt $cols.Count; $c++) {
            $s = $cols[$c].Start
            $e = $cols[$c].End
            if ($s -ge $line.Length) {
                $values += ''
            } elseif ($e -lt 0 -or $e -ge $line.Length) {
                $values += $line.Substring($s).Trim()
            } else {
                $values += $line.Substring($s, ($e - $s)).Trim()
            }
        }

        if ([string]::IsNullOrWhiteSpace($values[0]) -and [string]::IsNullOrWhiteSpace($values[1])) { continue }
        $nameVal = $values[0]
        $idVal = if ($values.Count -ge 2) { $values[1] } else { '' }
        $verVal = if ($values.Count -ge 3) { $values[2] } else { '' }
        $availVal = ''
        $sourceVal = ''

        if ($cols.Count -ge 5) {
            $availVal = $values[3]
            $sourceVal = $values[4]
        } elseif ($cols.Count -eq 4) {
            # У winget list немає Available, 4-та колонка — Source
            $sourceVal = $values[3]
        }

        $results.Add([PSCustomObject]@{
            Name      = $nameVal
            Id        = $idVal
            Version   = $verVal
            Available = $availVal
            Source    = $sourceVal
        })
    }

    return ,$results.ToArray()
}

function Invoke-SMWinGetCommand {
    param(
        [Parameter(Mandatory = $true)][string]$Arguments,
        [int]$TimeoutSeconds = 90,
        [hashtable]$CancelState = $null
    )
    $wingetPath = Get-SMWinGetPath
    if (-not $wingetPath) {
        return [PSCustomObject]@{
            Available = $false
            ExitCode  = -1
            StdOut    = ''
            StdErr    = 'WinGet не встановлено або не знайдено у системі.'
            Cancelled = $false
            TimedOut  = $false
        }
    }

    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $wingetPath
    $psi.Arguments = $Arguments
    $psi.UseShellExecute = $false
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.CreateNoWindow = $true
    $psi.StandardOutputEncoding = [System.Text.Encoding]::UTF8
    $psi.StandardErrorEncoding = [System.Text.Encoding]::UTF8

    $proc = New-Object System.Diagnostics.Process
    $proc.StartInfo = $psi
    [void]$proc.Start()

    $outTask = $proc.StandardOutput.ReadToEndAsync()
    $errTask = $proc.StandardError.ReadToEndAsync()

    $deadline = (Get-Date).AddSeconds($TimeoutSeconds)
    $cancelled = $false
    $timedOut = $false

    while (-not $proc.WaitForExit(150)) {
        if ($CancelState -and $CancelState.CancelRequested) {
            $cancelled = $true
            try { $proc.Kill() } catch { }
            break
        }
        if ((Get-Date) -gt $deadline) {
            $timedOut = $true
            try { $proc.Kill() } catch { }
            break
        }
    }

    $stdOut = ''
    $stdErr = ''
    if (-not $cancelled -and -not $timedOut) {
        try { $stdOut = $outTask.GetAwaiter().GetResult() } catch { }
        try { $stdErr = $errTask.GetAwaiter().GetResult() } catch { }
    }
    $exitCode = if ($cancelled) { -999 } elseif ($timedOut) { -998 } else { $proc.ExitCode }
    $proc.Dispose()

    return [PSCustomObject]@{
        Available = $true
        ExitCode  = $exitCode
        StdOut    = $stdOut
        StdErr    = $stdErr
        Cancelled = $cancelled
        TimedOut  = $timedOut
    }
}

function Get-SMRegistryInstalledApps {
    $regPaths = @(
        @{ Path = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*'; Scope = 'Machine (64-bit)' },
        @{ Path = 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*'; Scope = 'Machine (32-bit)' },
        @{ Path = 'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*'; Scope = 'User' }
    )

    $results = New-Object System.Collections.Generic.List[object]
    $seenKeys = @{}

    foreach ($entry in $regPaths) {
        if (-not (Test-Path -Path $entry.Path)) { continue }
        $items = Get-ItemProperty -Path $entry.Path -ErrorAction SilentlyContinue
        foreach ($it in @($items)) {
            $name = [string]$it.DisplayName
            if ([string]::IsNullOrWhiteSpace($name)) { continue }
            $name = $name.Trim()

            $sysComp = [string]$it.SystemComponent
            $version = if ($it.DisplayVersion) { [string]$it.DisplayVersion } else { '' }
            $publisher = if ($it.Publisher) { [string]$it.Publisher } else { '' }
            $installLocation = if ($it.InstallLocation) { [string]$it.InstallLocation } else { '' }
            $uninstallStr = if ($it.UninstallString) { [string]$it.UninstallString } else { '' }
            $quietUninstallStr = if ($it.QuietUninstallString) { [string]$it.QuietUninstallString } else { '' }
            $installDate = if ($it.InstallDate) { [string]$it.InstallDate } else { '' }
            $regKeyName = [string]$it.PSChildName
            $isMsi = ($it.WindowsInstaller -eq 1) -or ($regKeyName -match '^\{[0-9A-Fa-f\-]{36}\}$')

            $dedupeKey = "$(Normalize-SMString $name)|$(Normalize-SMString $version)|$(Normalize-SMString $publisher)"
            if ($seenKeys.ContainsKey($dedupeKey)) { continue }
            $seenKeys[$dedupeKey] = $true

            $crit = Test-SMIsCriticalWindowsComponent -DisplayName $name -Publisher $publisher -SystemComponentFlag $sysComp -PackageId ''

            $results.Add([PSCustomObject]@{
                Name                 = $name
                Version              = $version.Trim()
                Publisher            = $publisher.Trim()
                PackageId            = if ($isMsi -and $regKeyName -match '^\{') { $regKeyName } else { '' }
                WinGetId             = ''
                Source               = 'Registry'
                Scope                = $entry.Scope
                InstallLocation      = $installLocation.Trim()
                UninstallString      = $uninstallStr.Trim()
                QuietUninstallString = $quietUninstallStr.Trim()
                InstallDate          = $installDate.Trim()
                IsMsi                = $isMsi
                IsSystemComponent    = ($sysComp -eq '1')
                IsCriticalWindows    = $crit.IsCritical
                CriticalReason       = $crit.Reason
                CatalogId            = ''
                MatchStatus          = 'Unmatched'
                MatchConfidence      = 0
                MatchMethod          = ''
                AmbiguityReason      = ''
                UpdateStatus         = 'Unknown'
            })
        }
    }

    return ,$results.ToArray()
}

function Get-SMAppxInstalledApps {
    $results = New-Object System.Collections.Generic.List[object]
    try {
        $pkgs = Get-AppxPackage -ErrorAction Stop | Where-Object {
            -not $_.IsFramework -and -not $_.IsResourcePackage -and $_.SignatureKind -ne 'System'
        }
        foreach ($p in @($pkgs)) {
            $name = [string]$p.Name
            if ([string]::IsNullOrWhiteSpace($name)) { continue }
            $pub = [string]$p.Publisher
            if ($pub -match 'CN=([^,]+)') { $pub = $matches[1].Trim('"') }
            $crit = Test-SMIsCriticalWindowsComponent -DisplayName $name -Publisher $pub -SystemComponentFlag '0' -PackageId ([string]$p.PackageFamilyName)

            $results.Add([PSCustomObject]@{
                Name                 = $name
                Version              = [string]$p.Version
                Publisher            = $pub
                PackageId            = [string]$p.PackageFullName
                WinGetId             = ''
                Source               = 'MSIX/AppX'
                Scope                = 'User'
                InstallLocation      = [string]$p.InstallLocation
                UninstallString      = "Remove-AppxPackage -Package `"$($p.PackageFullName)`""
                QuietUninstallString = ''
                InstallDate          = ''
                IsMsi                = $false
                IsSystemComponent    = $false
                IsCriticalWindows    = $crit.IsCritical
                CriticalReason       = $crit.Reason
                CatalogId            = ''
                MatchStatus          = 'Unmatched'
                MatchConfidence      = 0
                MatchMethod          = ''
                AmbiguityReason      = ''
                UpdateStatus         = 'Unknown'
            })
        }
    } catch { }
    return ,$results.ToArray()
}

function Get-SMPortableInstalledApps {
    param([string]$PortableRoot = '')
    if ([string]::IsNullOrWhiteSpace($PortableRoot)) {
        $PortableRoot = Join-Path (Get-SMDataRoot) 'Portable'
    }
    $results = New-Object System.Collections.Generic.List[object]
    if (-not (Test-Path -LiteralPath $PortableRoot)) { return ,@() }

    foreach ($dir in (Get-ChildItem -LiteralPath $PortableRoot -Directory -ErrorAction SilentlyContinue)) {
        $manifestPath = Join-Path $dir.FullName '.sm-portable.json'
        if (-not (Test-Path -LiteralPath $manifestPath)) { continue }
        try {
            $m = Read-SMJsonFile -Path $manifestPath
            $results.Add([PSCustomObject]@{
                Name                 = [string]$m.name
                Version              = if ($m.version) { [string]$m.version } else { 'Portable' }
                Publisher            = if ($m.publisher) { [string]$m.publisher } else { '' }
                PackageId            = [string]$m.catalogId
                WinGetId             = if ($m.wingetId) { [string]$m.wingetId } else { '' }
                Source               = 'Portable'
                Scope                = 'User'
                InstallLocation      = $dir.FullName
                UninstallString      = ''
                QuietUninstallString = ''
                InstallDate          = if ($m.installedAt) { [string]$m.installedAt } else { '' }
                IsMsi                = $false
                IsSystemComponent    = $false
                IsCriticalWindows    = $false
                CriticalReason       = ''
                CatalogId            = [string]$m.catalogId
                MatchStatus          = 'Matched'
                MatchConfidence      = 100
                MatchMethod          = 'PortableManifest'
                AmbiguityReason      = ''
                UpdateStatus         = 'Unknown'
            })
        } catch { }
    }
    return ,$results.ToArray()
}

function Get-SMWinGetInstalledApps {
    param([hashtable]$CancelState = $null)
    $cmdRes = Invoke-SMWinGetCommand -Arguments 'list --accept-source-agreements --disable-interactivity' -TimeoutSeconds 90 -CancelState $CancelState
    if (-not $cmdRes.Available -or $cmdRes.Cancelled -or $cmdRes.TimedOut) {
        return [PSCustomObject]@{
            Available = $cmdRes.Available
            Apps      = @()
            Error     = if ($cmdRes.Cancelled) { 'Скасовано користувачем.' } elseif ($cmdRes.TimedOut) { 'Перевищено час очікування WinGet.' } else { $cmdRes.StdErr }
        }
    }
    if ($cmdRes.ExitCode -ne 0 -and [string]::IsNullOrWhiteSpace($cmdRes.StdOut)) {
        return [PSCustomObject]@{
            Available = $true
            Apps      = @()
            Error     = "WinGet повернув код $($cmdRes.ExitCode): $($cmdRes.StdErr)"
        }
    }

    $rows = Parse-SMWinGetTable -RawOutput $cmdRes.StdOut
    $list = New-Object System.Collections.Generic.List[object]
    foreach ($r in @($rows)) {
        # Пропускаємо ARP\Machine\... як основний WinGet ID (залишаємо PackageId)
        $isArp = ($r.Id -like 'ARP\*')
        $isMsix = ($r.Id -like 'MSIX\*')
        $wgId = if (-not $isArp -and -not $isMsix -and -not [string]::IsNullOrWhiteSpace($r.Id)) { $r.Id } else { '' }
        $crit = Test-SMIsCriticalWindowsComponent -DisplayName $r.Name -Publisher '' -SystemComponentFlag '0' -PackageId $r.Id

        $list.Add([PSCustomObject]@{
            Name                 = $r.Name
            Version              = $r.Version
            Publisher            = ''
            PackageId            = $r.Id
            WinGetId             = $wgId
            Source               = if (-not [string]::IsNullOrEmpty($wgId)) { 'WinGet' } else { 'WinGet (ARP/MSIX)' }
            Scope                = ''
            InstallLocation      = ''
            UninstallString      = ''
            QuietUninstallString = ''
            InstallDate          = ''
            IsMsi                = $false
            IsSystemComponent    = $false
            IsCriticalWindows    = $crit.IsCritical
            CriticalReason       = $crit.Reason
            CatalogId            = ''
            MatchStatus          = 'Unmatched'
            MatchConfidence      = 0
            MatchMethod          = ''
            AmbiguityReason      = ''
            UpdateStatus         = 'Unknown'
        })
    }

    return [PSCustomObject]@{
        Available = $true
        Apps      = $list.ToArray()
        Error     = ''
    }
}

function Match-SMInstalledAppToCatalog {
    param(
        [Parameter(Mandatory = $true)]$InstalledApp,
        [Parameter(Mandatory = $true)][object[]]$Catalog
    )
    if ($InstalledApp.MatchMethod -eq 'PortableManifest' -and -not [string]::IsNullOrWhiteSpace($InstalledApp.CatalogId)) {
        return $InstalledApp
    }

    $candidates = New-Object System.Collections.Generic.List[object]
    $appNameNorm = Normalize-SMString -Value $InstalledApp.Name
    $appNameStripped = Strip-SMVersionAndArch -Name $InstalledApp.Name
    $appPubNorm = Normalize-SMString -Value $InstalledApp.Publisher
    $appWgNorm = Normalize-SMString -Value $InstalledApp.WinGetId
    $appPkgNorm = Normalize-SMString -Value $InstalledApp.PackageId

    foreach ($cat in @($Catalog)) {
        $score = 0
        $method = ''
        $catWgNorm = Normalize-SMString -Value $cat.wingetId
        $catNameNorm = Normalize-SMString -Value $cat.name
        $catNameStripped = Strip-SMVersionAndArch -Name $cat.name
        $catPubNorm = Normalize-SMString -Value $cat.publisher
        $catExpPubNorm = Normalize-SMString -Value $cat.expectedPublisher
        $catIdNorm = Normalize-SMString -Value $cat.id

        # 1. Точний збіг WinGet ID (найнадійніший)
        if (-not [string]::IsNullOrEmpty($appWgNorm) -and -not [string]::IsNullOrEmpty($catWgNorm) -and $appWgNorm -eq $catWgNorm) {
            $score = 100
            $method = 'WinGetId'
        }
        # 2. Точний збіг Package ID
        elseif (-not [string]::IsNullOrEmpty($appPkgNorm) -and -not [string]::IsNullOrEmpty($catWgNorm) -and $appPkgNorm -eq $catWgNorm) {
            $score = 96
            $method = 'PackageId'
        }
        elseif (-not [string]::IsNullOrEmpty($appPkgNorm) -and $appPkgNorm -eq $catIdNorm) {
            $score = 92
            $method = 'CatalogId'
        }
        # 3. Точний нормалізований збіг назви
        elseif (-not [string]::IsNullOrEmpty($appNameNorm) -and $appNameNorm -eq $catNameNorm) {
            $score = 88
            $method = 'ExactName'
        }
        # 4. Точний збіг аліасу
        else {
            foreach ($alias in @($cat.aliases)) {
                $aNorm = Normalize-SMString -Value $alias
                if (-not [string]::IsNullOrEmpty($aNorm) -and $aNorm -eq $appNameNorm) {
                    $score = 84
                    $method = 'Alias'
                    break
                }
            }
        }
        # 5. Збіг очищеної назви (без архітектури та номера версії) — тільки якщо >= 4 символи
        if ($score -eq 0 -and $appNameStripped.Length -ge 4 -and $catNameStripped.Length -ge 4) {
            if ($appNameStripped -eq $catNameStripped) {
                $score = 72
                $method = 'NormalizedName'
            } else {
                foreach ($alias in @($cat.aliases)) {
                    $aStripped = Strip-SMVersionAndArch -Name $alias
                    if ($aStripped.Length -ge 4 -and $aStripped -eq $appNameStripped) {
                        $score = 68
                        $method = 'NormalizedAlias'
                        break
                    }
                }
            }
        }

        if ($score -eq 0) { continue }

        # Бонус / перевірка видавця
        $publisherMatch = $false
        $publisherConflict = $false
        if (-not [string]::IsNullOrEmpty($appPubNorm) -and (-not [string]::IsNullOrEmpty($catPubNorm) -or -not [string]::IsNullOrEmpty($catExpPubNorm))) {
            $pubRef = $catPubNorm
            $expRef = $catExpPubNorm
            if (($pubRef -and ($appPubNorm.Contains($pubRef) -or $pubRef.Contains($appPubNorm))) -or
                ($expRef -and ($appPubNorm.Contains($expRef) -or $expRef.Contains($appPubNorm)))) {
                $publisherMatch = $true
                $score = [Math]::Min(100, $score + 8)
            } else {
                # Явна розбіжність видавця при збігу лише за назвою
                if ($method -notin @('WinGetId', 'PackageId')) {
                    $publisherConflict = $true
                }
            }
        }

        $candidates.Add([PSCustomObject]@{
            CatalogId         = $cat.id
            CatalogName       = $cat.name
            Score             = $score
            Method            = $method
            PublisherMatch    = $publisherMatch
            PublisherConflict = $publisherConflict
        })
    }

    if ($candidates.Count -eq 0) {
        $InstalledApp.MatchStatus = 'Unmatched'
        $InstalledApp.CatalogId = ''
        $InstalledApp.MatchConfidence = 0
        $InstalledApp.MatchMethod = ''
        $InstalledApp.AmbiguityReason = ''
        return $InstalledApp
    }

    $sorted = @($candidates | Sort-Object Score -Descending)
    $top = $sorted[0]

    # Перевірка неоднозначності:
    # 1) Два кандидати з близьким балом
    if ($sorted.Count -ge 2 -and ($top.Score - $sorted[1].Score) -le 6) {
        $InstalledApp.MatchStatus = 'Ambiguous'
        $InstalledApp.CatalogId = $top.CatalogId
        $InstalledApp.MatchConfidence = $top.Score
        $InstalledApp.MatchMethod = $top.Method
        $InstalledApp.AmbiguityReason = "Кілька схожих записів каталогу: '$($top.CatalogName)' і '$($sorted[1].CatalogName)'."
        return $InstalledApp
    }

    # 2) Збіг лише за назвою/аліасом із конфліктом видавця
    if ($top.PublisherConflict) {
        $InstalledApp.MatchStatus = 'Ambiguous'
        $InstalledApp.CatalogId = $top.CatalogId
        $InstalledApp.MatchConfidence = $top.Score
        $InstalledApp.MatchMethod = $top.Method
        $InstalledApp.AmbiguityReason = "Назва збігається з '$($top.CatalogName)', але видавець інший ('$($InstalledApp.Publisher)')."
        return $InstalledApp
    }

    # 3) Низький/середній бал без підтвердження видавця
    if ($top.Score -lt 80 -and -not $top.PublisherMatch) {
        $InstalledApp.MatchStatus = 'Ambiguous'
        $InstalledApp.CatalogId = $top.CatalogId
        $InstalledApp.MatchConfidence = $top.Score
        $InstalledApp.MatchMethod = $top.Method
        $InstalledApp.AmbiguityReason = "Слабкий збіг лише за назвою без підтвердження WinGet ID або видавця."
        return $InstalledApp
    }

    $InstalledApp.MatchStatus = 'Matched'
    $InstalledApp.CatalogId = $top.CatalogId
    $InstalledApp.MatchConfidence = $top.Score
    $InstalledApp.MatchMethod = $top.Method
    $InstalledApp.AmbiguityReason = ''
    return $InstalledApp
}

function Get-SMAllInstalledApps {
    param(
        [Parameter(Mandatory = $true)][object[]]$Catalog,
        [string]$PortableRoot = '',
        [switch]$IncludeSystemComponents,
        [switch]$IncludeAppx,
        [switch]$UseWinGet = $true,
        [hashtable]$CancelState = $null
    )
    $warnings = New-Object System.Collections.Generic.List[string]
    $merged = New-Object System.Collections.Generic.List[object]
    $byNormName = @{}

    # 1. Реєстр Windows
    $regApps = Get-SMRegistryInstalledApps
    foreach ($app in @($regApps)) {
        if (-not $IncludeSystemComponents -and $app.IsSystemComponent) { continue }
        $key = Normalize-SMString -Value $app.Name
        if (-not [string]::IsNullOrEmpty($key)) {
            $byNormName[$key] = $merged.Count
        }
        $merged.Add($app)
    }

    # 2. Портативні програми зі збереженим маніфестом
    $portableApps = Get-SMPortableInstalledApps -PortableRoot $PortableRoot
    foreach ($pApp in @($portableApps)) {
        $merged.Add($pApp)
    }

    # 3. WinGet list (збагачує існуючі записи WinGet ID та додає відсутні)
    $wingetAvailable = $false
    if ($UseWinGet) {
        $wgRes = Get-SMWinGetInstalledApps -CancelState $CancelState
        $wingetAvailable = $wgRes.Available
        if (-not [string]::IsNullOrWhiteSpace($wgRes.Error)) {
            $warnings.Add($wgRes.Error)
        }
        foreach ($wApp in @($wgRes.Apps)) {
            $key = Normalize-SMString -Value $wApp.Name
            $strippedKey = Strip-SMVersionAndArch -Name $wApp.Name
            $existingIdx = -1
            if ($byNormName.ContainsKey($key)) {
                $existingIdx = $byNormName[$key]
            } elseif ($strippedKey.Length -ge 4) {
                for ($i = 0; $i -lt $merged.Count; $i++) {
                    if ($merged[$i].Source -eq 'Registry' -and (Strip-SMVersionAndArch $merged[$i].Name) -eq $strippedKey) {
                        $existingIdx = $i
                        break
                    }
                }
            }

            if ($existingIdx -ge 0) {
                $target = $merged[$existingIdx]
                if ([string]::IsNullOrWhiteSpace($target.WinGetId) -and -not [string]::IsNullOrWhiteSpace($wApp.WinGetId)) {
                    $target.WinGetId = $wApp.WinGetId
                    $target.Source = 'Registry + WinGet'
                }
                if ([string]::IsNullOrWhiteSpace($target.PackageId) -and -not [string]::IsNullOrWhiteSpace($wApp.PackageId)) {
                    $target.PackageId = $wApp.PackageId
                }
                if ([string]::IsNullOrWhiteSpace($target.Version) -and -not [string]::IsNullOrWhiteSpace($wApp.Version)) {
                    $target.Version = $wApp.Version
                }
            } else {
                # Не дублюємо записи MSIX, якщо вони вже будуть скановані або є суто технічними
                if (-not [string]::IsNullOrEmpty($key)) {
                    $byNormName[$key] = $merged.Count
                }
                $merged.Add($wApp)
            }
        }
    }

    # 4. Опціонально AppX / MSIX
    if ($IncludeAppx) {
        $appxApps = Get-SMAppxInstalledApps
        foreach ($ax in @($appxApps)) {
            $key = Normalize-SMString -Value $ax.Name
            if (-not $byNormName.ContainsKey($key)) {
                $byNormName[$key] = $merged.Count
                $merged.Add($ax)
            }
        }
    }

    # 5. Зіставлення з каталогом
    foreach ($app in $merged) {
        $null = Match-SMInstalledAppToCatalog -InstalledApp $app -Catalog $Catalog
    }

    $sorted = @($merged | Sort-Object Name)
    return [PSCustomObject]@{
        Apps            = $sorted
        WinGetAvailable = $wingetAvailable
        Warnings        = $warnings.ToArray()
        ScannedAt       = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss')
    }
}
