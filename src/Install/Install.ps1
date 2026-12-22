# Install\Install.ps1 — планування, встановлення (WinGet/EXE/MSI/MSIX/ZIP) та безпечне видалення програм

function Get-SMExitCodeDescription {
    param(
        [int]$ExitCode,
        [string]$StdErr = '',
        [string]$StdOut = ''
    )
    switch ($ExitCode) {
        0           { return 'Успішно завершено.' }
        1602        { return 'Встановлення скасовано користувачем (1602).' }
        1603        { return 'Критична помилка інсталятора MSI (1603). Перевірте права адміністратора або закрийте програму.' }
        1618        { return 'Інший інсталятор уже виконується (1618). Зачекайте і повторіть спробу.' }
        1619        { return 'Пакет інсталяції не вдалося відкрити (1619).' }
        1638        { return 'Інша версія цієї програми вже встановлена (1638).' }
        1641        { return 'Успішно. Інсталятор ініціював перезавантаження (1641).' }
        3010        { return 'Успішно. Для завершення потрібне перезавантаження Windows (3010).' }
        -999        { return 'Операцію скасовано користувачем.' }
        -998        { return 'Перевищено час очікування процесу.' }
        -1978335216 { return 'Помилка виконання команди WinGet або невірні аргументи (0x8A150010).' }
        -1978335212 { return 'Пакет не знайдено у джерелах WinGet (0x8A150014).' }
        -1978335189 { return 'Оновлення не знайдено або вже встановлено актуальну версію (WinGet).' }
        -1978335188 { return 'Немає новішої версії пакета (WinGet).' }
        -1978335184 { return 'Знайдено кілька пакетів — уточніть WinGet ID (0x8A150030).' }
        -1978335152 { return 'Не знайдено сумісного інсталятора для цієї системи/архітектури (0x8A150050).' }
        -1978335107 { return 'WinGet забороняє дію для user-scope / portable пакета в режимі Адміністратора (0x8A15007D). Перезапустіть Software Manager у звичайному PowerShell без прав адміністратора.' }
        default {
            $hex = '0x{0:X8}' -f ($ExitCode -band 0xFFFFFFFF)
            $raw = if (-not [string]::IsNullOrWhiteSpace($StdErr)) { $StdErr } else { $StdOut }
            $detail = ''
            if (-not [string]::IsNullOrWhiteSpace($raw)) {
                $cleanLines = @($raw -split "`r?`n" | ForEach-Object { $_.Trim() } | Where-Object { $_ -and $_ -notmatch '^[\\|/\-]+$' })
                if ($cleanLines.Count -gt 0) {
                    $tail = ($cleanLines | Select-Object -Last 2) -join ' '
                    if ($tail.Length -gt 240) { $tail = $tail.Substring(0, 240) + '...' }
                    $detail = " Деталі: $tail"
                }
            }
            return "Процес завершився з кодом $ExitCode ($hex).$detail"
        }
    }
}

function New-SMInstallPlan {
    param(
        [Parameter(Mandatory = $true)][object[]]$Programs,
        [object[]]$InstalledApps = @(),
        [ValidateSet('Silent', 'Interactive')][string]$RequestedMode = 'Silent',
        [bool]$SkipInstalled = $true,
        [bool]$PreferWinGet = $true,
        [bool]$WinGetAvailable = (Test-SMWinGetAvailable),
        [string[]]$TrustedDomains = @()
    )
    $plan = New-Object System.Collections.Generic.List[object]
    $sysArch = Get-SMSystemArchitecture

    foreach ($p in @($Programs)) {
        if ($null -eq $p) { continue }

        # Перевіряємо, чи вже встановлено
        $matchedApp = $null
        $ambiguousApp = $null
        foreach ($inst in @($InstalledApps)) {
            if ($inst.CatalogId -and [string]::Equals($inst.CatalogId, $p.id, [System.StringComparison]::OrdinalIgnoreCase)) {
                if ($inst.MatchStatus -eq 'Matched') { $matchedApp = $inst; break }
                if ($inst.MatchStatus -eq 'Ambiguous') { $ambiguousApp = $inst }
            }
        }

        $effectiveSource = ''
        $effectiveMode = $RequestedMode
        $installArgs = ''
        $action = 'Install'
        $reason = ''

        if ($SkipInstalled -and $matchedApp) {
            $action = 'SkipInstalled'
            $reason = "Вже встановлено (версія $($matchedApp.Version))."
        } elseif ($p.architectures -and $p.architectures.Count -gt 0 -and ($p.architectures -notcontains $sysArch)) {
            $action = 'Unavailable'
            $reason = "Архітектура системи ($sysArch) не вказана у підтримуваних ($($p.architectures -join ', '))."
        } elseif ($PreferWinGet -and -not [string]::IsNullOrWhiteSpace($p.wingetId) -and $WinGetAvailable -and $p.sourceType -ne 'portable_zip') {
            $effectiveSource = "WinGet ($($p.wingetId))"
            if ($RequestedMode -eq 'Silent' -and -not $p.supportsSilent) {
                $effectiveMode = 'Interactive'
                $reason = 'Цей інсталятор не підтримує тихий режим — буде використано звичайний режим.'
            }
        } elseif ($p.sourceType -eq 'direct' -or $p.sourceType -eq 'portable_zip') {
            $trust = Test-SMUrlTrusted -Url $p.downloadUrl -TrustedDomains $TrustedDomains -RequireHttps
            if (-not $trust.Trusted) {
                $action = 'BlockedUntrusted'
                $reason = $trust.Reason
            } else {
                $effectiveSource = if ($p.sourceType -eq 'portable_zip') { "Portable ZIP ($($trust.Host))" } else { "Пряме посилання ($($trust.Host))" }
                if ($p.sourceType -eq 'portable_zip') {
                    $effectiveMode = 'Portable'
                } elseif ($RequestedMode -eq 'Silent') {
                    if ($p.supportsSilent -and -not [string]::IsNullOrWhiteSpace($p.silentArgs)) {
                        $installArgs = $p.silentArgs
                    } elseif ($p.installerType -eq 'msi') {
                        # MSI має стандартизований параметр тихого встановлення лише якщо supportsSilent=$true
                        $effectiveMode = 'Interactive'
                        $installArgs = $p.interactiveArgs
                        $reason = 'Для цього пакета не підтверджено тихий режим — обрано інтерактивний.'
                    } else {
                        $effectiveMode = 'Interactive'
                        $installArgs = $p.interactiveArgs
                        $reason = 'Тихі параметри не вказано для цього інсталятора — обрано звичайний режим.'
                    }
                } else {
                    $installArgs = $p.interactiveArgs
                }
            }
        } elseif ($p.sourceType -eq 'manual') {
            $action = 'ManualWebsite'
            $effectiveSource = 'Офіційний сайт'
            $reason = 'Автоматичне встановлення недоступне — відкрийте офіційний сайт вручну.'
        } elseif (-not [string]::IsNullOrWhiteSpace($p.wingetId) -and -not $WinGetAvailable) {
            $action = 'Unavailable'
            $reason = 'WinGet недоступний, а пряме посилання не налаштовано.'
        } else {
            $action = 'MissingSource'
            $reason = 'Не налаштовано джерело встановлення.'
        }

        if ($ambiguousApp -and -not $matchedApp -and $action -eq 'Install') {
            $reason = "Увага: схожий запис вже є ('$($ambiguousApp.Name)'). $($ambiguousApp.AmbiguityReason) $reason".Trim()
        }

        $plan.Add([PSCustomObject]@{
            CatalogId       = $p.id
            Name            = $p.name
            Publisher       = $p.publisher
            Action          = $action
            SourceText      = $effectiveSource
            Mode            = $effectiveMode
            Arguments       = $installArgs
            InstallerType   = $p.installerType
            RequiresAdmin   = ($p.requiresAdmin -eq $true)
            OfficialUrl     = $p.officialUrl
            DownloadUrl     = $p.downloadUrl
            WinGetId        = $p.wingetId
            Reason          = $reason
            IsAlreadyInstalled = ($null -ne $matchedApp)
            InstalledVersion   = if ($matchedApp) { $matchedApp.Version } else { '' }
        })
    }

    return ,$plan.ToArray()
}

function Expand-SMPortableZip {
    param(
        [Parameter(Mandatory = $true)][string]$ZipPath,
        [Parameter(Mandatory = $true)][string]$DestinationDir,
        [Parameter(Mandatory = $true)]$CatalogEntry
    )
    Add-Type -AssemblyName System.IO.Compression.FileSystem -ErrorAction Stop
    if (Test-Path -LiteralPath $DestinationDir) {
        Remove-Item -LiteralPath $DestinationDir -Recurse -Force
    }
    New-Item -ItemType Directory -Path $DestinationDir -Force | Out-Null
    [System.IO.Compression.ZipFile]::ExtractToDirectory($ZipPath, $DestinationDir)

    $manifest = [ordered]@{
        catalogId   = $CatalogEntry.id
        name        = $CatalogEntry.name
        publisher   = $CatalogEntry.publisher
        wingetId    = $CatalogEntry.wingetId
        version     = 'Portable'
        executable  = $CatalogEntry.portableExecutable
        installedAt = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss')
    }
    Write-SMJsonFile -Path (Join-Path $DestinationDir '.sm-portable.json') -Data $manifest -Depth 4
    return $DestinationDir
}

function Invoke-SMAppInstall {
    param(
        [Parameter(Mandatory = $true)]$Program,
        [ValidateSet('Silent', 'Interactive')][string]$Mode = 'Silent',
        [bool]$PreferWinGet = $true,
        [string]$DownloadDirectory = '',
        [string]$PortableDirectory = '',
        [string[]]$TrustedDomains = @(),
        [bool]$VerifyAuthenticode = $true,
        [bool]$VerifySha256WhenProvided = $true,
        [bool]$UserConfirmed = $false,
        [hashtable]$CancelState = $null,
        [string]$DataRoot = (Get-SMDataRoot)
    )
    if (-not $UserConfirmed) {
        return [PSCustomObject]@{
            Success  = $false
            Skipped  = $false
            ExitCode = -1
            Source   = ''
            Message  = 'Операцію не підтверджено користувачем.'
        }
    }

    if ([string]::IsNullOrWhiteSpace($DownloadDirectory)) {
        $DownloadDirectory = Join-Path $DataRoot 'Downloads'
    }
    if ([string]::IsNullOrWhiteSpace($PortableDirectory)) {
        $PortableDirectory = Join-Path $DataRoot 'Portable'
    }

    $wingetAvailable = Test-SMWinGetAvailable
    $effectiveMode = if ($Mode -eq 'Silent' -and $Program.supportsSilent) { 'Silent' } else { 'Interactive' }

    # 1. Portable ZIP сценарій
    if ($Program.sourceType -eq 'portable_zip') {
        $safeFile = Get-SMSafeFileName -Name "$($Program.id).zip"
        $zipPath = Join-Path $DownloadDirectory $safeFile
        $dl = Invoke-SMFileDownload -Url $Program.downloadUrl -DestinationPath $zipPath -Name $Program.name -ExpectedSha256 $Program.expectedSha256 -ExpectedPublisher $Program.expectedPublisher -TrustedDomains $TrustedDomains -VerifyAuthenticode $VerifyAuthenticode -VerifySha256WhenProvided $VerifySha256WhenProvided -CancelState $CancelState -DataRoot $DataRoot
        if (-not $dl.Success) {
            return [PSCustomObject]@{ Success = $false; Skipped = $false; ExitCode = -1; Source = 'Portable ZIP'; Message = $dl.ErrorMessage }
        }
        try {
            $sub = if (-not [string]::IsNullOrWhiteSpace($Program.portableExtractSubfolder)) { Get-SMSafeFileName $Program.portableExtractSubfolder } else { Get-SMSafeFileName $Program.id }
            $targetDir = Join-Path $PortableDirectory $sub
            [void](Expand-SMPortableZip -ZipPath $zipPath -DestinationDir $targetDir -CatalogEntry $Program)
            $msg = "Портативну програму розпаковано до: $targetDir"
            [void](Write-SMLog -Operation 'Install' -AppName $Program.name -Source 'Portable ZIP' -Result 'Success' -ExitCode 0 -Details $msg -DataRoot $DataRoot)
            return [PSCustomObject]@{ Success = $true; Skipped = $false; ExitCode = 0; Source = 'Portable ZIP'; Message = $msg }
        } catch {
            $msg = "Помилка розпакування ZIP: $($_.Exception.Message)"
            [void](Write-SMLog -Operation 'Install' -AppName $Program.name -Source 'Portable ZIP' -Result 'Error' -ErrorMessage $msg -DataRoot $DataRoot)
            return [PSCustomObject]@{ Success = $false; Skipped = $false; ExitCode = -1; Source = 'Portable ZIP'; Message = $msg }
        }
    }

    # 2. WinGet встановлення
    if ($PreferWinGet -and -not [string]::IsNullOrWhiteSpace($Program.wingetId) -and $wingetAvailable) {
        $modeArg = if ($effectiveMode -eq 'Silent') { '--silent --disable-interactivity' } else { '--interactive' }
        $wgArgs = "install --id `"$($Program.wingetId)`" --exact $modeArg --accept-package-agreements --accept-source-agreements"
        $res = Invoke-SMWinGetCommand -Arguments $wgArgs -TimeoutSeconds 900 -CancelState $CancelState
        $ok = ($res.Available -and -not $res.Cancelled -and -not $res.TimedOut -and ($res.ExitCode -eq 0 -or $res.ExitCode -eq 3010 -or $res.ExitCode -eq 1641))
        $msg = if ($res.Cancelled) { 'Встановлення скасовано.' }
               elseif ($res.TimedOut) { 'Перевищено час очікування встановлення.' }
               else { Get-SMExitCodeDescription -ExitCode $res.ExitCode -StdErr $res.StdErr -StdOut $res.StdOut }
        $logStatus = if ($res.Cancelled) { 'Cancelled' } elseif ($ok) { 'Success' } else { 'Error' }
        [void](Write-SMLog -Operation 'Install' -AppName $Program.name -Source "WinGet:$($Program.wingetId)" -Result $logStatus -ExitCode $res.ExitCode -ErrorMessage $(if ($ok) { '' } else { $msg }) -Details "Режим: $effectiveMode" -DataRoot $DataRoot)
        return [PSCustomObject]@{
            Success  = $ok
            Skipped  = $false
            ExitCode = $res.ExitCode
            Source   = "WinGet:$($Program.wingetId)"
            Message  = $msg
        }
    }

    # 3. Пряме завантаження інсталятора (EXE / MSI / MSIX)
    if ($Program.sourceType -eq 'direct' -and -not [string]::IsNullOrWhiteSpace($Program.downloadUrl)) {
        $ext = ".$($Program.installerType)"
        if ($ext -notin @('.exe', '.msi', '.msix')) { $ext = '.exe' }
        $safeFile = Get-SMSafeFileName -Name "$($Program.id)$ext"
        $filePath = Join-Path $DownloadDirectory $safeFile

        $dl = Invoke-SMFileDownload -Url $Program.downloadUrl -DestinationPath $filePath -Name $Program.name -ExpectedSha256 $Program.expectedSha256 -ExpectedPublisher $Program.expectedPublisher -TrustedDomains $TrustedDomains -VerifyAuthenticode $VerifyAuthenticode -VerifySha256WhenProvided $VerifySha256WhenProvided -CancelState $CancelState -DataRoot $DataRoot
        if (-not $dl.Success) {
            return [PSCustomObject]@{ Success = $false; Skipped = $false; ExitCode = -1; Source = "Direct:$($Program.installerType)"; Message = $dl.ErrorMessage }
        }

        if ($Program.installerType -eq 'msix') {
            try {
                Add-AppxPackage -Path $filePath -ErrorAction Stop
                [void](Write-SMLog -Operation 'Install' -AppName $Program.name -Source 'Direct:MSIX' -Result 'Success' -ExitCode 0 -Details $filePath -DataRoot $DataRoot)
                return [PSCustomObject]@{ Success = $true; Skipped = $false; ExitCode = 0; Source = 'Direct:MSIX'; Message = 'MSIX-пакет успішно встановлено.' }
            } catch {
                $msg = $_.Exception.Message
                [void](Write-SMLog -Operation 'Install' -AppName $Program.name -Source 'Direct:MSIX' -Result 'Error' -ErrorMessage $msg -DataRoot $DataRoot)
                return [PSCustomObject]@{ Success = $false; Skipped = $false; ExitCode = -1; Source = 'Direct:MSIX'; Message = $msg }
            }
        }

        # Вибираємо перевірені аргументи (НІКОЛИ не підставляємо універсальні /silent /quiet /S без прапорця supportsSilent!)
        $execFile = $filePath
        $execArgs = ''
        if ($Program.installerType -eq 'msi') {
            $execFile = 'msiexec.exe'
            $extra = if ($effectiveMode -eq 'Silent' -and $Program.supportsSilent -and -not [string]::IsNullOrWhiteSpace($Program.silentArgs)) {
                $Program.silentArgs
            } else {
                $Program.interactiveArgs
            }
            $execArgs = "/i `"$filePath`" $extra".Trim()
        } else {
            $execArgs = if ($effectiveMode -eq 'Silent' -and $Program.supportsSilent -and -not [string]::IsNullOrWhiteSpace($Program.silentArgs)) {
                $Program.silentArgs
            } else {
                $Program.interactiveArgs
            }
        }

        $procRes = Invoke-SMExternalProcess -FilePath $execFile -Arguments $execArgs -TimeoutSeconds 900 -CancelState $CancelState -Hidden:($effectiveMode -eq 'Silent')
        $ok = (-not $procRes.Cancelled -and -not $procRes.TimedOut -and ($procRes.ExitCode -eq 0 -or $procRes.ExitCode -eq 3010 -or $procRes.ExitCode -eq 1641))
        $msg = Get-SMExitCodeDescription -ExitCode $procRes.ExitCode -StdErr $procRes.StdErr
        $logStatus = if ($procRes.Cancelled) { 'Cancelled' } elseif ($ok) { 'Success' } else { 'Error' }
        [void](Write-SMLog -Operation 'Install' -AppName $Program.name -Source "Direct:$($Program.installerType)" -Result $logStatus -ExitCode $procRes.ExitCode -ErrorMessage $(if ($ok) { '' } else { $msg }) -Details "Режим: $effectiveMode | Аргументи: $execArgs" -DataRoot $DataRoot)

        return [PSCustomObject]@{
            Success  = $ok
            Skipped  = $false
            ExitCode = $procRes.ExitCode
            Source   = "Direct:$($Program.installerType)"
            Message  = $msg
        }
    }

    # 4. Ручне встановлення з офіційного сайту
    if ($Program.sourceType -eq 'manual') {
        return [PSCustomObject]@{
            Success  = $false
            Skipped  = $true
            ExitCode = 0
            Source   = 'Manual'
            Message  = "Потребує ручного завантаження з офіційного сайту: $($Program.officialUrl)"
        }
    }

    return [PSCustomObject]@{
        Success  = $false
        Skipped  = $false
        ExitCode = -1
        Source   = ''
        Message  = 'Не знайдено доступного джерела встановлення (перевірте WinGet або налаштуйте пряме посилання).'
    }
}

function Split-SMCommandString {
    param([string]$CommandLine)
    if ([string]::IsNullOrWhiteSpace($CommandLine)) { return @{ File = ''; Args = '' } }
    $trimmed = $CommandLine.Trim()
    if ($trimmed.StartsWith('"')) {
        $endQuote = $trimmed.IndexOf('"', 1)
        if ($endQuote -gt 1) {
            return @{
                File = $trimmed.Substring(1, $endQuote - 1)
                Args = $trimmed.Substring($endQuote + 1).Trim()
            }
        }
    }
    $exeMatch = [regex]::Match($trimmed, '^(.+?\.(?:exe|msi|bat|cmd))(?:\s+(.*))?$', [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)
    if ($exeMatch.Success) {
        return @{
            File = $exeMatch.Groups[1].Value.Trim()
            Args = $exeMatch.Groups[2].Value.Trim()
        }
    }
    return @{ File = $trimmed; Args = '' }
}

function Invoke-SMAppUninstall {
    param(
        [Parameter(Mandatory = $true)]$InstalledApp,
        [bool]$UseQuiet = $false,
        [bool]$UserConfirmed = $false,
        [hashtable]$CancelState = $null,
        [string]$DataRoot = (Get-SMDataRoot)
    )
    if (-not $UserConfirmed) {
        return [PSCustomObject]@{ Success = $false; ExitCode = -1; Message = 'Видалення не підтверджено користувачем.' }
    }

    # Жорсткий захист критичних компонентів Windows
    $crit = Test-SMIsCriticalWindowsComponent -DisplayName $InstalledApp.Name -Publisher $InstalledApp.Publisher -SystemComponentFlag $(if ($InstalledApp.IsSystemComponent) { '1' } else { '0' }) -PackageId $InstalledApp.PackageId
    if ($InstalledApp.IsCriticalWindows -or $crit.IsCritical) {
        $reason = if ($InstalledApp.CriticalReason) { $InstalledApp.CriticalReason } else { $crit.Reason }
        $msg = "ЗАБЛОКОВАНО: $reason Видалення системних компонентів Windows заборонено."
        [void](Write-SMLog -Operation 'Uninstall' -AppName $InstalledApp.Name -Source $InstalledApp.Source -Result 'Error' -ErrorMessage $msg -DataRoot $DataRoot)
        return [PSCustomObject]@{ Success = $false; ExitCode = -2; Message = $msg }
    }

    # 1. Portable програма
    if ($InstalledApp.Source -eq 'Portable' -and -not [string]::IsNullOrWhiteSpace($InstalledApp.InstallLocation)) {
        try {
            $portableRoot = Join-Path $DataRoot 'Portable'
            $fullTarget = [System.IO.Path]::GetFullPath($InstalledApp.InstallLocation)
            $fullRoot = [System.IO.Path]::GetFullPath($portableRoot)
            if (-not $fullTarget.StartsWith($fullRoot, [System.StringComparison]::OrdinalIgnoreCase)) {
                throw 'Шлях портативної програми знаходиться поза межами папки Portable.'
            }
            if (Test-Path -LiteralPath $fullTarget) {
                Remove-Item -LiteralPath $fullTarget -Recurse -Force
            }
            [void](Write-SMLog -Operation 'Uninstall' -AppName $InstalledApp.Name -Source 'Portable' -Result 'Success' -ExitCode 0 -DataRoot $DataRoot)
            return [PSCustomObject]@{ Success = $true; ExitCode = 0; Message = 'Портативну програму видалено.' }
        } catch {
            $msg = $_.Exception.Message
            [void](Write-SMLog -Operation 'Uninstall' -AppName $InstalledApp.Name -Source 'Portable' -Result 'Error' -ErrorMessage $msg -DataRoot $DataRoot)
            return [PSCustomObject]@{ Success = $false; ExitCode = -1; Message = $msg }
        }
    }

    # 2. MSIX / AppX
    if ($InstalledApp.Source -eq 'MSIX/AppX' -and -not [string]::IsNullOrWhiteSpace($InstalledApp.PackageId)) {
        try {
            Remove-AppxPackage -Package $InstalledApp.PackageId -ErrorAction Stop
            [void](Write-SMLog -Operation 'Uninstall' -AppName $InstalledApp.Name -Source 'MSIX/AppX' -Result 'Success' -ExitCode 0 -DataRoot $DataRoot)
            return [PSCustomObject]@{ Success = $true; ExitCode = 0; Message = 'MSIX/AppX пакет видалено.' }
        } catch {
            $msg = $_.Exception.Message
            [void](Write-SMLog -Operation 'Uninstall' -AppName $InstalledApp.Name -Source 'MSIX/AppX' -Result 'Error' -ErrorMessage $msg -DataRoot $DataRoot)
            return [PSCustomObject]@{ Success = $false; ExitCode = -1; Message = $msg }
        }
    }

    # 3. WinGet uninstall
    if (-not [string]::IsNullOrWhiteSpace($InstalledApp.WinGetId) -and (Test-SMWinGetAvailable)) {
        $modeArg = if ($UseQuiet) { '--silent --disable-interactivity' } else { '--interactive' }
        $res = Invoke-SMWinGetCommand -Arguments "uninstall --id `"$($InstalledApp.WinGetId)`" --exact $modeArg --accept-source-agreements" -TimeoutSeconds 600 -CancelState $CancelState
        $ok = ($res.Available -and -not $res.Cancelled -and -not $res.TimedOut -and $res.ExitCode -eq 0)
        $msg = Get-SMExitCodeDescription -ExitCode $res.ExitCode -StdErr $res.StdErr -StdOut $res.StdOut
        [void](Write-SMLog -Operation 'Uninstall' -AppName $InstalledApp.Name -Source "WinGet:$($InstalledApp.WinGetId)" -Result $(if ($ok) { 'Success' } else { 'Error' }) -ExitCode $res.ExitCode -ErrorMessage $(if ($ok) { '' } else { $msg }) -DataRoot $DataRoot)
        if ($ok -or $res.Cancelled) {
            return [PSCustomObject]@{ Success = $ok; ExitCode = $res.ExitCode; Message = $msg }
        }
    }

    # 4. MSI GUID через msiexec
    if ($InstalledApp.IsMsi -and $InstalledApp.PackageId -match '^\{[0-9A-Fa-f\-]{36}\}$') {
        $msiArgs = if ($UseQuiet) { "/x $($InstalledApp.PackageId) /qn /norestart" } else { "/x $($InstalledApp.PackageId)" }
        $procRes = Invoke-SMExternalProcess -FilePath 'msiexec.exe' -Arguments $msiArgs -TimeoutSeconds 600 -CancelState $CancelState -Hidden:$UseQuiet
        $ok = (-not $procRes.Cancelled -and -not $procRes.TimedOut -and ($procRes.ExitCode -eq 0 -or $procRes.ExitCode -eq 3010))
        $msg = Get-SMExitCodeDescription -ExitCode $procRes.ExitCode -StdErr $procRes.StdErr
        [void](Write-SMLog -Operation 'Uninstall' -AppName $InstalledApp.Name -Source 'MSI' -Result $(if ($ok) { 'Success' } else { 'Error' }) -ExitCode $procRes.ExitCode -ErrorMessage $(if ($ok) { '' } else { $msg }) -DataRoot $DataRoot)
        return [PSCustomObject]@{ Success = $ok; ExitCode = $procRes.ExitCode; Message = $msg }
    }

    # 5. Стандартний рядок видалення з реєстру
    $cmdLine = if ($UseQuiet -and -not [string]::IsNullOrWhiteSpace($InstalledApp.QuietUninstallString)) {
        $InstalledApp.QuietUninstallString
    } else {
        $InstalledApp.UninstallString
    }
    if ([string]::IsNullOrWhiteSpace($cmdLine)) {
        $msg = 'Команда видалення відсутня у записі програми.'
        [void](Write-SMLog -Operation 'Uninstall' -AppName $InstalledApp.Name -Source 'Registry' -Result 'Error' -ErrorMessage $msg -DataRoot $DataRoot)
        return [PSCustomObject]@{ Success = $false; ExitCode = -1; Message = $msg }
    }

    $parts = Split-SMCommandString -CommandLine $cmdLine
    if ([string]::IsNullOrWhiteSpace($parts.File)) {
        return [PSCustomObject]@{ Success = $false; ExitCode = -1; Message = "Не вдалося розібрати команду видалення: $cmdLine" }
    }
    $procRes = Invoke-SMExternalProcess -FilePath $parts.File -Arguments $parts.Args -TimeoutSeconds 600 -CancelState $CancelState
    $ok = (-not $procRes.Cancelled -and -not $procRes.TimedOut -and ($procRes.ExitCode -eq 0 -or $procRes.ExitCode -eq 3010))
    $msg = Get-SMExitCodeDescription -ExitCode $procRes.ExitCode -StdErr $procRes.StdErr
    [void](Write-SMLog -Operation 'Uninstall' -AppName $InstalledApp.Name -Source 'Registry' -Result $(if ($ok) { 'Success' } else { 'Error' }) -ExitCode $procRes.ExitCode -ErrorMessage $(if ($ok) { '' } else { $msg }) -DataRoot $DataRoot)
    return [PSCustomObject]@{ Success = $ok; ExitCode = $procRes.ExitCode; Message = $msg }
}
