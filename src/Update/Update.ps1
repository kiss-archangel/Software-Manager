# Update\Update.ps1 — перевірка й встановлення оновлень без фейкових статусів

function Get-SMGitHubLatestReleaseVersion {
    param(
        [Parameter(Mandatory = $true)][string]$Repo,
        [string]$Token = ''
    )
    if ($Repo -notmatch '^[^/]+/[^/]+$') {
        throw "Некоректний формат GitHub репозиторію: '$Repo'."
    }
    $url = "https://api.github.com/repos/$Repo/releases/latest"
    $resp = Invoke-SMGitHubRequest -Url $url -Token $Token
    $rel = $resp.Content | ConvertFrom-Json
    $tag = [string]$rel.tag_name
    if ([string]::IsNullOrWhiteSpace($tag)) {
        throw 'GitHub Release не містить поля tag_name.'
    }
    return [PSCustomObject]@{
        Version     = ($tag.Trim() -replace '^[vV]', '')
        Tag         = $tag
        HtmlUrl     = [string]$rel.html_url
        PublishedAt = [string]$rel.published_at
    }
}

function Get-SMJsonManifestLatestVersion {
    param([Parameter(Mandatory = $true)][string]$Url)
    if (-not (Test-SMUrlValid -Url $Url)) {
        throw "Некоректний URL маніфесту оновлень: '$Url'."
    }
    Ensure-SMTls12
    $resp = Invoke-WebRequest -Uri $Url -TimeoutSec 20 -UseBasicParsing -Headers @{ 'User-Agent' = 'SoftwareManager-PowerShell/1.0' } -ErrorAction Stop
    $data = $resp.Content | ConvertFrom-Json
    if (-not $data.version) {
        throw 'JSON-маніфест оновлень не містить поля "version".'
    }
    return [PSCustomObject]@{
        Version     = ([string]$data.version).Trim()
        DownloadUrl = if ($data.downloadUrl) { [string]$data.downloadUrl } else { '' }
    }
}

function Get-SMWinGetUpgrades {
    param([hashtable]$CancelState = $null)
    $res = Invoke-SMWinGetCommand -Arguments 'upgrade --accept-source-agreements --disable-interactivity' -TimeoutSeconds 90 -CancelState $CancelState
    if (-not $res.Available) {
        return [PSCustomObject]@{ Available = $false; Upgrades = @(); Error = 'WinGet недоступний у системі.' }
    }
    if ($res.Cancelled) {
        return [PSCustomObject]@{ Available = $true; Upgrades = @(); Error = 'Перевірку скасовано.' }
    }
    if ($res.TimedOut) {
        return [PSCustomObject]@{ Available = $true; Upgrades = @(); Error = 'Перевищено час очікування WinGet.' }
    }
    $rows = Parse-SMWinGetTable -RawOutput $res.StdOut
    $upgrades = @()
    foreach ($r in @($rows)) {
        if ([string]::IsNullOrWhiteSpace($r.Id) -or [string]::IsNullOrWhiteSpace($r.Available)) { continue }
        # Відфільтровуємо рядки "Unknown", де WinGet не знає версію
        $upgrades += [PSCustomObject]@{
            Name             = $r.Name
            WinGetId         = $r.Id
            InstalledVersion = $r.Version
            AvailableVersion = $r.Available
            Source           = if ($r.Source) { $r.Source } else { 'winget' }
        }
    }
    return [PSCustomObject]@{
        Available = $true
        Upgrades  = $upgrades
        Error     = ''
    }
}

function Invoke-SMCheckUpdates {
    param(
        [Parameter(Mandatory = $true)][object[]]$Catalog,
        [Parameter(Mandatory = $true)][object[]]$InstalledApps,
        [string]$GitHubToken = '',
        [switch]$CheckCustomSources = $true,
        [hashtable]$CancelState = $null
    )
    $items = New-Object System.Collections.Generic.List[object]
    $warnings = New-Object System.Collections.Generic.List[string]
    $handledCatalogIds = @{}
    $handledWinGetIds = @{}

    # 1. WinGet upgrades
    $wgUp = Get-SMWinGetUpgrades -CancelState $CancelState
    if (-not $wgUp.Available) {
        $warnings.Add('WinGet недоступний — перевірка оновлень WinGet пропущена.')
    } elseif (-not [string]::IsNullOrWhiteSpace($wgUp.Error)) {
        $warnings.Add($wgUp.Error)
    }

    $wgUpgradeMap = @{}
    foreach ($u in @($wgUp.Upgrades)) {
        $wgKey = Normalize-SMString -Value $u.WinGetId
        $wgUpgradeMap[$wgKey] = $u
        $handledWinGetIds[$wgKey] = $true

        $catEntry = $null
        foreach ($c in @($Catalog)) {
            if (-not [string]::IsNullOrWhiteSpace($c.wingetId) -and (Normalize-SMString $c.wingetId) -eq $wgKey) {
                $catEntry = $c
                $handledCatalogIds[$c.id.ToLowerInvariant()] = $true
                break
            }
        }

        $items.Add([PSCustomObject]@{
            Id               = if ($catEntry) { $catEntry.id } else { $u.WinGetId }
            Name             = if ($catEntry) { $catEntry.name } else { $u.Name }
            WinGetId         = $u.WinGetId
            Source           = 'WinGet'
            InstalledVersion = $u.InstalledVersion
            AvailableVersion = $u.AvailableVersion
            Status           = 'UpdateAvailable'
            StatusText       = 'Доступне оновлення'
            CanAutoUpdate    = $true
            DownloadUrl      = ''
            OfficialUrl      = if ($catEntry) { $catEntry.officialUrl } else { '' }
            Note             = ''
        })
    }

    # 2. Перевірка зіставлених програм із каталогу (включаючи встановлені вручну!)
    foreach ($app in @($InstalledApps)) {
        if ($CancelState -and $CancelState.CancelRequested) { break }
        if ($app.MatchStatus -ne 'Matched' -or [string]::IsNullOrWhiteSpace($app.CatalogId)) { continue }
        $catKey = $app.CatalogId.ToLowerInvariant()
        if ($handledCatalogIds.ContainsKey($catKey)) { continue }

        $cat = Get-SMCatalogEntryById -Catalog $Catalog -Id $app.CatalogId
        if ($null -eq $cat) { continue }
        $handledCatalogIds[$catKey] = $true

        $upType = if ($cat.updateSource -and $cat.updateSource.type) { $cat.updateSource.type.ToLowerInvariant() } else { 'none' }
        $catWgKey = Normalize-SMString -Value $cat.wingetId

        # Якщо у програми є WinGet ID і WinGet доступний, і її немає у списку upgrades
        if (-not [string]::IsNullOrEmpty($catWgKey) -and $wgUp.Available -and [string]::IsNullOrWhiteSpace($wgUp.Error)) {
            $hasInstalledInWinGet = (-not [string]::IsNullOrWhiteSpace($app.WinGetId)) -or $app.Source -like '*WinGet*'
            if ($wgUpgradeMap.ContainsKey($catWgKey)) {
                $u = $wgUpgradeMap[$catWgKey]
                $items.Add([PSCustomObject]@{
                    Id               = $cat.id
                    Name             = $cat.name
                    WinGetId         = $cat.wingetId
                    Source           = 'WinGet'
                    InstalledVersion = $app.Version
                    AvailableVersion = $u.AvailableVersion
                    Status           = 'UpdateAvailable'
                    StatusText       = 'Доступне оновлення'
                    CanAutoUpdate    = $true
                    DownloadUrl      = ''
                    OfficialUrl      = $cat.officialUrl
                    Note             = ''
                })
                continue
            } elseif ($hasInstalledInWinGet) {
                $items.Add([PSCustomObject]@{
                    Id               = $cat.id
                    Name             = $cat.name
                    WinGetId         = $cat.wingetId
                    Source           = 'WinGet'
                    InstalledVersion = $app.Version
                    AvailableVersion = $app.Version
                    Status           = 'UpToDate'
                    StatusText       = 'Оновлено (WinGet)'
                    CanAutoUpdate    = $false
                    DownloadUrl      = ''
                    OfficialUrl      = $cat.officialUrl
                    Note             = 'Немає новішої версії у репозиторії WinGet.'
                })
                continue
            }
        }

        # Власне джерело: GitHub Releases
        if ($CheckCustomSources -and $upType -eq 'github_release' -and -not [string]::IsNullOrWhiteSpace($cat.updateSource.repo)) {
            try {
                $rel = Get-SMGitHubLatestReleaseVersion -Repo $cat.updateSource.repo -Token $GitHubToken
                $cmp = Compare-SMVersion -VersionA $app.Version -VersionB $rel.Version
                if ($cmp -eq -1) {
                    $items.Add([PSCustomObject]@{
                        Id               = $cat.id
                        Name             = $cat.name
                        WinGetId         = $cat.wingetId
                        Source           = 'GitHub Release'
                        InstalledVersion = $app.Version
                        AvailableVersion = $rel.Version
                        Status           = 'UpdateAvailable'
                        StatusText       = 'Доступне оновлення'
                        CanAutoUpdate    = (-not [string]::IsNullOrWhiteSpace($cat.wingetId) -and $wgUp.Available)
                        DownloadUrl      = $rel.HtmlUrl
                        OfficialUrl      = if ($rel.HtmlUrl) { $rel.HtmlUrl } else { $cat.officialUrl }
                        Note             = "GitHub: $($cat.updateSource.repo) ($($rel.Tag))"
                    })
                } elseif ($cmp -eq 0 -or $cmp -eq 1) {
                    $items.Add([PSCustomObject]@{
                        Id               = $cat.id
                        Name             = $cat.name
                        WinGetId         = $cat.wingetId
                        Source           = 'GitHub Release'
                        InstalledVersion = $app.Version
                        AvailableVersion = $rel.Version
                        Status           = 'UpToDate'
                        StatusText       = 'Оновлено (GitHub)'
                        CanAutoUpdate    = $false
                        DownloadUrl      = ''
                        OfficialUrl      = $rel.HtmlUrl
                        Note             = "Останній реліз: $($rel.Tag)"
                    })
                } else {
                    $items.Add([PSCustomObject]@{
                        Id               = $cat.id
                        Name             = $cat.name
                        WinGetId         = $cat.wingetId
                        Source           = 'GitHub Release'
                        InstalledVersion = $app.Version
                        AvailableVersion = $rel.Version
                        Status           = 'CheckUnavailable'
                        StatusText       = 'Неможливо порівняти версії'
                        CanAutoUpdate    = $false
                        DownloadUrl      = ''
                        OfficialUrl      = $rel.HtmlUrl
                        Note             = "Локальна версія '$($app.Version)' vs '$($rel.Version)'."
                    })
                }
            } catch {
                $items.Add([PSCustomObject]@{
                    Id               = $cat.id
                    Name             = $cat.name
                    WinGetId         = $cat.wingetId
                    Source           = 'GitHub Release'
                    InstalledVersion = $app.Version
                    AvailableVersion = '—'
                    Status           = 'CheckUnavailable'
                    StatusText       = 'Помилка перевірки'
                    CanAutoUpdate    = $false
                    DownloadUrl      = ''
                    OfficialUrl      = $cat.officialUrl
                    Note             = $_.Exception.Message
                })
            }
            continue
        }

        # Власне джерело: JSON Manifest
        if ($CheckCustomSources -and $upType -eq 'json_manifest' -and -not [string]::IsNullOrWhiteSpace($cat.updateSource.url)) {
            try {
                $mf = Get-SMJsonManifestLatestVersion -Url $cat.updateSource.url
                $cmp = Compare-SMVersion -VersionA $app.Version -VersionB $mf.Version
                if ($cmp -eq -1) {
                    $items.Add([PSCustomObject]@{
                        Id               = $cat.id
                        Name             = $cat.name
                        WinGetId         = $cat.wingetId
                        Source           = 'JSON Manifest'
                        InstalledVersion = $app.Version
                        AvailableVersion = $mf.Version
                        Status           = 'UpdateAvailable'
                        StatusText       = 'Доступне оновлення'
                        CanAutoUpdate    = (-not [string]::IsNullOrWhiteSpace($mf.DownloadUrl))
                        DownloadUrl      = $mf.DownloadUrl
                        OfficialUrl      = $cat.officialUrl
                        Note             = ''
                    })
                } elseif ($cmp -eq 0 -or $cmp -eq 1) {
                    $items.Add([PSCustomObject]@{
                        Id               = $cat.id
                        Name             = $cat.name
                        WinGetId         = $cat.wingetId
                        Source           = 'JSON Manifest'
                        InstalledVersion = $app.Version
                        AvailableVersion = $mf.Version
                        Status           = 'UpToDate'
                        StatusText       = 'Оновлено (Manifest)'
                        CanAutoUpdate    = $false
                        DownloadUrl      = ''
                        OfficialUrl      = $cat.officialUrl
                        Note             = ''
                    })
                } else {
                    $items.Add([PSCustomObject]@{
                        Id               = $cat.id
                        Name             = $cat.name
                        WinGetId         = $cat.wingetId
                        Source           = 'JSON Manifest'
                        InstalledVersion = $app.Version
                        AvailableVersion = $mf.Version
                        Status           = 'CheckUnavailable'
                        StatusText       = 'Неможливо порівняти версії'
                        CanAutoUpdate    = $false
                        DownloadUrl      = ''
                        OfficialUrl      = $cat.officialUrl
                        Note             = ''
                    })
                }
            } catch {
                $items.Add([PSCustomObject]@{
                    Id               = $cat.id
                    Name             = $cat.name
                    WinGetId         = $cat.wingetId
                    Source           = 'JSON Manifest'
                    InstalledVersion = $app.Version
                    AvailableVersion = '—'
                    Status           = 'CheckUnavailable'
                    StatusText       = 'Помилка перевірки'
                    CanAutoUpdate    = $false
                    DownloadUrl      = ''
                    OfficialUrl      = $cat.officialUrl
                    Note             = $_.Exception.Message
                })
            }
            continue
        }

        # Програма встановлена вручну без підтвердженого WinGet/автоматичного джерела оновлення — НІКОЛИ не показуємо фейкове "Оновлено"
        $note = if ($cat.updateSource -and $cat.updateSource.note) { $cat.updateSource.note } else { 'Немає надійного автоматичного джерела перевірки оновлень.' }
        $items.Add([PSCustomObject]@{
            Id               = $cat.id
            Name             = $cat.name
            WinGetId         = $cat.wingetId
            Source           = if ($upType -eq 'manual') { 'Manual' } else { 'Недоступно' }
            InstalledVersion = $app.Version
            AvailableVersion = '—'
            Status           = 'CheckUnavailable'
            StatusText       = 'Перевірка недоступна'
            CanAutoUpdate    = $false
            DownloadUrl      = ''
            OfficialUrl      = $cat.officialUrl
            Note             = $note
        })
    }

    # 3. Неоднозначно зіставлені програми — чесно попереджаємо користувача
    foreach ($app in @($InstalledApps)) {
        if ($app.MatchStatus -ne 'Ambiguous') { continue }
        $items.Add([PSCustomObject]@{
            Id               = $app.CatalogId
            Name             = $app.Name
            WinGetId         = ''
            Source           = 'Неоднозначний збіг'
            InstalledVersion = $app.Version
            AvailableVersion = '—'
            Status           = 'CheckUnavailable'
            StatusText       = 'Потребує перевірки'
            CanAutoUpdate    = $false
            DownloadUrl      = ''
            OfficialUrl      = ''
            Note             = $app.AmbiguityReason
        })
    }

    return [PSCustomObject]@{
        Items          = $items.ToArray()
        Warnings       = $warnings.ToArray()
        AvailableCount = @($items | Where-Object { $_.Status -eq 'UpdateAvailable' }).Count
        UpToDateCount  = @($items | Where-Object { $_.Status -eq 'UpToDate' }).Count
        UnknownCount   = @($items | Where-Object { $_.Status -eq 'CheckUnavailable' }).Count
        CheckedAt      = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss')
    }
}

function Invoke-SMWinGetUpdate {
    param(
        [Parameter(Mandatory = $true)][string]$WinGetId,
        [string]$AppName = '',
        [ValidateSet('Silent', 'Interactive')][string]$Mode = 'Silent',
        [hashtable]$CancelState = $null,
        [string]$DataRoot = (Get-SMDataRoot)
    )
    if ([string]::IsNullOrWhiteSpace($AppName)) { $AppName = $WinGetId }
    $modeArg = if ($Mode -eq 'Interactive') { '--interactive' } else { '--silent --disable-interactivity' }
    $argsStr = "upgrade --id `"$WinGetId`" --exact $modeArg --accept-package-agreements --accept-source-agreements"

    $res = Invoke-SMWinGetCommand -Arguments $argsStr -TimeoutSeconds 900 -CancelState $CancelState
    $ok = ($res.Available -and -not $res.Cancelled -and -not $res.TimedOut -and $res.ExitCode -eq 0)
    $msg = if ($res.Cancelled) { 'Оновлення скасовано.' }
           elseif ($res.TimedOut) { 'Перевищено час очікування оновлення.' }
           elseif ($ok) { 'Оновлення успішно встановлено.' }
           else { Get-SMExitCodeDescription -ExitCode $res.ExitCode -StdErr $res.StdErr -StdOut $res.StdOut }

    [void](Write-SMLog -Operation 'Update' -AppName $AppName -Source "WinGet:$WinGetId" -Result $(if ($res.Cancelled) { 'Cancelled' } elseif ($ok) { 'Success' } else { 'Error' }) -ExitCode $res.ExitCode -ErrorMessage $(if ($ok) { '' } else { $msg }) -DataRoot $DataRoot)

    return [PSCustomObject]@{
        Success  = $ok
        ExitCode = $res.ExitCode
        Message  = $msg
        StdOut   = $res.StdOut
        StdErr   = $res.StdErr
    }
}

function Get-SMCatalogVersionCachePath {
    param([string]$DataRoot = (Get-SMDataRoot))
    $dir = Join-Path $DataRoot 'state'
    if (-not (Test-Path -LiteralPath $dir)) {
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
    }
    return (Join-Path $dir 'catalog-versions.json')
}

function Load-SMCatalogVersionCache {
    param([string]$DataRoot = (Get-SMDataRoot))
    $path = Get-SMCatalogVersionCachePath -DataRoot $DataRoot
    if (-not (Test-Path -LiteralPath $path)) { return @{} }
    try {
        $obj = Read-SMJsonFile -Path $path
        $ht = @{}
        foreach ($prop in $obj.PSObject.Properties) {
            $ht[$prop.Name.ToLowerInvariant()] = [string]$prop.Value
        }
        return $ht
    } catch {
        return @{}
    }
}

function Save-SMCatalogVersionCache {
    param(
        [Parameter(Mandatory = $true)][hashtable]$Versions,
        [string]$DataRoot = (Get-SMDataRoot)
    )
    $path = Get-SMCatalogVersionCachePath -DataRoot $DataRoot
    Write-SMJsonFile -Path $path -Data $Versions -Depth 4
}

function Get-SMWinGetPackageVersion {
    param(
        [Parameter(Mandatory = $true)][string]$WinGetId,
        [hashtable]$CancelState = $null
    )
    $res = Invoke-SMWinGetCommand -Arguments "show --id `"$WinGetId`" --exact --accept-source-agreements --disable-interactivity" -TimeoutSeconds 25 -CancelState $CancelState
    if (-not $res.Available -or $res.Cancelled -or $res.TimedOut -or $res.ExitCode -ne 0) {
        return ''
    }
    if ($res.StdOut -match '(?m)^Version:\s*(.+)$') {
        return $matches[1].Trim()
    }
    return ''
}

function Get-SMCatalogLatestVersions {
    param(
        [Parameter(Mandatory = $true)][object[]]$Catalog,
        [string]$DataRoot = (Get-SMDataRoot),
        [hashtable]$CancelState = $null
    )
    $versions = Load-SMCatalogVersionCache -DataRoot $DataRoot
    $targets = @($Catalog | Where-Object { -not [string]::IsNullOrWhiteSpace($_.wingetId) })
    $total = $targets.Count
    $idx = 0
    foreach ($entry in $targets) {
        if ($CancelState -and $CancelState.CancelRequested) { break }
        $idx++
        if ($CancelState) {
            $CancelState.Progress = ($idx * 100.0 / [Math]::Max(1, $total))
            $CancelState.Message = "($idx/$total) $($entry.name)..."
        }
        $ver = Get-SMWinGetPackageVersion -WinGetId $entry.wingetId -CancelState $CancelState
        if (-not [string]::IsNullOrWhiteSpace($ver)) {
            $versions[$entry.id.ToLowerInvariant()] = $ver
        }
    }
    if ($versions.Count -gt 0) {
        Save-SMCatalogVersionCache -Versions $versions -DataRoot $DataRoot
    }
    return $versions
}
