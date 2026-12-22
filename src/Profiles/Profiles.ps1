# Profiles\Profiles.ps1 — профілі програм, порівняння та відновлення після перевстановлення Windows

function Test-SMProfileObject {
    param([Parameter(Mandatory = $true)]$Profile)
    $errors = New-Object System.Collections.Generic.List[string]
    foreach ($f in @('id', 'name')) {
        if ($null -eq $Profile.PSObject.Properties[$f] -or [string]::IsNullOrWhiteSpace([string]$Profile.$f)) {
            $errors.Add("Відсутнє обов'язкове поле профілю '$f'.")
        }
    }
    if ($null -eq $Profile.PSObject.Properties['programIds']) {
        $errors.Add("Відсутнє поле 'programIds'.")
    }
    return [PSCustomObject]@{
        IsValid = ($errors.Count -eq 0)
        Errors  = $errors.ToArray()
    }
}

function Get-SMDeletedProfilesPath {
    param([string]$DataRoot = (Get-SMDataRoot))
    $dir = Join-Path $DataRoot 'profiles'
    if (-not (Test-Path -LiteralPath $dir)) {
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
    }
    return (Join-Path $dir '.deleted-profiles.json')
}

function Get-SMDeletedProfileIds {
    param([string]$DataRoot = (Get-SMDataRoot))
    $path = Get-SMDeletedProfilesPath -DataRoot $DataRoot
    if (-not (Test-Path -LiteralPath $path)) { return ,@() }
    try {
        $raw = Read-SMJsonFile -Path $path
        $ids = @($raw | ForEach-Object { ([string]$_).ToLowerInvariant() } | Where-Object { -not [string]::IsNullOrWhiteSpace($_) } | Select-Object -Unique)
        return ,$ids
    } catch {
        return ,@()
    }
}

function Add-SMDeletedProfileId {
    param(
        [Parameter(Mandatory = $true)][string]$ProfileId,
        [string]$DataRoot = (Get-SMDataRoot)
    )
    $key = $ProfileId.Trim().ToLowerInvariant()
    if ([string]::IsNullOrWhiteSpace($key)) { return }
    $current = @(Get-SMDeletedProfileIds -DataRoot $DataRoot)
    if ($current -notcontains $key) {
        $current += $key
        Write-SMJsonFile -Path (Get-SMDeletedProfilesPath -DataRoot $DataRoot) -Data @($current) -Depth 4
    }
}

function Remove-SMDeletedProfileId {
    param(
        [Parameter(Mandatory = $true)][string]$ProfileId,
        [string]$DataRoot = (Get-SMDataRoot)
    )
    $key = $ProfileId.Trim().ToLowerInvariant()
    $path = Get-SMDeletedProfilesPath -DataRoot $DataRoot
    if (-not (Test-Path -LiteralPath $path)) { return }
    $current = @(Get-SMDeletedProfileIds -DataRoot $DataRoot | Where-Object { $_ -ne $key })
    Write-SMJsonFile -Path $path -Data @($current) -Depth 4
}

function Load-SMProfiles {
    param(
        [Parameter(Mandatory = $true)][string]$BundledProfilesDir,
        [string]$DataRoot = (Get-SMDataRoot)
    )
    $userProfilesDir = Join-Path $DataRoot 'profiles'
    $deletedIds = @(Get-SMDeletedProfileIds -DataRoot $DataRoot)
    $map = @{}

    foreach ($sourceInfo in @(
        @{ Dir = $BundledProfilesDir; IsUser = $false },
        @{ Dir = $userProfilesDir;    IsUser = $true  }
    )) {
        if (-not (Test-Path -LiteralPath $sourceInfo.Dir)) { continue }
        foreach ($file in (Get-ChildItem -LiteralPath $sourceInfo.Dir -Filter '*.json' -File -ErrorAction SilentlyContinue)) {
            if ($file.Name.StartsWith('.')) { continue }
            try {
                $raw = Read-SMJsonFile -Path $file.FullName
                $val = Test-SMProfileObject -Profile $raw
                if (-not $val.IsValid) { continue }
                $idKey = ([string]$raw.id).ToLowerInvariant()
                if (-not $sourceInfo.IsUser -and ($deletedIds -contains $idKey)) { continue }
                $progIds = @($raw.programIds | ForEach-Object { [string]$_ } | Where-Object { -not [string]::IsNullOrWhiteSpace($_) } | Select-Object -Unique)
                $obj = [PSCustomObject]@{
                    id          = [string]$raw.id
                    name        = [string]$raw.name
                    description = if ($raw.description) { [string]$raw.description } else { '' }
                    defaultMode = if ($raw.defaultMode -in @('Silent', 'Interactive')) { [string]$raw.defaultMode } else { 'Silent' }
                    programIds  = $progIds
                    createdAt   = if ($raw.createdAt) { [string]$raw.createdAt } else { (Get-Date).ToString('o') }
                    updatedAt   = if ($raw.updatedAt) { [string]$raw.updatedAt } else { (Get-Date).ToString('o') }
                    filePath    = $file.FullName
                    isUserOwned = $sourceInfo.IsUser
                }
                $map[$idKey] = $obj
            } catch { }
        }
    }

    $sorted = @($map.Values | Sort-Object name)
    return ,$sorted
}

function Save-SMProfile {
    param(
        [Parameter(Mandatory = $true)]$Profile,
        [string]$DataRoot = (Get-SMDataRoot)
    )
    $val = Test-SMProfileObject -Profile $Profile
    if (-not $val.IsValid) {
        throw ($val.Errors -join ' ')
    }
    $userProfilesDir = Join-Path $DataRoot 'profiles'
    if (-not (Test-Path -LiteralPath $userProfilesDir)) {
        New-Item -ItemType Directory -Path $userProfilesDir -Force | Out-Null
    }
    $safeId = Get-SMSafeFileName -Name ([string]$Profile.id).ToLowerInvariant()
    $filePath = Join-Path $userProfilesDir "$safeId.json"

    $payload = [ordered]@{
        schemaVersion = 1
        id            = $safeId
        name          = [string]$Profile.name
        description   = if ($Profile.description) { [string]$Profile.description } else { '' }
        createdAt     = if ($Profile.createdAt) { [string]$Profile.createdAt } else { (Get-Date).ToString('o') }
        updatedAt     = (Get-Date).ToString('o')
        defaultMode   = if ($Profile.defaultMode -in @('Silent', 'Interactive')) { [string]$Profile.defaultMode } else { 'Silent' }
        programIds    = @($Profile.programIds | ForEach-Object { [string]$_ } | Where-Object { -not [string]::IsNullOrWhiteSpace($_) } | Select-Object -Unique)
    }

    Write-SMJsonFile -Path $filePath -Data $payload -Depth 8
    Remove-SMDeletedProfileId -ProfileId $safeId -DataRoot $DataRoot
    return $filePath
}

function New-SMProfile {
    param(
        [Parameter(Mandatory = $true)][string]$Name,
        [string]$Description = '',
        [string[]]$ProgramIds = @(),
        [ValidateSet('Silent', 'Interactive')][string]$DefaultMode = 'Silent',
        [string]$DataRoot = (Get-SMDataRoot)
    )
    $idBase = (Normalize-SMString -Value $Name) -replace '[^a-z0-9]+', '-'
    $idBase = $idBase.Trim('-')
    if ([string]::IsNullOrWhiteSpace($idBase)) {
        $idBase = "profile-$((Get-Date).ToString('yyyyMMddHHmmss'))"
    }
    $profile = [PSCustomObject]@{
        id          = $idBase
        name        = $Name.Trim()
        description = $Description.Trim()
        defaultMode = $DefaultMode
        programIds  = @($ProgramIds | Select-Object -Unique)
        createdAt   = (Get-Date).ToString('o')
        updatedAt   = (Get-Date).ToString('o')
    }
    $path = Save-SMProfile -Profile $profile -DataRoot $DataRoot
    $profile | Add-Member -NotePropertyName filePath -NotePropertyValue $path -Force
    $profile | Add-Member -NotePropertyName isUserOwned -NotePropertyValue $true -Force
    return $profile
}

function Remove-SMProfile {
    param(
        [Parameter(Mandatory = $true)][string]$ProfileId,
        [string]$BundledProfilesDir = '',
        [string]$DataRoot = (Get-SMDataRoot)
    )
    $safeId = Get-SMSafeFileName -Name $ProfileId.ToLowerInvariant()
    $removed = $false

    $userPath = Join-Path (Join-Path $DataRoot 'profiles') "$safeId.json"
    if (Test-Path -LiteralPath $userPath) {
        Remove-Item -LiteralPath $userPath -Force
        $removed = $true
    }

    if (-not [string]::IsNullOrWhiteSpace($BundledProfilesDir) -and (Test-Path -LiteralPath $BundledProfilesDir)) {
        $bundledPath = Join-Path $BundledProfilesDir "$safeId.json"
        if (Test-Path -LiteralPath $bundledPath) {
            try {
                Remove-Item -LiteralPath $bundledPath -Force -ErrorAction SilentlyContinue
            } catch { }
            Add-SMDeletedProfileId -ProfileId $safeId -DataRoot $DataRoot
            $removed = $true
        }
    }

    # Додатково ховаємо вбудований профіль із таким самим ID, навіть якщо BundledProfilesDir оновиться з GitHub
    Add-SMDeletedProfileId -ProfileId $safeId -DataRoot $DataRoot
    return $true
}

function Import-SMProfileFromFile {
    param(
        [Parameter(Mandatory = $true)][string]$SourcePath,
        [string]$DataRoot = (Get-SMDataRoot)
    )
    $raw = Read-SMJsonFile -Path $SourcePath
    $val = Test-SMProfileObject -Profile $raw
    if (-not $val.IsValid) {
        throw "Некоректний файл профілю: $($val.Errors -join ' ')"
    }
    $saved = Save-SMProfile -Profile $raw -DataRoot $DataRoot
    return [PSCustomObject]@{
        Id       = [string]$raw.id
        Name     = [string]$raw.name
        FilePath = $saved
    }
}

function Export-SMProfileToFile {
    param(
        [Parameter(Mandatory = $true)]$Profile,
        [Parameter(Mandatory = $true)][string]$DestinationPath
    )
    $payload = [ordered]@{
        schemaVersion = 1
        id            = [string]$Profile.id
        name          = [string]$Profile.name
        description   = [string]$Profile.description
        createdAt     = [string]$Profile.createdAt
        updatedAt     = (Get-Date).ToString('o')
        defaultMode   = [string]$Profile.defaultMode
        programIds    = @($Profile.programIds)
    }
    Write-SMJsonFile -Path $DestinationPath -Data $payload -Depth 8
    return $DestinationPath
}

function Compare-SMProfileWithInstalled {
    param(
        [Parameter(Mandatory = $true)]$Profile,
        [Parameter(Mandatory = $true)][object[]]$Catalog,
        [object[]]$InstalledApps = @()
    )
    $alreadyInstalled = New-Object System.Collections.Generic.List[object]
    $toInstall = New-Object System.Collections.Generic.List[object]
    $ambiguous = New-Object System.Collections.Generic.List[object]
    $manualOnly = New-Object System.Collections.Generic.List[object]
    $missingFromCatalog = New-Object System.Collections.Generic.List[string]

    foreach ($progId in @($Profile.programIds)) {
        $entry = Get-SMCatalogEntryById -Catalog $Catalog -Id $progId
        if ($null -eq $entry) {
            $missingFromCatalog.Add($progId)
            continue
        }
        $matched = $null
        $amb = $null
        foreach ($inst in @($InstalledApps)) {
            if ($inst.CatalogId -and [string]::Equals($inst.CatalogId, $entry.id, [System.StringComparison]::OrdinalIgnoreCase)) {
                if ($inst.MatchStatus -eq 'Matched') { $matched = $inst; break }
                if ($inst.MatchStatus -eq 'Ambiguous') { $amb = $inst }
            }
        }
        if ($matched) {
            $alreadyInstalled.Add([PSCustomObject]@{ Entry = $entry; Installed = $matched })
        } elseif ($amb) {
            $ambiguous.Add([PSCustomObject]@{ Entry = $entry; Installed = $amb })
        } elseif ($entry.sourceType -eq 'manual') {
            $manualOnly.Add($entry)
        } else {
            $toInstall.Add($entry)
        }
    }

    return [PSCustomObject]@{
        Profile            = $Profile
        AlreadyInstalled   = $alreadyInstalled.ToArray()
        ToInstall          = $toInstall.ToArray()
        Ambiguous          = $ambiguous.ToArray()
        ManualOnly         = $manualOnly.ToArray()
        MissingFromCatalog = $missingFromCatalog.ToArray()
    }
}

# --- Збереження та відновлення перерваного процесу (Recovery State) ---

function Get-SMRecoveryStatePath {
    param([string]$DataRoot = (Get-SMDataRoot))
    $dir = Join-Path $DataRoot 'state'
    if (-not (Test-Path -LiteralPath $dir)) {
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
    }
    return (Join-Path $dir 'recovery-state.json')
}

function New-SMRecoverySession {
    param(
        [Parameter(Mandatory = $true)][string]$ProfileId,
        [Parameter(Mandatory = $true)][string]$ProfileName,
        [Parameter(Mandatory = $true)][object[]]$PlanItems,
        [ValidateSet('Silent', 'Interactive')][string]$Mode = 'Silent',
        [string]$DataRoot = (Get-SMDataRoot)
    )
    $items = @()
    foreach ($it in @($PlanItems)) {
        $items += [PSCustomObject]@{
            catalogId = [string]$it.CatalogId
            name      = [string]$it.Name
            action    = [string]$it.Action
            status    = if ($it.Action -eq 'Install') { 'Pending' } elseif ($it.Action -eq 'SkipInstalled') { 'Skipped' } else { 'ManualOrBlocked' }
            exitCode  = $null
            message   = [string]$it.Reason
        }
    }
    $session = [PSCustomObject]@{
        schemaVersion = 1
        sessionId     = [guid]::NewGuid().ToString('N')
        profileId     = $ProfileId
        profileName   = $ProfileName
        mode          = $Mode
        startedAt     = (Get-Date).ToString('o')
        updatedAt     = (Get-Date).ToString('o')
        isCompleted   = $false
        items         = $items
    }
    [void](Save-SMRecoverySession -Session $session -DataRoot $DataRoot)
    return $session
}

function Save-SMRecoverySession {
    param(
        [Parameter(Mandatory = $true)]$Session,
        [string]$DataRoot = (Get-SMDataRoot)
    )
    $Session.updatedAt = (Get-Date).ToString('o')
    $path = Get-SMRecoveryStatePath -DataRoot $DataRoot
    Write-SMJsonFile -Path $path -Data $Session -Depth 10
    return $path
}

function Get-SMRecoverySession {
    param([string]$DataRoot = (Get-SMDataRoot))
    $path = Get-SMRecoveryStatePath -DataRoot $DataRoot
    if (-not (Test-Path -LiteralPath $path)) { return $null }
    try {
        $session = Read-SMJsonFile -Path $path
        if ($session.isCompleted) { return $null }
        $pending = @($session.items | Where-Object { $_.status -eq 'Pending' -or $_.status -eq 'InProgress' }).Count
        if ($pending -eq 0) { return $null }
        return $session
    } catch {
        return $null
    }
}

function Update-SMRecoveryItemStatus {
    param(
        [Parameter(Mandatory = $true)]$Session,
        [Parameter(Mandatory = $true)][string]$CatalogId,
        [Parameter(Mandatory = $true)][string]$Status,
        [Nullable[int]]$ExitCode = $null,
        [string]$Message = '',
        [string]$DataRoot = (Get-SMDataRoot)
    )
    foreach ($it in @($Session.items)) {
        if ([string]::Equals([string]$it.catalogId, $CatalogId, [System.StringComparison]::OrdinalIgnoreCase)) {
            $it.status = $Status
            $it.exitCode = $ExitCode
            $it.message = $Message
            break
        }
    }
    $remaining = @($Session.items | Where-Object { $_.status -eq 'Pending' -or $_.status -eq 'InProgress' }).Count
    if ($remaining -eq 0) {
        $Session.isCompleted = $true
    }
    [void](Save-SMRecoverySession -Session $Session -DataRoot $DataRoot)
}

function Clear-SMRecoverySession {
    param([string]$DataRoot = (Get-SMDataRoot))
    $path = Get-SMRecoveryStatePath -DataRoot $DataRoot
    if (Test-Path -LiteralPath $path) {
        Remove-Item -LiteralPath $path -Force -ErrorAction SilentlyContinue
    }
}
