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

function Load-SMSettings {
    param(
        [Parameter(Mandatory = $true)][string]$DefaultSettingsPath,
        [string]$DataRoot = (Get-SMDataRoot)
    )
    $defaults = ConvertTo-SMHashtable -Object (Read-SMJsonFile -Path $DefaultSettingsPath)
    $userPath = Get-SMUserSettingsPath -DataRoot $DataRoot
    if (Test-Path -LiteralPath $userPath) {
        try {
            $userObj = Read-SMJsonFile -Path $userPath
            $userHt = ConvertTo-SMHashtable -Object $userObj
            # Захист: ніколи не зберігаємо токен у settings.json
            if ($userHt.ContainsKey('githubToken')) { $userHt.Remove('githubToken') }
            if ($userHt.ContainsKey('github') -and ($userHt['github'] -is [hashtable])) {
                if ($userHt['github'].ContainsKey('token')) { $userHt['github'].Remove('token') }
            }
            $merged = Merge-SMObjects -Base $defaults -Override $userHt
            return $merged
        } catch {
            return $defaults
        }
    }
    return $defaults
}

function Save-SMSettings {
    param(
        [Parameter(Mandatory = $true)]$Settings,
        [string]$DataRoot = (Get-SMDataRoot)
    )
    $ht = ConvertTo-SMHashtable -Object $Settings
    # Гарантуємо відсутність секретів у JSON-конфігурації
    if ($ht.ContainsKey('githubToken')) { $ht.Remove('githubToken') }
    if ($ht.ContainsKey('github') -and ($ht['github'] -is [hashtable]) -and $ht['github'].ContainsKey('token')) {
        $ht['github'].Remove('token')
    }
    if ($ht.theme -notin @('Dark', 'Light')) { $ht.theme = 'Dark' }
    if ($ht.defaultInstallMode -notin @('Silent', 'Interactive')) { $ht.defaultInstallMode = 'Silent' }
    if ([int]$ht.maxConcurrentDownloads -lt 1) { $ht.maxConcurrentDownloads = 1 }
    if ([int]$ht.maxConcurrentDownloads -gt 5) { $ht.maxConcurrentDownloads = 5 }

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
        'User-Agent' = 'SoftwareManager-PowerShell/1.0'
        'Accept'     = 'application/vnd.github+json'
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
    return (Invoke-WebRequest @params)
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
        $getResp = Invoke-SMGitHubRequest -Url "$apiUrl`?ref=$Branch" -Token $Token
        $existing = $getResp.Content | ConvertFrom-Json
        $existingSha = [string]$existing.sha
    } catch {
        # Файл ще не існує — створюємо новий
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
