# Core\Common.ps1 — спільні утиліти Windows PowerShell 5.1

function Get-SMDataRoot {
    $localAppData = [Environment]::GetFolderPath('LocalApplicationData')
    if ([string]::IsNullOrWhiteSpace($localAppData)) {
        $localAppData = $env:LOCALAPPDATA
    }
    return (Join-Path $localAppData 'SoftwareManager')
}

function Initialize-SMDirectories {
    param(
        [string]$DataRoot = (Get-SMDataRoot)
    )
    $dirs = @(
        $DataRoot,
        (Join-Path $DataRoot 'logs'),
        (Join-Path $DataRoot 'profiles'),
        (Join-Path $DataRoot 'backups'),
        (Join-Path $DataRoot 'secrets'),
        (Join-Path $DataRoot 'state'),
        (Join-Path $DataRoot 'Downloads'),
        (Join-Path $DataRoot 'Portable')
    )
    foreach ($dir in $dirs) {
        if (-not (Test-Path -LiteralPath $dir)) {
            New-Item -ItemType Directory -Path $dir -Force | Out-Null
        }
    }
    return $DataRoot
}

function Expand-SMPath {
    param([string]$Path)
    if ([string]::IsNullOrWhiteSpace($Path)) { return '' }
    return [Environment]::ExpandEnvironmentVariables($Path)
}

function Get-SMSafeFileName {
    param([string]$Name)
    if ([string]::IsNullOrWhiteSpace($Name)) { return 'file' }
    $invalid = [System.IO.Path]::GetInvalidFileNameChars()
    $sb = New-Object System.Text.StringBuilder
    foreach ($ch in $Name.ToCharArray()) {
        if ($invalid -contains $ch) {
            [void]$sb.Append('_')
        } else {
            [void]$sb.Append($ch)
        }
    }
    $clean = $sb.ToString().Trim(' ', '.')
    if ([string]::IsNullOrWhiteSpace($clean)) { return 'file' }
    return $clean
}

function ConvertTo-SMArray {
    param($Value)
    if ($null -eq $Value) { return ,@() }
    return ,@($Value)
}

function Read-SMJsonFile {
    param(
        [Parameter(Mandatory = $true)][string]$Path
    )
    if (-not (Test-Path -LiteralPath $Path)) {
        throw "JSON-файл не знайдено: $Path"
    }
    $raw = [System.IO.File]::ReadAllText($Path, [System.Text.Encoding]::UTF8)
    if ([string]::IsNullOrWhiteSpace($raw)) {
        throw "JSON-файл порожній: $Path"
    }
    # Видаляємо можливий UTF-8 BOM
    if ($raw.Length -gt 0 -and [int]$raw[0] -eq 0xFEFF) {
        $raw = $raw.Substring(1)
    }
    try {
        return ($raw | ConvertFrom-Json)
    } catch {
        throw "Некоректний JSON у файлі '$Path': $($_.Exception.Message)"
    }
}

function Write-SMJsonFile {
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [Parameter(Mandatory = $true)]$Data,
        [int]$Depth = 12
    )
    $parent = Split-Path -Path $Path -Parent
    if (-not [string]::IsNullOrWhiteSpace($parent) -and -not (Test-Path -LiteralPath $parent)) {
        New-Item -ItemType Directory -Path $parent -Force | Out-Null
    }
    $json = $Data | ConvertTo-Json -Depth $Depth
    $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
    $tempPath = "$Path.tmp.$([guid]::NewGuid().ToString('N'))"
    try {
        [System.IO.File]::WriteAllText($tempPath, $json, $utf8NoBom)
        if (Test-Path -LiteralPath $Path) {
            [System.IO.File]::Copy($tempPath, $Path, $true)
            Remove-Item -LiteralPath $tempPath -Force -ErrorAction SilentlyContinue
        } else {
            Move-Item -LiteralPath $tempPath -Destination $Path -Force
        }
    } catch {
        if (Test-Path -LiteralPath $tempPath) {
            Remove-Item -LiteralPath $tempPath -Force -ErrorAction SilentlyContinue
        }
        throw "Помилка запису JSON '$Path': $($_.Exception.Message)"
    }
}

function Test-SMJsonTextValid {
    param([string]$Text)
    if ([string]::IsNullOrWhiteSpace($Text)) { return $false }
    try {
        $null = $Text | ConvertFrom-Json
        return $true
    } catch {
        return $false
    }
}

function Normalize-SMString {
    param([string]$Value)
    if ([string]::IsNullOrWhiteSpace($Value)) { return '' }
    $s = $Value.Trim().ToLowerInvariant()
    # Видаляємо спеціальні символи на кшталт ® ™
    $s = $s -replace '[\u00AE\u2122\u00A9]', ''
    $s = $s -replace '\s+', ' '
    return $s.Trim()
}

function Strip-SMVersionAndArch {
    param([string]$Name)
    $s = Normalize-SMString -Value $Name
    if ([string]::IsNullOrWhiteSpace($s)) { return '' }
    $s = $s -replace '\s*\((?:64-bit|32-bit|x64|x86|arm64|user|system|machine|en-us|uk|ru)[^)]*\)', ''
    $s = $s -replace '\s+(?:v?\d+(?:\.\d+)+[a-z0-9\-]*)$', ''
    $s = $s -replace '\s+(?:x64|x86|arm64|64-bit|32-bit)$', ''
    $s = $s -replace '\s+', ' '
    return $s.Trim()
}

function Compare-SMVersion {
    param(
        [string]$VersionA,
        [string]$VersionB
    )
    if ([string]::IsNullOrWhiteSpace($VersionA) -or [string]::IsNullOrWhiteSpace($VersionB)) {
        return $null
    }
    $cleanA = ($VersionA.Trim() -replace '^[vV]', '')
    $cleanB = ($VersionB.Trim() -replace '^[vV]', '')

    # Спочатку пробуємо [System.Version] після відсікання пре-релізного суфікса
    $numA = ($cleanA -split '[\-\+]')[0]
    $numB = ($cleanB -split '[\-\+]')[0]

    $parsedA = $null
    $parsedB = $null
    $partsA = @($numA.Split('.') | Where-Object { $_ -match '^\d+$' })
    $partsB = @($numB.Split('.') | Where-Object { $_ -match '^\d+$' })

    if ($partsA.Count -ge 1 -and $partsB.Count -ge 1 -and $numA -match '^\d+(\.\d+)*$' -and $numB -match '^\d+(\.\d+)*$') {
        $maxLen = [Math]::Max($partsA.Count, $partsB.Count)
        for ($i = 0; $i -lt $maxLen; $i++) {
            $va = if ($i -lt $partsA.Count) { [int64]$partsA[$i] } else { [int64]0 }
            $vb = if ($i -lt $partsB.Count) { [int64]$partsB[$i] } else { [int64]0 }
            if ($va -lt $vb) { return -1 }
            if ($va -gt $vb) { return 1 }
        }
        $preA = if ($cleanA -match '\-([^\+]+)') { $matches[1] } else { '' }
        $preB = if ($cleanB -match '\-([^\+]+)') { $matches[1] } else { '' }
        if ($preA -eq $preB) { return 0 }
        if ([string]::IsNullOrEmpty($preA)) { return 1 }
        if ([string]::IsNullOrEmpty($preB)) { return -1 }
        return [string]::Compare($preA, $preB, $true)
    }

    if ([string]::Equals($cleanA, $cleanB, [System.StringComparison]::OrdinalIgnoreCase)) {
        return 0
    }
    return $null
}

function Test-SMIsAdministrator {
    try {
        $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
        $principal = New-Object Security.Principal.WindowsPrincipal($identity)
        return $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    } catch {
        return $false
    }
}

function Get-SMSystemArchitecture {
    try {
        if ($env:PROCESSOR_ARCHITECTURE -match 'ARM64' -or $env:PROCESSOR_ARCHITEW6432 -match 'ARM64') {
            return 'arm64'
        }
        if ([Environment]::Is64BitOperatingSystem) {
            return 'x64'
        }
        return 'x86'
    } catch {
        return 'x64'
    }
}

function Get-SMWinGetPath {
    $cmd = Get-Command -Name 'winget.exe' -ErrorAction SilentlyContinue
    if ($cmd -and -not [string]::IsNullOrWhiteSpace($cmd.Source)) {
        return $cmd.Source
    }
    $fallback = Join-Path ([Environment]::GetFolderPath('LocalApplicationData')) 'Microsoft\WindowsApps\winget.exe'
    if (Test-Path -LiteralPath $fallback) {
        return $fallback
    }
    return $null
}

function Test-SMWinGetAvailable {
    return (-not [string]::IsNullOrWhiteSpace((Get-SMWinGetPath)))
}

function Test-SMUrlValid {
    param([string]$Url)
    if ([string]::IsNullOrWhiteSpace($Url)) { return $false }
    $uri = $null
    if (-not [System.Uri]::TryCreate($Url.Trim(), [System.UriKind]::Absolute, [ref]$uri)) {
        return $false
    }
    if ($uri.Scheme -ne 'https' -and $uri.Scheme -ne 'http') {
        return $false
    }
    if (-not [string]::IsNullOrEmpty($uri.UserInfo)) {
        return $false
    }
    return $true
}

function Test-SMUrlTrusted {
    param(
        [Parameter(Mandatory = $true)][string]$Url,
        [string[]]$TrustedDomains = @(),
        [switch]$RequireHttps
    )
    if (-not (Test-SMUrlValid -Url $Url)) {
        return @{ Trusted = $false; Host = ''; Scheme = ''; Reason = 'Некоректний формат URL або недозволена схема.' }
    }
    $uri = [System.Uri]$Url.Trim()
    if ($RequireHttps -and $uri.Scheme -ne 'https') {
        return @{ Trusted = $false; Host = $uri.Host; Scheme = $uri.Scheme; Reason = 'Потрібен захищений протокол HTTPS.' }
    }
    $hostLower = $uri.Host.ToLowerInvariant()
    foreach ($domain in @($TrustedDomains)) {
        if ([string]::IsNullOrWhiteSpace($domain)) { continue }
        $d = $domain.Trim().ToLowerInvariant()
        if ($hostLower -eq $d -or $hostLower.EndsWith(".$d")) {
            return @{ Trusted = $true; Host = $hostLower; Scheme = $uri.Scheme; Reason = "Довірений домен: $d" }
        }
    }
    return @{ Trusted = $false; Host = $hostLower; Scheme = $uri.Scheme; Reason = "Домен '$hostLower' відсутній у списку довірених джерел." }
}

function Get-SMFileSha256 {
    param([Parameter(Mandatory = $true)][string]$FilePath)
    if (-not (Test-Path -LiteralPath $FilePath)) {
        throw "Файл не знайдено для обчислення SHA-256: $FilePath"
    }
    $hash = Get-FileHash -LiteralPath $FilePath -Algorithm SHA256
    return $hash.Hash.ToUpperInvariant()
}

function Get-SMAuthenticodeInfo {
    param([Parameter(Mandatory = $true)][string]$FilePath)
    if (-not (Test-Path -LiteralPath $FilePath)) {
        return @{
            Status        = 'Missing'
            IsValid       = $false
            Signer        = ''
            StatusMessage = 'Файл не знайдено.'
        }
    }
    try {
        $sig = Get-AuthenticodeSignature -LiteralPath $FilePath -ErrorAction Stop
        $signer = ''
        if ($sig.SignerCertificate) {
            $subj = $sig.SignerCertificate.Subject
            if ($subj -match 'CN=([^,]+)') {
                $signer = $matches[1].Trim('"')
            } else {
                $signer = $subj
            }
        }
        return @{
            Status        = [string]$sig.Status
            IsValid       = ($sig.Status -eq 'Valid')
            Signer        = $signer
            StatusMessage = [string]$sig.StatusMessage
        }
    } catch {
        return @{
            Status        = 'Error'
            IsValid       = $false
            Signer        = ''
            StatusMessage = $_.Exception.Message
        }
    }
}

function Test-SMIsCriticalWindowsComponent {
    param(
        [string]$DisplayName,
        [string]$Publisher,
        [string]$SystemComponentFlag,
        [string]$PackageId
    )
    $nameNorm = Normalize-SMString -Value $DisplayName
    $pubNorm = Normalize-SMString -Value $Publisher
    $idNorm = Normalize-SMString -Value $PackageId

    if ($SystemComponentFlag -eq '1') {
        return @{ IsCritical = $true; Reason = 'Системний компонент Windows (SystemComponent=1).' }
    }

    $criticalNamePatterns = @(
        '^microsoft windows\b',
        '^windows\b.*(update|security|defender|driver|hotfix|feature experience)',
        '^update for (windows|microsoft)',
        '^security update for',
        '^hotfix for',
        '^microsoft edge webview2 runtime$',
        '^microsoft edge$',
        '^microsoft visual c\+\+ .* redistributable',
        '^windows driver package',
        '^windows software development kit.*servicing',
        '^microsoft \.net (framework|runtime|host).*$',
        '^microsoft corporation.*system'
    )
    foreach ($pattern in $criticalNamePatterns) {
        if ($nameNorm -match $pattern) {
            return @{ IsCritical = $true; Reason = "Визначено як критичний або системний компонент Windows ($DisplayName)." }
        }
    }

    $criticalIdPrefixes = @(
        'microsoft.windows.',
        'microsoft.windowsdefender',
        'microsoft.sec',
        'microsoft.vclibs',
        'microsoft.ui.xaml',
        'microsoft.net.native',
        'microsoft.webview2'
    )
    foreach ($prefix in $criticalIdPrefixes) {
        if (-not [string]::IsNullOrEmpty($idNorm) -and $idNorm.StartsWith($prefix)) {
            return @{ IsCritical = $true; Reason = "Критичний системний пакет Microsoft ($PackageId)." }
        }
    }

    if ($nameNorm -match '\bkb\d{6,}\b' -and $pubNorm -match 'microsoft') {
        return @{ IsCritical = $true; Reason = 'Оновлення безпеки / патч Windows (KB).' }
    }

    return @{ IsCritical = $false; Reason = '' }
}

function Format-SMBytes {
    param([double]$Bytes)
    if ($Bytes -lt 0 -or [double]::IsNaN($Bytes)) { return '—' }
    if ($Bytes -lt 1024) { return ('{0:N0} Б' -f $Bytes) }
    if ($Bytes -lt 1MB) { return ('{0:N1} КБ' -f ($Bytes / 1KB)) }
    if ($Bytes -lt 1GB) { return ('{0:N1} МБ' -f ($Bytes / 1MB)) }
    return ('{0:N2} ГБ' -f ($Bytes / 1GB))
}

function Format-SMSpeed {
    param([double]$BytesPerSecond)
    if ($BytesPerSecond -le 0 -or [double]::IsNaN($BytesPerSecond)) { return '—' }
    return "$(Format-SMBytes -Bytes $BytesPerSecond)/с"
}

function Format-SMDuration {
    param([double]$Seconds)
    if ($Seconds -lt 0 -or [double]::IsNaN($Seconds) -or [double]::IsInfinity($Seconds)) { return '—' }
    $ts = [TimeSpan]::FromSeconds([Math]::Floor($Seconds))
    if ($ts.TotalHours -ge 1) { return ('{0:D2}:{1:D2}:{2:D2}' -f [int]$ts.TotalHours, $ts.Minutes, $ts.Seconds) }
    return ('{0:D2}:{1:D2}' -f $ts.Minutes, $ts.Seconds)
}

function Invoke-SMExternalProcess {
    param(
        [Parameter(Mandatory = $true)][string]$FilePath,
        [string]$Arguments = '',
        [string]$WorkingDirectory = '',
        [int]$TimeoutSeconds = 600,
        [hashtable]$CancelState = $null,
        [switch]$CaptureOutput,
        [switch]$Hidden
    )
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $FilePath
    $psi.Arguments = $Arguments
    if (-not [string]::IsNullOrWhiteSpace($WorkingDirectory)) {
        $psi.WorkingDirectory = $WorkingDirectory
    }
    if ($CaptureOutput) {
        $psi.UseShellExecute = $false
        $psi.RedirectStandardOutput = $true
        $psi.RedirectStandardError = $true
        $psi.CreateNoWindow = $true
        $psi.StandardOutputEncoding = [System.Text.Encoding]::UTF8
        $psi.StandardErrorEncoding = [System.Text.Encoding]::UTF8
    } else {
        $psi.UseShellExecute = $true
        if ($Hidden) {
            $psi.WindowStyle = [System.Diagnostics.ProcessWindowStyle]::Hidden
        } else {
            $psi.WindowStyle = [System.Diagnostics.ProcessWindowStyle]::Normal
        }
    }

    $proc = New-Object System.Diagnostics.Process
    $proc.StartInfo = $psi

    $outSb = New-Object System.Text.StringBuilder
    $errSb = New-Object System.Text.StringBuilder
    $outTask = $null
    $errTask = $null

    [void]$proc.Start()
    if ($CaptureOutput) {
        $outTask = $proc.StandardOutput.ReadToEndAsync()
        $errTask = $proc.StandardError.ReadToEndAsync()
    }

    $deadline = (Get-Date).AddSeconds($TimeoutSeconds)
    $cancelled = $false
    $timedOut = $false

    while (-not $proc.WaitForExit(200)) {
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

    if ($CaptureOutput -and -not $cancelled -and -not $timedOut) {
        try {
            if ($outTask) { [void]$outSb.Append($outTask.GetAwaiter().GetResult()) }
            if ($errTask) { [void]$errSb.Append($errTask.GetAwaiter().GetResult()) }
        } catch { }
    }

    $exitCode = -1
    if ($cancelled) {
        $exitCode = -999
    } elseif ($timedOut) {
        $exitCode = -998
    } else {
        try { $exitCode = $proc.ExitCode } catch { $exitCode = -1 }
    }
    $proc.Dispose()

    return [PSCustomObject]@{
        ExitCode  = $exitCode
        StdOut    = $outSb.ToString()
        StdErr    = $errSb.ToString()
        Cancelled = $cancelled
        TimedOut  = $timedOut
    }
}
