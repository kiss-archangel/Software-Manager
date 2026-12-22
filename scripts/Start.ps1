# scripts\Start.ps1 - Software Manager launcher (local and GitHub irm | iex)
# NOTE: This bootstrapper is intentionally pure ASCII without UTF-8 BOM so that
# both `irm <url> | iex` and local Windows PowerShell 5.1 `-File` work reliably.
# It does NOT auto-update Software Manager when running locally.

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

function Get-SMRequiredFiles {
    return @(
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
}

function Test-SMProjectRoot {
    param([string]$Root)
    if ([string]::IsNullOrWhiteSpace($Root) -or -not (Test-Path -LiteralPath $Root)) {
        return $false
    }
    foreach ($rel in (Get-SMRequiredFiles)) {
        if (-not (Test-Path -LiteralPath (Join-Path $Root $rel))) {
            return $false
        }
    }
    return $true
}

function Get-SMMissingFiles {
    param([string]$Root)
    $missing = @()
    foreach ($rel in (Get-SMRequiredFiles)) {
        if (-not (Test-Path -LiteralPath (Join-Path $Root $rel))) {
            $missing += $rel
        }
    }
    return $missing
}

function Ensure-SMPs1Utf8Bom {
    param([Parameter(Mandatory = $true)][string]$Root)
    if (-not (Test-Path -LiteralPath $Root)) { return }
    $bom = [byte[]]@(0xEF, 0xBB, 0xBF)
    $startFull = [System.IO.Path]::GetFullPath((Join-Path $Root 'scripts\Start.ps1'))
    $psFiles = Get-ChildItem -LiteralPath $Root -Filter '*.ps1' -Recurse -File -ErrorAction SilentlyContinue
    foreach ($file in @($psFiles)) {
        try {
            # Keep Start.ps1 without BOM for irm | iex compatibility
            $full = [System.IO.Path]::GetFullPath($file.FullName)
            if ([string]::Equals($full, $startFull, [System.StringComparison]::OrdinalIgnoreCase)) {
                continue
            }
            $bytes = [System.IO.File]::ReadAllBytes($file.FullName)
            $hasBom = ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF)
            if (-not $hasBom) {
                $out = New-Object byte[] ($bom.Length + $bytes.Length)
                [Array]::Copy($bom, 0, $out, 0, $bom.Length)
                [Array]::Copy($bytes, 0, $out, $bom.Length, $bytes.Length)
                [System.IO.File]::WriteAllBytes($file.FullName, $out)
            }
        } catch {
            Write-SMStartMsg "Warning: could not update encoding for $($file.Name): $($_.Exception.Message)" 'Yellow'
        }
    }
}

function Test-SMBootstrapEnvironment {
    $isWin = ($env:OS -eq 'Windows_NT') -or ([Environment]::OSVersion.Platform -eq 'Win32NT')
    if (-not $isWin) {
        throw 'Software Manager supports Windows only (WPF).'
    }

    $psVer = $PSVersionTable.PSVersion
    if ($psVer.Major -lt 5 -or ($psVer.Major -eq 5 -and $psVer.Minor -lt 1)) {
        throw "Windows PowerShell 5.1 or newer is required. Current version: $psVer"
    }

    try {
        Add-Type -AssemblyName PresentationFramework -ErrorAction Stop
        Add-Type -AssemblyName PresentationCore -ErrorAction Stop
        Add-Type -AssemblyName WindowsBase -ErrorAction Stop
    } catch {
        throw "Failed to load WPF assemblies (.NET Framework): $($_.Exception.Message)"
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

    Write-SMStartMsg "Downloading project files from GitHub ($Owner/$Repo@$Ref)..." 'Cyan'
    try {
        Invoke-WebRequest -Uri $archiveUrl -OutFile $zipFile -UseBasicParsing -TimeoutSec 120 -Headers @{ 'User-Agent' = 'SoftwareManager-Bootstrapper/1.0' } -ErrorAction Stop
    } catch {
        throw "Failed to download archive from GitHub ($archiveUrl). Check internet connection and repository availability. Details: $($_.Exception.Message)"
    }

    if (-not (Test-Path -LiteralPath $zipFile) -or (Get-Item -LiteralPath $zipFile).Length -lt 1024) {
        if (Test-Path -LiteralPath $zipFile) { Remove-Item -LiteralPath $zipFile -Force -ErrorAction SilentlyContinue }
        throw 'Downloaded GitHub archive is empty or corrupted.'
    }

    try {
        Add-Type -AssemblyName System.IO.Compression.FileSystem -ErrorAction Stop
        New-Item -ItemType Directory -Path $extractTemp -Force | Out-Null
        [System.IO.Compression.ZipFile]::ExtractToDirectory($zipFile, $extractTemp)

        $innerDirs = @(Get-ChildItem -LiteralPath $extractTemp -Directory)
        if ($innerDirs.Count -eq 0) {
            throw 'GitHub archive does not contain a project root folder.'
        }
        $extractedRoot = $innerDirs[0].FullName

        if (Test-Path -LiteralPath $TargetDir) {
            Remove-Item -LiteralPath $TargetDir -Recurse -Force
        }
        New-Item -ItemType Directory -Path $TargetDir -Force | Out-Null
        Copy-Item -Path (Join-Path $extractedRoot '*') -Destination $TargetDir -Recurse -Force

        Ensure-SMPs1Utf8Bom -Root $TargetDir
    } catch {
        throw "Failed to extract Software Manager files: $($_.Exception.Message)"
    } finally {
        if (Test-Path -LiteralPath $zipFile) { Remove-Item -LiteralPath $zipFile -Force -ErrorAction SilentlyContinue }
        if (Test-Path -LiteralPath $extractTemp) { Remove-Item -LiteralPath $extractTemp -Recurse -Force -ErrorAction SilentlyContinue }
    }
}

try {
    Write-SMStartMsg 'Checking Windows and PowerShell compatibility...' 'Cyan'
    Test-SMBootstrapEnvironment

    $resolvedRoot = ''

    if (-not [string]::IsNullOrWhiteSpace($LocalRoot) -and (Test-SMProjectRoot -Root $LocalRoot)) {
        $resolvedRoot = (Resolve-Path -LiteralPath $LocalRoot).Path
        Write-SMStartMsg "Using local project folder: $resolvedRoot" 'Green'
    }

    if ([string]::IsNullOrWhiteSpace($resolvedRoot) -and -not [string]::IsNullOrWhiteSpace($PSScriptRoot)) {
        $candidate = Split-Path -Path $PSScriptRoot -Parent
        if (Test-SMProjectRoot -Root $candidate) {
            $resolvedRoot = $candidate
            Write-SMStartMsg "Detected local project: $resolvedRoot" 'Green'
        }
    }

    if ([string]::IsNullOrWhiteSpace($resolvedRoot)) {
        $runtimeDir = Join-Path ([Environment]::GetFolderPath('LocalApplicationData')) 'SoftwareManager\runtime'
        Download-SMProjectFromGitHub -Owner $RepoOwner -Repo $RepoName -Ref $Branch -TargetDir $runtimeDir
        $resolvedRoot = $runtimeDir
    }

    $missing = @(Get-SMMissingFiles -Root $resolvedRoot)
    if ($missing.Count -gt 0) {
        throw "Missing required project files: $($missing -join ', ')"
    }
    Ensure-SMPs1Utf8Bom -Root $resolvedRoot

    $wingetCmd = Get-Command -Name 'winget.exe' -ErrorAction SilentlyContinue
    if ($wingetCmd) {
        Write-SMStartMsg 'WinGet detected.' 'Green'
    } else {
        Write-SMStartMsg 'WinGet not found - direct URLs, profiles, and portable ZIP apps still work. Install App Installer for WinGet packages.' 'Yellow'
    }

    if ($NoLaunch) {
        Write-SMStartMsg "Check completed successfully (-NoLaunch). Root: $resolvedRoot" 'Green'
        return
    }

    $appScript = Join-Path $resolvedRoot 'src\App.ps1'
    Write-SMStartMsg 'Launching WPF interface...' 'Cyan'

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
    Write-Host '[Software Manager] LAUNCH ERROR:' -ForegroundColor Red
    Write-Host $_.Exception.Message -ForegroundColor Red
    Write-Host ''
    if (-not $NoLaunch -and $Host.Name -eq 'ConsoleHost' -and [string]::IsNullOrWhiteSpace($PSScriptRoot)) {
        try { Read-Host 'Press Enter to exit' | Out-Null } catch { }
    }
    throw
}
