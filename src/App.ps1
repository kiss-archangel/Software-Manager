# src\App.ps1 — головна точка входу WPF-застосунку Software Manager (PowerShell 5.1)
param(
    [string]$AppRoot = ''
)

$ErrorActionPreference = 'Stop'

if ([string]::IsNullOrWhiteSpace($AppRoot)) {
    $AppRoot = Split-Path -Path $PSScriptRoot -Parent
}

# Перевіряємо режим STA, обов'язковий для WPF
if ([System.Threading.Thread]::CurrentThread.ApartmentState -ne 'STA') {
    $psExe = Join-Path $env:WINDIR 'System32\WindowsPowerShell\v1.0\powershell.exe'
    $argsList = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-STA', '-File', $PSCommandPath, '-AppRoot', $AppRoot)
    Start-Process -FilePath $psExe -ArgumentList $argsList
    exit 0
}

# Підключаємо модулі в порядку залежностей
$modules = @(
    'src\Core\Common.ps1',
    'src\Core\Catalog.ps1',
    'src\Core\Async.ps1',
    'src\Logging\Logger.ps1',
    'src\Settings\Settings.ps1',
    'src\Detection\Detection.ps1',
    'src\Update\Update.ps1',
    'src\Download\Download.ps1',
    'src\Install\Install.ps1',
    'src\Profiles\Profiles.ps1',
    'src\UI\MainWindow.ps1'
)

foreach ($rel in $modules) {
    $full = Join-Path $AppRoot $rel
    if (-not (Test-Path -LiteralPath $full)) {
        throw "Не знайдено необхідний модуль: $full"
    }
    # Явно читаємо файл як UTF-8 (навіть якщо UTF-8 BOM було втрачено при завантаженні з GitHub)
    $code = [System.IO.File]::ReadAllText($full, [System.Text.Encoding]::UTF8)
    if ($code.Length -gt 0 -and [int]$code[0] -eq 0xFEFF) {
        $code = $code.Substring(1)
    }
    . ([scriptblock]::Create($code))
}

Start-SMSoftwareManagerUI -AppRoot $AppRoot
