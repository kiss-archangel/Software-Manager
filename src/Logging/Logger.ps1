# Logging\Logger.ps1 — структурований журнал операцій (JSONL) та експорт у TXT

$script:SM_LogSync = New-Object object

function Get-SMLogFilePath {
    param([string]$DataRoot = (Get-SMDataRoot))
    $logDir = Join-Path $DataRoot 'logs'
    if (-not (Test-Path -LiteralPath $logDir)) {
        New-Item -ItemType Directory -Path $logDir -Force | Out-Null
    }
    return (Join-Path $logDir 'operations.jsonl')
}

function Write-SMLog {
    param(
        [Parameter(Mandatory = $true)][string]$Operation,
        [string]$AppName = 'System',
        [string]$Source = '',
        [ValidateSet('Success', 'Warning', 'Error', 'Info', 'Cancelled', 'Skipped')]
        [string]$Result = 'Info',
        [Nullable[int]]$ExitCode = $null,
        [string]$ErrorMessage = '',
        [string]$Details = '',
        [string]$DataRoot = (Get-SMDataRoot)
    )
    $entry = [ordered]@{
        timestamp    = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss')
        appName      = $AppName
        operation    = $Operation
        source       = $Source
        result       = $Result
        exitCode     = $ExitCode
        errorMessage = $ErrorMessage
        details      = $Details
    }
    $line = ($entry | ConvertTo-Json -Compress -Depth 4) + [Environment]::NewLine
    $path = Get-SMLogFilePath -DataRoot $DataRoot
    $utf8NoBom = New-Object System.Text.UTF8Encoding($false)

    [System.Threading.Monitor]::Enter($script:SM_LogSync)
    try {
        [System.IO.File]::AppendAllText($path, $line, $utf8NoBom)
    } finally {
        [System.Threading.Monitor]::Exit($script:SM_LogSync)
    }
    return [PSCustomObject]$entry
}

function Get-SMLogEntries {
    param(
        [string]$Operation = 'All',
        [string]$Result = 'All',
        [string]$Search = '',
        [int]$MaxEntries = 500,
        [string]$DataRoot = (Get-SMDataRoot)
    )
    $path = Get-SMLogFilePath -DataRoot $DataRoot
    if (-not (Test-Path -LiteralPath $path)) {
        return ,@()
    }
    $lines = @()
    [System.Threading.Monitor]::Enter($script:SM_LogSync)
    try {
        $lines = [System.IO.File]::ReadAllLines($path, [System.Text.Encoding]::UTF8)
    } finally {
        [System.Threading.Monitor]::Exit($script:SM_LogSync)
    }

    $items = New-Object System.Collections.Generic.List[object]
    $q = Normalize-SMString -Value $Search

    for ($i = $lines.Count - 1; $i -ge 0; $i--) {
        $line = $lines[$i]
        if ([string]::IsNullOrWhiteSpace($line)) { continue }
        try {
            $obj = $line | ConvertFrom-Json
        } catch {
            continue
        }
        if ($Operation -and $Operation -ne 'All' -and $obj.operation -ne $Operation) { continue }
        if ($Result -and $Result -ne 'All' -and $obj.result -ne $Result) { continue }
        if (-not [string]::IsNullOrEmpty($q)) {
            $blob = Normalize-SMString "$($obj.appName) $($obj.operation) $($obj.source) $($obj.result) $($obj.errorMessage) $($obj.details)"
            if (-not $blob.Contains($q)) { continue }
        }
        $items.Add($obj)
        if ($items.Count -ge $MaxEntries) { break }
    }

    return ,$items.ToArray()
}

function Export-SMLogToTxt {
    param(
        [Parameter(Mandatory = $true)][string]$DestinationPath,
        [string]$DataRoot = (Get-SMDataRoot),
        [int]$MaxEntries = 5000
    )
    $entries = Get-SMLogEntries -MaxEntries $MaxEntries -DataRoot $DataRoot
    $sb = New-Object System.Text.StringBuilder
    [void]$sb.AppendLine('=== Software Manager — Журнал операцій ===')
    [void]$sb.AppendLine("Експортовано: $((Get-Date).ToString('yyyy-MM-dd HH:mm:ss'))")
    [void]$sb.AppendLine("Кількість записів: $($entries.Count)")
    [void]$sb.AppendLine(('-' * 72))

    foreach ($e in $entries) {
        $codeStr = if ($null -ne $e.exitCode) { " | Код: $($e.exitCode)" } else { '' }
        $srcStr = if (-not [string]::IsNullOrWhiteSpace($e.source)) { " | Джерело: $($e.source)" } else { '' }
        [void]$sb.AppendLine("[$($e.timestamp)] [$($e.result)] [$($e.operation)] $($e.appName)$srcStr$codeStr")
        if (-not [string]::IsNullOrWhiteSpace($e.details)) {
            [void]$sb.AppendLine("    Деталі: $($e.details)")
        }
        if (-not [string]::IsNullOrWhiteSpace($e.errorMessage)) {
            [void]$sb.AppendLine("    Помилка: $($e.errorMessage)")
        }
    }

    $utf8Bom = New-Object System.Text.UTF8Encoding($true)
    $parent = Split-Path -Path $DestinationPath -Parent
    if (-not [string]::IsNullOrWhiteSpace($parent) -and -not (Test-Path -LiteralPath $parent)) {
        New-Item -ItemType Directory -Path $parent -Force | Out-Null
    }
    [System.IO.File]::WriteAllText($DestinationPath, $sb.ToString(), $utf8Bom)
    return $DestinationPath
}

function Clear-SMLog {
    param(
        [string]$DataRoot = (Get-SMDataRoot),
        [switch]$CreateBackup
    )
    $path = Get-SMLogFilePath -DataRoot $DataRoot
    if (-not (Test-Path -LiteralPath $path)) { return }
    if ($CreateBackup) {
        $bakName = "operations-$((Get-Date).ToString('yyyyMMdd-HHmmss')).jsonl.bak"
        $bakPath = Join-Path (Split-Path -Path $path -Parent) $bakName
        Copy-Item -LiteralPath $path -Destination $bakPath -Force
    }
    [System.Threading.Monitor]::Enter($script:SM_LogSync)
    try {
        [System.IO.File]::WriteAllText($path, '', (New-Object System.Text.UTF8Encoding($false)))
    } finally {
        [System.Threading.Monitor]::Exit($script:SM_LogSync)
    }
}

function Invoke-SMLogRetention {
    param(
        [int]$RetentionDays = 30,
        [string]$DataRoot = (Get-SMDataRoot)
    )
    if ($RetentionDays -le 0) { return 0 }
    $logDir = Join-Path $DataRoot 'logs'
    if (-not (Test-Path -LiteralPath $logDir)) { return 0 }
    $cutoff = (Get-Date).AddDays(-$RetentionDays)
    $removed = 0
    foreach ($f in (Get-ChildItem -LiteralPath $logDir -Filter '*.bak' -File -ErrorAction SilentlyContinue)) {
        if ($f.LastWriteTime -lt $cutoff) {
            Remove-Item -LiteralPath $f.FullName -Force -ErrorAction SilentlyContinue
            $removed++
        }
    }
    return $removed
}
