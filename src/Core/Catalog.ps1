# Core\Catalog.ps1 — робота з JSON-каталогом програм і користувацькими джерелами

function Test-SMCatalogEntry {
    param([Parameter(Mandatory = $true)]$Entry)
    $errors = New-Object System.Collections.Generic.List[string]
    $validSources = @('winget', 'direct', 'manual', 'portable_zip')
    $validInstallers = @('winget', 'exe', 'msi', 'msix', 'zip')

    foreach ($field in @('id', 'name', 'category', 'sourceType', 'installerType')) {
        if ($null -eq $Entry.PSObject.Properties[$field] -or [string]::IsNullOrWhiteSpace([string]$Entry.$field)) {
            $errors.Add("Відсутнє обов'язкове поле '$field'.")
        }
    }

    if ($Entry.sourceType -and ($validSources -notcontains ([string]$Entry.sourceType).ToLowerInvariant())) {
        $errors.Add("Невідомий sourceType: '$($Entry.sourceType)'.")
    }
    if ($Entry.installerType -and ($validInstallers -notcontains ([string]$Entry.installerType).ToLowerInvariant())) {
        $errors.Add("Невідомий installerType: '$($Entry.installerType)'.")
    }
    if (-not [string]::IsNullOrWhiteSpace([string]$Entry.downloadUrl)) {
        if (-not (Test-SMUrlValid -Url ([string]$Entry.downloadUrl))) {
            $errors.Add("Некоректний downloadUrl: '$($Entry.downloadUrl)'.")
        }
    }
    if (-not [string]::IsNullOrWhiteSpace([string]$Entry.officialUrl)) {
        if (-not (Test-SMUrlValid -Url ([string]$Entry.officialUrl))) {
            $errors.Add("Некоректний officialUrl: '$($Entry.officialUrl)'.")
        }
    }
    if ($Entry.sourceType -eq 'direct' -and [string]::IsNullOrWhiteSpace([string]$Entry.downloadUrl)) {
        $errors.Add("Для sourceType='direct' необхідно вказати downloadUrl.")
    }
    if ($Entry.sourceType -eq 'portable_zip' -and [string]::IsNullOrWhiteSpace([string]$Entry.downloadUrl)) {
        $errors.Add("Для sourceType='portable_zip' необхідно вказати downloadUrl.")
    }
    if ($Entry.sourceType -eq 'winget' -and [string]::IsNullOrWhiteSpace([string]$Entry.wingetId)) {
        $errors.Add("Для sourceType='winget' необхідно вказати wingetId.")
    }

    return [PSCustomObject]@{
        IsValid = ($errors.Count -eq 0)
        Errors  = $errors.ToArray()
    }
}

function ConvertTo-SMCatalogObject {
    param($Raw)
    $aliases = @()
    if ($Raw.PSObject.Properties['aliases'] -and $Raw.aliases) {
        $aliases = @($Raw.aliases | ForEach-Object { [string]$_ } | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
    }
    $arches = @('x64')
    if ($Raw.PSObject.Properties['architectures'] -and $Raw.architectures) {
        $arches = @($Raw.architectures | ForEach-Object { [string]$_ })
    }
    $updateSource = [PSCustomObject]@{
        type = 'none'
        repo = ''
        url  = ''
        note = ''
    }
    if ($Raw.PSObject.Properties['updateSource'] -and $Raw.updateSource) {
        $updateSource = [PSCustomObject]@{
            type = if ($Raw.updateSource.type) { [string]$Raw.updateSource.type } else { 'none' }
            repo = if ($Raw.updateSource.repo) { [string]$Raw.updateSource.repo } else { '' }
            url  = if ($Raw.updateSource.url) { [string]$Raw.updateSource.url } else { '' }
            note = if ($Raw.updateSource.note) { [string]$Raw.updateSource.note } else { '' }
        }
    }

    return [PSCustomObject]@{
        id                       = [string]$Raw.id
        name                     = [string]$Raw.name
        description              = if ($Raw.PSObject.Properties['description']) { [string]$Raw.description } else { '' }
        category                 = if ($Raw.PSObject.Properties['category'] -and $Raw.category) { [string]$Raw.category } else { 'Other' }
        publisher                = if ($Raw.PSObject.Properties['publisher']) { [string]$Raw.publisher } else { '' }
        wingetId                 = if ($Raw.PSObject.Properties['wingetId']) { [string]$Raw.wingetId } else { '' }
        sourceType               = ([string]$Raw.sourceType).ToLowerInvariant()
        downloadUrl              = if ($Raw.PSObject.Properties['downloadUrl']) { [string]$Raw.downloadUrl } else { '' }
        officialUrl              = if ($Raw.PSObject.Properties['officialUrl']) { [string]$Raw.officialUrl } else { '' }
        installerType            = ([string]$Raw.installerType).ToLowerInvariant()
        supportsSilent           = if ($Raw.PSObject.Properties['supportsSilent']) { [bool]$Raw.supportsSilent } else { $false }
        silentArgs               = if ($Raw.PSObject.Properties['silentArgs']) { [string]$Raw.silentArgs } else { '' }
        interactiveArgs          = if ($Raw.PSObject.Properties['interactiveArgs']) { [string]$Raw.interactiveArgs } else { '' }
        architectures            = $arches
        updateSource             = $updateSource
        expectedSha256           = if ($Raw.PSObject.Properties['expectedSha256']) { [string]$Raw.expectedSha256 } else { '' }
        expectedPublisher        = if ($Raw.PSObject.Properties['expectedPublisher']) { [string]$Raw.expectedPublisher } else { '' }
        portableExtractSubfolder = if ($Raw.PSObject.Properties['portableExtractSubfolder']) { [string]$Raw.portableExtractSubfolder } else { '' }
        portableExecutable       = if ($Raw.PSObject.Properties['portableExecutable']) { [string]$Raw.portableExecutable } else { '' }
        requiresAdmin            = if ($Raw.PSObject.Properties['requiresAdmin'] -and $null -ne $Raw.requiresAdmin) { [bool]$Raw.requiresAdmin } else { $null }
        iconKey                  = if ($Raw.PSObject.Properties['iconKey'] -and $Raw.iconKey) { [string]$Raw.iconKey } else { 'IconAppDefault' }
        aliases                  = $aliases
        isCustomSource           = $false
        validationErrors         = @()
    }
}

function Load-SMCatalog {
    param(
        [Parameter(Mandatory = $true)][string]$CatalogPath,
        $CustomSources = @(),
        $HiddenIds = @()
    )
    $doc = Read-SMJsonFile -Path $CatalogPath
    $list = New-Object System.Collections.Generic.List[object]
    $seenIds = @{}
    $hiddenSet = @{}
    foreach ($hid in @($HiddenIds)) {
        if (-not [string]::IsNullOrWhiteSpace([string]$hid)) {
            $hiddenSet[([string]$hid).Trim().ToLowerInvariant()] = $true
        }
    }

    $programs = @()
    if ($doc.PSObject.Properties['programs'] -and $doc.programs) {
        $programs = @($doc.programs)
    }

    foreach ($raw in $programs) {
        $entry = ConvertTo-SMCatalogObject -Raw $raw
        $entryKey = $entry.id.ToLowerInvariant()
        if (-not [string]::IsNullOrWhiteSpace($entryKey) -and $hiddenSet.ContainsKey($entryKey)) { continue }
        $validation = Test-SMCatalogEntry -Entry $entry
        $entry.validationErrors = $validation.Errors
        if (-not [string]::IsNullOrWhiteSpace($entryKey)) {
            $seenIds[$entryKey] = $list.Count
        }
        $list.Add($entry)
    }

    # Накладаємо користувацькі джерела / ручні перевизначення з налаштувань
    foreach ($custom in @($CustomSources)) {
        if ($null -eq $custom) { continue }
        $entry = ConvertTo-SMCatalogObject -Raw $custom
        $key = $entry.id.ToLowerInvariant()
        if (-not [string]::IsNullOrWhiteSpace($key) -and $hiddenSet.ContainsKey($key)) { continue }
        $entry.isCustomSource = $true
        $validation = Test-SMCatalogEntry -Entry $entry
        $entry.validationErrors = $validation.Errors
        if (-not [string]::IsNullOrWhiteSpace($key) -and $seenIds.ContainsKey($key)) {
            $list[$seenIds[$key]] = $entry
        } else {
            $seenIds[$key] = $list.Count
            $list.Add($entry)
        }
    }

    return ,$list.ToArray()
}

function Get-SMCatalogCategories {
    param([object[]]$Catalog)
    $cats = @($Catalog | ForEach-Object { $_.category } | Where-Object { -not [string]::IsNullOrWhiteSpace($_) } | Sort-Object -Unique)
    return $cats
}

function Normalize-SMCatalogCategories {
    param(
        $SavedCategories,
        [object[]]$Catalog = @()
    )
    $byId = @{}
    $idx = 0
    foreach ($item in @($SavedCategories)) {
        if ($null -eq $item) { continue }
        $id = ''
        $label = ''
        $vis = $true
        $ord = $idx
        $del = $false
        if ($item -is [hashtable]) {
            if ($item.ContainsKey('id')) { $id = [string]$item['id'] }
            if ($item.ContainsKey('label')) { $label = [string]$item['label'] }
            if ($item.ContainsKey('visible') -and $null -ne $item['visible']) { $vis = [bool]$item['visible'] }
            if ($item.ContainsKey('order') -and $null -ne $item['order']) { $ord = [int]$item['order'] }
            if ($item.ContainsKey('deleted') -and $null -ne $item['deleted']) { $del = [bool]$item['deleted'] }
        } else {
            if ($item.PSObject.Properties['id']) { $id = [string]$item.id }
            if ($item.PSObject.Properties['label']) { $label = [string]$item.label }
            if ($item.PSObject.Properties['visible'] -and $null -ne $item.visible) { $vis = [bool]$item.visible }
            if ($item.PSObject.Properties['order'] -and $null -ne $item.order) { $ord = [int]$item.order }
            if ($item.PSObject.Properties['deleted'] -and $null -ne $item.deleted) { $del = [bool]$item.deleted }
        }
        if (-not [string]::IsNullOrWhiteSpace($id)) {
            $key = $id.Trim().ToLowerInvariant()
            $byId[$key] = [PSCustomObject]@{
                id      = $id.Trim()
                label   = if (-not [string]::IsNullOrWhiteSpace($label)) { $label.Trim() } else { $id.Trim() }
                visible = $vis
                order   = $ord
                deleted = $del
            }
        }
        $idx++
    }

    $nextOrder = if ($byId.Count -gt 0) {
        [int](($byId.Values | Measure-Object -Property order -Maximum).Maximum) + 1
    } else {
        0
    }
    foreach ($catName in @(Get-SMCatalogCategories -Catalog $Catalog)) {
        $key = ([string]$catName).Trim().ToLowerInvariant()
        if (-not $byId.ContainsKey($key)) {
            $byId[$key] = [PSCustomObject]@{
                id      = [string]$catName
                label   = [string]$catName
                visible = $true
                order   = $nextOrder
                deleted = $false
            }
            $nextOrder++
        }
    }

    $sorted = @($byId.Values | Sort-Object order, id)
    for ($i = 0; $i -lt $sorted.Count; $i++) {
        $sorted[$i].order = $i
    }
    return $sorted
}

function Get-SMCatalogEntryById {
    param(
        [object[]]$Catalog,
        [string]$Id
    )
    if ([string]::IsNullOrWhiteSpace($Id)) { return $null }
    foreach ($item in @($Catalog)) {
        if ([string]::Equals([string]$item.id, $Id, [System.StringComparison]::OrdinalIgnoreCase)) {
            return $item
        }
    }
    return $null
}

function Search-SMCatalog {
    param(
        [object[]]$Catalog,
        [string]$Query = '',
        [string]$Category = 'All',
        [string]$SourceType = 'All',
        [string]$InstallerType = 'All',
        [switch]$SilentOnly
    )
    $q = Normalize-SMString -Value $Query
    $result = New-Object System.Collections.Generic.List[object]

    foreach ($item in @($Catalog)) {
        if ($Category -and $Category -ne 'All' -and $item.category -ne $Category) { continue }
        if ($SourceType -and $SourceType -ne 'All' -and $item.sourceType -ne $SourceType.ToLowerInvariant()) { continue }
        if ($InstallerType -and $InstallerType -ne 'All' -and $item.installerType -ne $InstallerType.ToLowerInvariant()) { continue }
        if ($SilentOnly -and -not $item.supportsSilent) { continue }

        if (-not [string]::IsNullOrEmpty($q)) {
            $haystack = New-Object System.Collections.Generic.List[string]
            $haystack.Add((Normalize-SMString $item.name))
            $haystack.Add((Normalize-SMString $item.description))
            $haystack.Add((Normalize-SMString $item.publisher))
            $haystack.Add((Normalize-SMString $item.wingetId))
            $haystack.Add((Normalize-SMString $item.category))
            $haystack.Add((Normalize-SMString $item.id))
            foreach ($a in @($item.aliases)) {
                $haystack.Add((Normalize-SMString $a))
            }
            $matched = $false
            foreach ($h in $haystack) {
                if ($h -and $h.Contains($q)) { $matched = $true; break }
            }
            if (-not $matched) { continue }
        }

        $result.Add($item)
    }

    return ,$result.ToArray()
}
