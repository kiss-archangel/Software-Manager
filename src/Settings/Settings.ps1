# Settings\Settings.ps1 — налаштування, резервні копії, DPAPI/Credential Manager і GitHub-синхронізація

function Get-SMUserSettingsPath {
    param([string]$DataRoot = (Get-SMDataRoot))
    return (Join-Path $DataRoot 'settings.json')
}

function ConvertTo-SMHashtable {
    param($Object)
    if ($null -eq $Object) { return @{} }
    if ($Object -is [hashtable]) { return $Object }
    $ht = @{}
    foreach ($prop in $Object.PSObject.Properties) {
        if ($prop.Value -is [System.Management.Automation.PSCustomObject]) {
            $ht[$prop.Name] = ConvertTo-SMHashtable -Object $prop.Value
        } else {
            $ht[$prop.Name] = $prop.Value
        }
    }
    return $ht
}

function Merge-SMObjects {
    param(
        [hashtable]$Base,
        [hashtable]$Override
    )
    $merged = @{}
    foreach ($k in $Base.Keys) {
        if ($Base[$k] -is [hashtable]) {
            $merged[$k] = Merge-SMObjects -Base $Base[$k] -Override @{}
        } else {
            $merged[$k] = $Base[$k]
        }
    }
    foreach ($k in $Override.Keys) {
        if ($merged.ContainsKey($k) -and ($merged[$k] -is [hashtable]) -and ($Override[$k] -is [hashtable])) {
            $merged[$k] = Merge-SMObjects -Base $merged[$k] -Override $Override[$k]
        } else {
            $merged[$k] = $Override[$k]
        }
    }
    return $merged
}

function Remove-SMSecretsFromSettings {
    param([hashtable]$Settings)
    $copy = Merge-SMObjects -Base $Settings -Override @{}
    if ($copy.ContainsKey('githubToken')) { $copy.Remove('githubToken') }
    if ($copy.ContainsKey('github') -and ($copy['github'] -is [hashtable]) -and $copy['github'].ContainsKey('token')) {
        $copy['github'].Remove('token')
    }
    return $copy
}

function Get-SMDefaultNavigation {
    return @{
        mainTabs = @(
            @{ id = 'Home';      label = 'Home';            visible = $true; order = 0 },
            @{ id = 'Catalog';   label = 'Catalog';         visible = $true; order = 1 },
            @{ id = 'Installed'; label = 'Installed Apps';  visible = $true; order = 2 },
            @{ id = 'Updates';   label = 'Updates';         visible = $true; order = 3 },
            @{ id = 'Downloads'; label = 'Downloads';       visible = $true; order = 4 },
            @{ id = 'Settings';  label = 'Settings & Logs'; visible = $true; order = 5 }
        )
        settingsTabs = @(
            @{ id = 'General';   label = 'Загальні';       visible = $true; order = 0 },
            @{ id = 'Interface'; label = 'Інтерфейс';      visible = $true; order = 1 },
            @{ id = 'Profiles';  label = 'Профілі';        visible = $true; order = 2 },
            @{ id = 'Backups';   label = 'Резервні копії'; visible = $true; order = 3 },
            @{ id = 'GitHub';    label = 'GitHub Sync';    visible = $true; order = 4 },
            @{ id = 'Logs';      label = 'Журнал';         visible = $true; order = 5 }
        )
    }
}

function Normalize-SMNavigationList {
    param(
        $RawItems,
        [Parameter(Mandatory = $true)][object[]]$Defaults,
        [string[]]$AlwaysVisibleIds = @()
    )
    $byId = @{}
    $idx = 0
    foreach ($item in @($RawItems)) {
        if ($null -eq $item) { continue }
        $id = ''
        $label = ''
        $vis = $true
        $ord = $idx
        if ($item -is [hashtable]) {
            if ($item.ContainsKey('id')) { $id = [string]$item['id'] }
            if ($item.ContainsKey('label')) { $label = [string]$item['label'] }
            if ($item.ContainsKey('visible') -and $null -ne $item['visible']) { $vis = [bool]$item['visible'] }
            if ($item.ContainsKey('order') -and $null -ne $item['order']) { $ord = [int]$item['order'] }
        } else {
            if ($item.PSObject.Properties['id']) { $id = [string]$item.id }
            if ($item.PSObject.Properties['label']) { $label = [string]$item.label }
            if ($item.PSObject.Properties['visible'] -and $null -ne $item.visible) { $vis = [bool]$item.visible }
            if ($item.PSObject.Properties['order'] -and $null -ne $item.order) { $ord = [int]$item.order }
        }
        if (-not [string]::IsNullOrWhiteSpace($id)) {
            $byId[$id] = @{ id = $id; label = $label.Trim(); visible = $vis; order = $ord }
        }
        $idx++
    }

    $result = New-Object System.Collections.Generic.List[object]
    foreach ($def in $Defaults) {
        $did = [string]$def['id']
        if ($byId.ContainsKey($did)) {
            $u = $byId[$did]
            $lbl = if (-not [string]::IsNullOrWhiteSpace($u['label'])) { $u['label'] } else { [string]$def['label'] }
            $vis = if ($AlwaysVisibleIds -contains $did) { $true } else { [bool]$u['visible'] }
            $result.Add([PSCustomObject]@{
                id      = $did
                label   = $lbl
                visible = $vis
                order   = [int]$u['order']
            })
        } else {
            $result.Add([PSCustomObject]@{
                id      = $did
                label   = [string]$def['label']
                visible = $true
                order   = [int]$def['order'] + 100
            })
        }
    }

    $sorted = @($result | Sort-Object order, id)
    for ($i = 0; $i -lt $sorted.Count; $i++) {
        $sorted[$i].order = $i
    }
    return ,$sorted
}

function Normalize-SMNavigation {
    param($Navigation)
    $defs = Get-SMDefaultNavigation
    $rawMain = @()
    $rawSub = @()
    if ($null -ne $Navigation) {
        if ($Navigation -is [hashtable]) {
            if ($Navigation.ContainsKey('mainTabs')) { $rawMain = $Navigation['mainTabs'] }
            if ($Navigation.ContainsKey('settingsTabs')) { $rawSub = $Navigation['settingsTabs'] }
        } else {
            if ($Navigation.PSObject.Properties['mainTabs']) { $rawMain = $Navigation.mainTabs }
            if ($Navigation.PSObject.Properties['settingsTabs']) { $rawSub = $Navigation.settingsTabs }
        }
    }
    return @{
        mainTabs     = (Normalize-SMNavigationList -RawItems $rawMain -Defaults $defs.mainTabs -AlwaysVisibleIds @('Settings'))
        settingsTabs = (Normalize-SMNavigationList -RawItems $rawSub -Defaults $defs.settingsTabs -AlwaysVisibleIds @('Interface'))
    }
}

function Load-SMSettings {
    param(
        [Parameter(Mandatory = $true)][string]$DefaultSettingsPath,
        [string]$DataRoot = (Get-SMDataRoot)
    )
    $defaults = ConvertTo-SMHashtable -Object (Read-SMJsonFile -Path $DefaultSettingsPath)
    $userPath = Get-SMUserSettingsPath -DataRoot $DataRoot
    $merged = $defaults
    if (Test-Path -LiteralPath $userPath) {
        try {
            $userObj = Read-SMJsonFile -Path $userPath
            $userHt = Remove-SMSecretsFromSettings -Settings (ConvertTo-SMHashtable -Object $userObj)
            $merged = Merge-SMObjects -Base $defaults -Override $userHt
        } catch {
            $merged = $defaults
        }
    }
    $merged['navigation'] = Normalize-SMNavigation -Navigation $merged['navigation']
    return $merged
}

function Save-SMSettings {
    param(
        [Parameter(Mandatory = $true)]$Settings,
        [string]$DataRoot = (Get-SMDataRoot)
    )
    $ht = Remove-SMSecretsFromSettings -Settings (ConvertTo-SMHashtable -Object $Settings)
    if ($ht.theme -notin @('Dark', 'Light')) { $ht.theme = 'Dark' }
    if ($ht.defaultInstallMode -notin @('Silent', 'Interactive')) { $ht.defaultInstallMode = 'Silent' }
    if ([int]$ht.maxConcurrentDownloads -lt 1) { $ht.maxConcurrentDownloads = 1 }
    if ([int]$ht.maxConcurrentDownloads -gt 5) { $ht.maxConcurrentDownloads = 5 }
    $ht['navigation'] = Normalize-SMNavigation -Navigation $ht['navigation']

    $userPath = Get-SMUserSettingsPath -DataRoot $DataRoot
    Write-SMJsonFile -Path $userPath -Data $ht -Depth 12
    return $userPath
}

# --- Захищене зберігання GitHub-токена (DPAPI CurrentUser у %LOCALAPPDATA% + Windows Credential Manager опція) ---

function Get-SMTokenFilePath {
    param(
        [string]$Target = 'SoftwareManager:GitHubToken',
        [string]$DataRoot = (Get-SMDataRoot)
    )
    $safe = Get-SMSafeFileName -Name $Target
    return (Join-Path (Join-Path $DataRoot 'secrets') "$safe.dpapi")
}

function Save-SMGitHubToken {
    param(
        [Parameter(Mandatory = $true)][string]$Token,
        [string]$Target = 'SoftwareManager:GitHubToken',
        [string]$DataRoot = (Get-SMDataRoot)
    )
    if ([string]::IsNullOrWhiteSpace($Token)) {
        throw 'Токен не може бути порожнім.'
    }
    $trimmed = $Token.Trim()
    # Шифрування DPAPI CurrentUser (доступне лише поточному користувачу Windows)
    Add-Type -AssemblyName System.Security -ErrorAction SilentlyContinue
    $bytes = [System.Text.Encoding]::UTF8.GetBytes($trimmed)
    $entropy = [System.Text.Encoding]::UTF8.GetBytes("SoftwareManager::$Target")
    $protected = [System.Security.Cryptography.ProtectedData]::Protect(
        $bytes,
        $entropy,
        [System.Security.Cryptography.DataProtectionScope]::CurrentUser
    )
    $path = Get-SMTokenFilePath -Target $Target -DataRoot $DataRoot
    $parent = Split-Path -Path $path -Parent
    if (-not (Test-Path -LiteralPath $parent)) {
        New-Item -ItemType Directory -Path $parent -Force | Out-Null
    }
    [System.IO.File]::WriteAllBytes($path, $protected)

    # Додатково очищуємо масив байтів у пам'яті
    [Array]::Clear($bytes, 0, $bytes.Length)
    return [PSCustomObject]@{
        Saved  = $true
        Method = 'DPAPI (CurrentUser)'
        Target = $Target
    }
}

function Get-SMGitHubToken {
    param(
        [string]$Target = 'SoftwareManager:GitHubToken',
        [string]$DataRoot = (Get-SMDataRoot)
    )
    $path = Get-SMTokenFilePath -Target $Target -DataRoot $DataRoot
    if (-not (Test-Path -LiteralPath $path)) {
        return $null
    }
    try {
        Add-Type -AssemblyName System.Security -ErrorAction SilentlyContinue
        $protected = [System.IO.File]::ReadAllBytes($path)
        $entropy = [System.Text.Encoding]::UTF8.GetBytes("SoftwareManager::$Target")
        $bytes = [System.Security.Cryptography.ProtectedData]::Unprotect(
            $protected,
            $entropy,
            [System.Security.Cryptography.DataProtectionScope]::CurrentUser
        )
        $token = [System.Text.Encoding]::UTF8.GetString($bytes)
        [Array]::Clear($bytes, 0, $bytes.Length)
        return $token
    } catch {
        throw "Не вдалося розшифрувати збережений токен (DPAPI): $($_.Exception.Message)"
    }
}

function Remove-SMGitHubToken {
    param(
        [string]$Target = 'SoftwareManager:GitHubToken',
        [string]$DataRoot = (Get-SMDataRoot)
    )
    $path = Get-SMTokenFilePath -Target $Target -DataRoot $DataRoot
    if (Test-Path -LiteralPath $path) {
        Remove-Item -LiteralPath $path -Force
        return $true
    }
    return $false
}

function Test-SMGitHubTokenStored {
    param(
        [string]$Target = 'SoftwareManager:GitHubToken',
        [string]$DataRoot = (Get-SMDataRoot)
    )
    $path = Get-SMTokenFilePath -Target $Target -DataRoot $DataRoot
    return (Test-Path -LiteralPath $path)
}

# --- Резервне копіювання та імпорт/експорт конфігурації ---

function New-SMConfigBackup {
    param(
        [Parameter(Mandatory = $true)]$Settings,
        [string]$DataRoot = (Get-SMDataRoot),
        [string]$DestinationPath = ''
    )
    $backupDir = Join-Path $DataRoot 'backups'
    if (-not (Test-Path -LiteralPath $backupDir)) {
        New-Item -ItemType Directory -Path $backupDir -Force | Out-Null
    }
    if ([string]::IsNullOrWhiteSpace($DestinationPath)) {
        $DestinationPath = Join-Path $backupDir ("backup-$((Get-Date).ToString('yyyyMMdd-HHmmss')).json")
    }

    $profilesDir = Join-Path $DataRoot 'profiles'
    $userProfiles = @()
    if (Test-Path -LiteralPath $profilesDir) {
        foreach ($f in (Get-ChildItem -LiteralPath $profilesDir -Filter '*.json' -File -ErrorAction SilentlyContinue)) {
            if ($f.Name.StartsWith('.')) { continue }
            try {
                $userProfiles += (Read-SMJsonFile -Path $f.FullName)
            } catch { }
        }
    }

    $safeSettings = ConvertTo-SMHashtable -Object $Settings
    if ($safeSettings.ContainsKey('githubToken')) { $safeSettings.Remove('githubToken') }

    $bundle = [ordered]@{
        schemaVersion = 1
        createdAt     = (Get-Date).ToString('o')
        appName       = 'Software Manager'
        settings      = $safeSettings
        profiles      = $userProfiles
    }
    Write-SMJsonFile -Path $DestinationPath -Data $bundle -Depth 14
    return $DestinationPath
}

function Get-SMBackups {
    param([string]$DataRoot = (Get-SMDataRoot))
    $backupDir = Join-Path $DataRoot 'backups'
    if (-not (Test-Path -LiteralPath $backupDir)) { return ,@() }
    $list = @(Get-ChildItem -LiteralPath $backupDir -Filter '*.json' -File -ErrorAction SilentlyContinue |
        Sort-Object LastWriteTime -Descending |
        ForEach-Object {
            [PSCustomObject]@{
                Name      = $_.Name
                Path      = $_.FullName
                CreatedAt = $_.LastWriteTime.ToString('yyyy-MM-dd HH:mm:ss')
                SizeText  = Format-SMBytes -Bytes $_.Length
            }
        })
    return ,$list
}

function Restore-SMConfigBackup {
    param(
        [Parameter(Mandatory = $true)][string]$BackupPath,
        [string]$DataRoot = (Get-SMDataRoot)
    )
    $bundle = Read-SMJsonFile -Path $BackupPath
    if ($null -eq $bundle.PSObject.Properties['settings']) {
        throw 'Файл резервної копії не містить секції "settings".'
    }
    $settingsHt = ConvertTo-SMHashtable -Object $bundle.settings
    [void](Save-SMSettings -Settings $settingsHt -DataRoot $DataRoot)

    $restoredProfiles = 0
    if ($bundle.PSObject.Properties['profiles'] -and $bundle.profiles) {
        $profilesDir = Join-Path $DataRoot 'profiles'
        if (-not (Test-Path -LiteralPath $profilesDir)) {
            New-Item -ItemType Directory -Path $profilesDir -Force | Out-Null
        }
        foreach ($prof in @($bundle.profiles)) {
            if ($prof.id) {
                $safeId = Get-SMSafeFileName -Name ([string]$prof.id)
                $pPath = Join-Path $profilesDir "$safeId.json"
                Write-SMJsonFile -Path $pPath -Data $prof -Depth 12
                $restoredProfiles++
            }
        }
    }

    return [PSCustomObject]@{
        Settings         = $settingsHt
        RestoredProfiles = $restoredProfiles
        BackupPath       = $BackupPath
    }
}

# --- Синхронізація профілів із GitHub ---

function Ensure-SMTls12 {
    try {
        [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
    } catch { }
}

function Invoke-SMGitHubRequest {
    param(
        [Parameter(Mandatory = $true)][string]$Url,
        [string]$Method = 'GET',
        [string]$Body = '',
        [string]$Token = ''
    )
    Ensure-SMTls12
    $headers = @{
        'User-Agent'           = 'SoftwareManager-PowerShell/1.0'
        'Accept'               = 'application/vnd.github+json'
        'X-GitHub-Api-Version' = '2022-11-28'
    }
    if (-not [string]::IsNullOrWhiteSpace($Token)) {
        $headers['Authorization'] = "Bearer $Token"
    }
    $params = @{
        Uri             = $Url
        Method          = $Method
        Headers         = $headers
        TimeoutSec      = 25
        UseBasicParsing = $true
        ErrorAction     = 'Stop'
    }
    if (-not [string]::IsNullOrWhiteSpace($Body)) {
        $params['Body'] = [System.Text.Encoding]::UTF8.GetBytes($Body)
        $params['ContentType'] = 'application/json; charset=utf-8'
    }
    try {
        return (Invoke-WebRequest @params)
    } catch {
        $statusCode = 0
        $ghMessage = ''
        $resp = $_.Exception.Response
        if ($resp) {
            try { $statusCode = [int]$resp.StatusCode } catch { }
            try {
                $stream = $resp.GetResponseStream()
                if ($stream) {
                    $sr = New-Object System.IO.StreamReader($stream, [System.Text.Encoding]::UTF8)
                    $errBody = $sr.ReadToEnd()
                    $sr.Close()
                    if (-not [string]::IsNullOrWhiteSpace($errBody)) {
                        try {
                            $errObj = $errBody | ConvertFrom-Json
                            if ($errObj.message) { $ghMessage = [string]$errObj.message }
                        } catch {
                            $ghMessage = $errBody.Trim()
                        }
                    }
                }
            } catch { }
        }
        $hint = switch ($statusCode) {
            401 { 'Токен недійсний або відкликаний. Згенеруйте новий PAT і збережіть його у DPAPI.' }
            403 { 'Недостатньо прав. Для Fine-grained PAT увімкніть доступ до репозиторію та Repository permissions → Contents: Read and write (для Classic PAT — scope "repo").' }
            404 { 'Файл, гілку або репозиторій не знайдено (перевірте Owner/Repo/Branch та доступ токена).' }
            409 { 'Конфлікт версії файлу на GitHub. Спробуйте повторити запит.' }
            default { '' }
        }
        $parts = @()
        if ($statusCode -gt 0) { $parts += "HTTP $statusCode" }
        if ($ghMessage) { $parts += $ghMessage } else { $parts += $_.Exception.Message }
        if ($hint) { $parts += $hint }
        $ex = New-Object System.Exception(($parts -join ' — '))
        $ex.Data['StatusCode'] = $statusCode
        throw $ex
    }
}

function Get-SMGitHubProfileList {
    param(
        [Parameter(Mandatory = $true)][string]$Owner,
        [Parameter(Mandatory = $true)][string]$Repo,
        [string]$Branch = 'main',
        [string]$ProfilesPath = 'profiles',
        [string]$Token = ''
    )
    $cleanPath = $ProfilesPath.Trim('/')
    $url = "https://api.github.com/repos/$Owner/$Repo/contents/${cleanPath}?ref=$Branch"
    $resp = Invoke-SMGitHubRequest -Url $url -Token $Token
    $items = $resp.Content | ConvertFrom-Json
    $result = @($items | Where-Object { $_.type -eq 'file' -and $_.name -like '*.json' } | ForEach-Object {
        [PSCustomObject]@{
            Name        = [string]$_.name
            Path        = [string]$_.path
            DownloadUrl = [string]$_.download_url
            Sha         = [string]$_.sha
            Size        = [int64]$_.size
        }
    })
    return ,$result
}

function Get-SMGitHubProfileContent {
    param(
        [Parameter(Mandatory = $true)][string]$Owner,
        [Parameter(Mandatory = $true)][string]$Repo,
        [Parameter(Mandatory = $true)][string]$FilePath,
        [string]$Branch = 'main',
        [string]$Token = ''
    )
    $cleanPath = $FilePath.Trim('/')
    if (-not [string]::IsNullOrWhiteSpace($Token)) {
        $apiUrl = "https://api.github.com/repos/$Owner/$Repo/contents/${cleanPath}?ref=$Branch"
        $resp = Invoke-SMGitHubRequest -Url $apiUrl -Token $Token
        $meta = $resp.Content | ConvertFrom-Json
        $rawBytes = [Convert]::FromBase64String(([string]$meta.content) -replace '\s', '')
        $text = [System.Text.Encoding]::UTF8.GetString($rawBytes)
        return ($text | ConvertFrom-Json)
    }
    $rawUrl = "https://raw.githubusercontent.com/$Owner/$Repo/$Branch/$cleanPath"
    $resp = Invoke-SMGitHubRequest -Url $rawUrl
    return ($resp.Content | ConvertFrom-Json)
}

function Push-SMGitHubProfile {
    param(
        [Parameter(Mandatory = $true)][string]$Owner,
        [Parameter(Mandatory = $true)][string]$Repo,
        [Parameter(Mandatory = $true)][string]$FilePath,
        [Parameter(Mandatory = $true)]$Profile,
        [Parameter(Mandatory = $true)][string]$Token,
        [string]$Branch = 'main',
        [string]$CommitMessage = ''
    )
    if ([string]::IsNullOrWhiteSpace($Token)) {
        throw 'Для надсилання профілю в GitHub потрібен збережений GitHub-токен (PAT).'
    }
    $cleanPath = $FilePath.Trim('/')
    $apiUrl = "https://api.github.com/repos/$Owner/$Repo/contents/$cleanPath"
    $existingSha = ''
    try {
        $getResp = Invoke-SMGitHubRequest -Url "${apiUrl}?ref=$Branch" -Token $Token
        $existing = $getResp.Content | ConvertFrom-Json
        $existingSha = [string]$existing.sha
    } catch {
        # Ігноруємо лише 404 (новий файл); помилки доступу 401/403 пробрасуємо одразу
        if ($_.Exception.Data -and $_.Exception.Data['StatusCode'] -ne 404) {
            throw
        }
    }

    $json = $Profile | ConvertTo-Json -Depth 12
    $contentBase64 = [Convert]::ToBase64String([System.Text.Encoding]::UTF8.GetBytes($json))
    if ([string]::IsNullOrWhiteSpace($CommitMessage)) {
        $CommitMessage = "Update profile $($Profile.name) via Software Manager"
    }
    $payload = @{
        message = $CommitMessage
        content = $contentBase64
        branch  = $Branch
    }
    if (-not [string]::IsNullOrEmpty($existingSha)) {
        $payload['sha'] = $existingSha
    }
    $body = $payload | ConvertTo-Json -Depth 4
    $putResp = Invoke-SMGitHubRequest -Url $apiUrl -Method 'PUT' -Body $body -Token $Token
    return ($putResp.Content | ConvertFrom-Json)
}

function Push-SMGitHubSettings {
    param(
        [Parameter(Mandatory = $true)][string]$Owner,
        [Parameter(Mandatory = $true)][string]$Repo,
        [Parameter(Mandatory = $true)]$Settings,
        [Parameter(Mandatory = $true)][string]$Token,
        [string]$FilePath = 'config/user-settings.sync.json',
        [string]$Branch = 'main',
        [string]$CommitMessage = ''
    )
    if ([string]::IsNullOrWhiteSpace($Token)) {
        throw 'Для надсилання налаштувань у GitHub потрібен збережений GitHub-токен (PAT).'
    }
    $cleanPath = $FilePath.Trim('/')
    $apiUrl = "https://api.github.com/repos/$Owner/$Repo/contents/$cleanPath"
    $existingSha = ''
    try {
        $getResp = Invoke-SMGitHubRequest -Url "${apiUrl}?ref=$Branch" -Token $Token
        $existing = $getResp.Content | ConvertFrom-Json
        $existingSha = [string]$existing.sha
    } catch {
        if ($_.Exception.Data -and $_.Exception.Data['StatusCode'] -ne 404) {
            throw
        }
    }

    $safeSettings = Remove-SMSecretsFromSettings -Settings (ConvertTo-SMHashtable -Object $Settings)
    $safeSettings['navigation'] = Normalize-SMNavigation -Navigation $safeSettings['navigation']
    $safeSettings['syncedAt'] = (Get-Date).ToString('o')
    $safeSettings['syncedFromHost'] = $env:COMPUTERNAME

    $json = $safeSettings | ConvertTo-Json -Depth 12
    $contentBase64 = [Convert]::ToBase64String([System.Text.Encoding]::UTF8.GetBytes($json))
    if ([string]::IsNullOrWhiteSpace($CommitMessage)) {
        $CommitMessage = "Sync Software Manager settings from $($env:COMPUTERNAME)"
    }
    $payload = @{
        message = $CommitMessage
        content = $contentBase64
        branch  = $Branch
    }
    if (-not [string]::IsNullOrEmpty($existingSha)) {
        $payload['sha'] = $existingSha
    }
    $body = $payload | ConvertTo-Json -Depth 4
    $putResp = Invoke-SMGitHubRequest -Url $apiUrl -Method 'PUT' -Body $body -Token $Token
    return ($putResp.Content | ConvertFrom-Json)
}

function Pull-SMGitHubSettings {
    param(
        [Parameter(Mandatory = $true)][string]$Owner,
        [Parameter(Mandatory = $true)][string]$Repo,
        [Parameter(Mandatory = $true)][string]$DefaultSettingsPath,
        [string]$FilePath = 'config/user-settings.sync.json',
        [string]$Branch = 'main',
        [string]$Token = '',
        [string]$DataRoot = (Get-SMDataRoot)
    )
    $cleanPath = $FilePath.Trim('/')
    $remoteObj = $null
    if (-not [string]::IsNullOrWhiteSpace($Token)) {
        $apiUrl = "https://api.github.com/repos/$Owner/$Repo/contents/${cleanPath}?ref=$Branch"
        $resp = Invoke-SMGitHubRequest -Url $apiUrl -Token $Token
        $meta = $resp.Content | ConvertFrom-Json
        $rawBytes = [Convert]::FromBase64String(([string]$meta.content) -replace '\s', '')
        $text = [System.Text.Encoding]::UTF8.GetString($rawBytes)
        $remoteObj = $text | ConvertFrom-Json
    } else {
        $rawUrl = "https://raw.githubusercontent.com/$Owner/$Repo/$Branch/$cleanPath"
        $resp = Invoke-SMGitHubRequest -Url $rawUrl
        $remoteObj = $resp.Content | ConvertFrom-Json
    }
    if ($null -eq $remoteObj) {
        throw 'Віддалений файл налаштувань порожній.'
    }
    $defaults = ConvertTo-SMHashtable -Object (Read-SMJsonFile -Path $DefaultSettingsPath)
    $remoteHt = Remove-SMSecretsFromSettings -Settings (ConvertTo-SMHashtable -Object $remoteObj)
    $merged = Merge-SMObjects -Base $defaults -Override $remoteHt
    $merged['navigation'] = Normalize-SMNavigation -Navigation $merged['navigation']
    [void](Save-SMSettings -Settings $merged -DataRoot $DataRoot)
    return $merged
}
