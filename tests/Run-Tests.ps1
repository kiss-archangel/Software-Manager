# tests\Run-Tests.ps1 — запуск автоматизованої перевірки проєкту (Windows PowerShell 5.1)
param()

$ErrorActionPreference = 'Stop'
$testsDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$repoRoot = Split-Path -Parent $testsDir

Write-Host '=== Software Manager — Автоматизована перевірка ===' -ForegroundColor Cyan
Write-Host "PowerShell: $($PSVersionTable.PSVersion)"
Write-Host "Корінь: $repoRoot"
Write-Host ''

# 1. Перевірка синтаксису усіх PowerShell-файлів
$psFiles = @(Get-ChildItem -Path $repoRoot -Filter '*.ps1' -Recurse -File)
$syntaxErrors = 0
foreach ($f in $psFiles) {
    $tokens = $null
    $errors = $null
    [void][System.Management.Automation.Language.Parser]::ParseFile($f.FullName, [ref]$tokens, [ref]$errors)
    if ($errors -and $errors.Count -gt 0) {
        $syntaxErrors++
        Write-Host "[FAIL] Синтаксис: $($f.FullName)" -ForegroundColor Red
        foreach ($e in $errors) {
            Write-Host "       Рядок $($e.Extent.StartLineNumber): $($e.Message)" -ForegroundColor Red
        }
    }
}
if ($syntaxErrors -eq 0) {
    Write-Host "[PASS] Синтаксис усіх $($psFiles.Count) PowerShell-файлів коректний." -ForegroundColor Green
} else {
    throw "Знайдено синтаксичні помилки ($syntaxErrors)."
}

# 2. Перевірка JSON-файлів
$jsonFiles = @(Get-ChildItem -Path $repoRoot -Filter '*.json' -Recurse -File)
foreach ($f in $jsonFiles) {
    $raw = [System.IO.File]::ReadAllText($f.FullName, [System.Text.Encoding]::UTF8)
    $null = $raw | ConvertFrom-Json
}
Write-Host "[PASS] Усі $($jsonFiles.Count) JSON-файлів валідні." -ForegroundColor Green

# 3. Перевірка Start.ps1 у режимі -NoLaunch
$startScript = Join-Path $repoRoot 'scripts\Start.ps1'
& $startScript -LocalRoot $repoRoot -NoLaunch
Write-Host '[PASS] Start.ps1 перевірка структури та оточення успішна.' -ForegroundColor Green

# 4. Запуск Pester-тестів
$pester = Get-Module -ListAvailable Pester | Select-Object -First 1
if (-not $pester) {
    Write-Host '[WARN] Модуль Pester не знайдено. Базові перевірки завершено успішно.' -ForegroundColor Yellow
    exit 0
}
Import-Module Pester -Force
$res = Invoke-Pester -Script (Join-Path $testsDir 'SoftwareManager.Tests.ps1') -PassThru
if ($res.FailedCount -gt 0) {
    throw "Не пройдено тестів Pester: $($res.FailedCount)"
}
Write-Host "[PASS] Усі $($res.PassedCount) Pester-тестів пройдено успішно!" -ForegroundColor Green
