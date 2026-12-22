# scripts\Start.ps1 — запуск Software Manager локально або через GitHub (irm | iex)
# Команда запуску з GitHub:
#   irm https://raw.githubusercontent.com/kiss-archangel/Software-Manager/main/scripts/Start.ps1 | iex
#
# УВАГА: Автооновлення самого Software Manager навмисно НЕ реалізовано.
# Якщо скрипт запущено через irm | iex, він завантажує поточну версію файлів
# із вказаної гілки GitHub у %LOCALAPPDATA%\SoftwareManager\runtime без прав адміністратора.

param(
    [string]$RepoOwner = 'kiss-archangel',
    [string]$RepoName = 'Software-Manager',
    [string]$Branch = 'main',
    [string]$LocalRoot = '',
    [switch]$NoLaunch
)

$ErrorActionPreference = 'Stop'

function Write-SMStartMsg {
    param([string]$Text, [string]$Color = 'Cyan')
    Write-Host "[Software Manager] $Text" -ForegroundColor $Color
}

function Test-SMProjectRoot {
    param([string]$Root)
    if ([string]::IsNullOrWhiteSpace($Root) -or -not (Test-Path -LiteralPath $Root)) {
        return $false
    }
    $required = @(
        'src\App.ps1',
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
        'src\UI\MainWindow.xaml',
        'src\UI\MainWindow.ps1',
        'src\UI\Icons.xaml',
        'src\UI\Themes\Dark.xaml',
        'src\UI\Themes\Light.xaml',
        'catalog\programs.json',
        'config\default-settings.json'
    )
    foreach ($rel in $required) {
        if (-not (Test-Path -LiteralPath (Join-Path $Root $rel))) {
            return $false
        }
    }
    return $true
}

function Get-SMMissingFiles {
    param([string]$Root)
    $required = @(
        'src\App.ps1',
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
        'src\UI\MainWindow.xaml',
        'src\UI\MainWindow.ps1',
        'src\UI\Icons.xaml',
        'src\UI\Themes\Dark.xaml',
        'src\UI\Themes\Light.xaml',
        'catalog\programs.json',
        'config\default-settings.json'
    )
    $missing = @()
    foreach ($rel in $required) {
        if (-not (Test-Path -LiteralPath (Join-Path $Root $rel))) {
            $missing += $rel
        }
    }
    return $missing
}

function Test-SMBootstrapEnvironment {
    # 1. Перевірка ОС Windows
    $isWin = ($env:OS -eq 'Windows_NT') -or ([Environment]::OSVersion.Platform -eq 'Win32NT')
    if (-not $isWin) {
        throw 'Software Manager підтримує лише операційну систему Windows (WPF).'
    }

    # 2. Перевірка версії Windows PowerShell
    $psVer = $PSVersionTable.PSVersion
    if ($psVer.Major -lt 5 -or ($psVer.Major -eq 5 -and $psVer.Minor -lt 1)) {
        throw "Потрібен Windows PowerShell 5.1 або новіший. Поточна версія: $psVer"
    }

    # 3. Перевірка наявності WPF / .NET Framework
    try {
        Add-Type -AssemblyName PresentationFramework -ErrorAction Stop
        Add-Type -AssemblyName PresentationCore -ErrorAction Stop
        Add-Type -AssemblyName WindowsBase -ErrorAction Stop
    } catch {
        throw "Не вдалося завантажити WPF-компоненти .NET Framework: $($_.Exception.Message)"
    }
}

function Download-SMProjectFromGitHub {
    param(
        [string]$Owner,
        [string]$Repo,
        [string]$Ref,
        [string]$TargetDir
    )
    try {
        [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
    } catch { }

    $archiveUrl = "https://github.com/$Owner/$Repo/archive/refs/heads/$Ref.zip"
    $baseData = Join-Path ([Environment]::GetFolderPath('LocalApplicationData')) 'SoftwareManager'
    if (-not (Test-Path -LiteralPath $baseData)) {
        New-Item -ItemType Directory -Path $baseData -Force | Out-Null
    }
    $zipFile = Join-Path $baseData "runtime-download-$([guid]::NewGuid().ToString('N')).zip"
    $extractTemp = Join-Path $baseData "runtime-extract-$([guid]::NewGuid().ToString('N'))"

    Write-SMStartMsg "Завантаження файлів проєкту з GitHub ($Owner/$Repo@$Ref)..." 'Cyan'
    try {
        Invoke-WebRequest -Uri $archiveUrl -OutFile $zipFile -UseBasicParsing -TimeoutSec 120 -Headers @{ 'User-Agent' = 'SoftwareManager-Bootstrapper/1.0' } -ErrorAction Stop
    } catch {
        throw "Не вдалося завантажити архів із GitHub ($archiveUrl). Перевірте інтернет-з'єднання та доступність репозиторію. Деталі: $($_.Exception.Message)"
    }

    if (-not (Test-Path -LiteralPath $zipFile) -or (Get-Item -LiteralPath $zipFile).Length -lt 1024) {
        if (Test-Path -LiteralPath $zipFile) { Remove-Item -LiteralPath $zipFile -Force -ErrorAction SilentlyContinue }
        throw 'Завантажений архів з GitHub порожній або пошкоджений.'
    }

    try {
        Add-Type -AssemblyName System.IO.Compression.FileSystem -ErrorAction Stop
        New-Item -ItemType Directory -Path $extractTemp -Force | Out-Null
        [System.IO.Compression.ZipFile]::ExtractToDirectory($zipFile, $extractTemp)

        $innerDirs = @(Get-ChildItem -LiteralPath $extractTemp -Directory)
        if ($innerDirs.Count -eq 0) {
            throw 'Архів з GitHub не містить кореневої папки проєкту.'
        }
        $extractedRoot = $innerDirs[0].FullName

        if (Test-Path -LiteralPath $TargetDir) {
            Remove-Item -LiteralPath $TargetDir -Recurse -Force
        }
        New-Item -ItemType Directory -Path $TargetDir -Force | Out-Null
        Copy-Item -Path (Join-Path $extractedRoot '*') -Destination $TargetDir -Recurse -Force

        # Гарантуємо UTF-8 BOM на всіх .ps1 файлах (захист від втрати BOM у Git/GitHub)
        Ensure-SMPs1Utf8Bom -Root $TargetDir
    } catch {
        throw "Помилка розпакування файлів Software Manager: $($_.Exception.Message)"
    } finally {
        if (Test-Path -LiteralPath $zipFile) { Remove-Item -LiteralPath $zipFile -Force -ErrorAction SilentlyContinue }
        if (Test-Path -LiteralPath $extractTemp) { Remove-Item -LiteralPath $extractTemp -Recurse -Force -ErrorAction SilentlyContinue }
    }
}

function Ensure-SMPs1Utf8Bom {
    param([Parameter(Mandatory = $true)][string]$Root)
    if (-not (Test-Path -LiteralPath $Root)) { return }
    $bom = [byte[]]@(0xEF, 0xBB, 0xBF)
    $psFiles = Get-ChildItem -LiteralPath $Root -Filter '*.ps1' -Recurse -File -ErrorAction SilentlyContinue
    foreach ($file in @($psFiles)) {
        try {
            $bytes = [System.IO.File]::ReadAllBytes($file.FullName)
            $hasBom = ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF)
            if (-not $hasBom) {
                $out = New-Object byte[] ($bom.Length + $bytes.Length)
                [Array]::Copy($bom, 0, $out, 0, $bom.Length)
                [Array]::Copy($bytes, 0, $out, $bom.Length, $bytes.Length)
                [System.IO.File]::WriteAllBytes($file.FullName, $out)
            }
        } catch {
            Write-SMStartMsg "Попередження: не вдалося оновити кодування $($file.Name): $($_.Exception.Message)" 'Yellow'
        }
    }
}

try {
    Write-SMStartMsg 'Перевірка сумісності Windows і PowerShell...' 'Cyan'
    Test-SMBootstrapEnvironment

    $resolvedRoot = ''

    # 1. Якщо явно передано -LocalRoot
    if (-not [string]::IsNullOrWhiteSpace($LocalRoot) -and (Test-SMProjectRoot -Root $LocalRoot)) {
        $resolvedRoot = (Resolve-Path -LiteralPath $LocalRoot).Path
        Write-SMStartMsg "Використовується локальна папка: $resolvedRoot" 'Green'
    }

    # 2. Якщо скрипт запущено локально з диска (не через iex)
    if ([string]::IsNullOrWhiteSpace($resolvedRoot) -and -not [string]::IsNullOrWhiteSpace($PSScriptRoot)) {
        $candidate = Split-Path -Path $PSScriptRoot -Parent
        if (Test-SMProjectRoot -Root $candidate) {
            $resolvedRoot = $candidate
            Write-SMStartMsg "Виявлено локальний проєкт: $resolvedRoot" 'Green'
        }
    }

    # 3. Якщо запущено через irm | iex — завантажуємо у %LOCALAPPDATA%\SoftwareManager\runtime
    if ([string]::IsNullOrWhiteSpace($resolvedRoot)) {
        $runtimeDir = Join-Path ([Environment]::GetFolderPath('LocalApplicationData')) 'SoftwareManager\runtime'
        Download-SMProjectFromGitHub -Owner $RepoOwner -Repo $RepoName -Ref $Branch -TargetDir $runtimeDir
        $resolvedRoot = $runtimeDir
    }

    # 4. Фінальна перевірка цілісності структури та кодування UTF-8 BOM для PowerShell 5.1
    $missing = @(Get-SMMissingFiles -Root $resolvedRoot)
    if ($missing.Count -gt 0) {
        throw "У проєкті відсутні обов'язкові файли: $($missing -join ', ')"
    }
    Ensure-SMPs1Utf8Bom -Root $resolvedRoot

    # Перевіряємо наявність WinGet (не блокуємо запуск — лише інформуємо)
    $wingetCmd = Get-Command -Name 'winget.exe' -ErrorAction SilentlyContinue
    if ($wingetCmd) {
        Write-SMStartMsg 'WinGet знайдено.' 'Green'
    } else {
        Write-SMStartMsg 'WinGet не виявлено — прямі посилання, профілі та portable-програми працюватимуть; для WinGet-пакетів встановіть App Installer.' 'Yellow'
    }

    if ($NoLaunch) {
        Write-SMStartMsg "Перевірку завершено успішно (-NoLaunch). Корінь: $resolvedRoot" 'Green'
        return
    }

    $appScript = Join-Path $resolvedRoot 'src\App.ps1'
    Write-SMStartMsg 'Запуск WPF-інтерфейсу...' 'Cyan'

    if ([System.Threading.Thread]::CurrentThread.ApartmentState -eq 'STA') {
        & $appScript -AppRoot $resolvedRoot
    } else {
        $psExe = Join-Path $env:WINDIR 'System32\WindowsPowerShell\v1.0\powershell.exe'
        Start-Process -FilePath $psExe -ArgumentList @(
            '-NoProfile',
            '-ExecutionPolicy', 'Bypass',
            '-STA',
            '-File', "`"$appScript`"",
            '-AppRoot', "`"$resolvedRoot`""
        ) | Out-Null
    }
} catch {
    Write-Host ''
    Write-Host '[Software Manager] ПОМИЛКА ЗАПУСКУ:' -ForegroundColor Red
    Write-Host $_.Exception.Message -ForegroundColor Red
    Write-Host ''
    if (-not $NoLaunch -and $Host.Name -eq 'ConsoleHost' -and [string]::IsNullOrWhiteSpace($PSScriptRoot)) {
        try { Read-Host 'Натисніть Enter для виходу' | Out-Null } catch { }
    }
    throw
}
