# Download\Download.ps1 — менеджер завантажень із прогресом, швидкістю, скасуванням і перевіркою файлу

function New-SMDownloadItem {
    param(
        [Parameter(Mandatory = $true)][string]$Name,
        [Parameter(Mandatory = $true)][string]$Url,
        [Parameter(Mandatory = $true)][string]$DestinationPath,
        [string]$CatalogId = '',
        [string]$ExpectedSha256 = '',
        [string]$ExpectedPublisher = ''
    )
    return [PSCustomObject]@{
        Id                = [guid]::NewGuid().ToString('N')
        CatalogId         = $CatalogId
        Name              = $Name
        Url               = $Url
        DestinationPath   = $DestinationPath
        ExpectedSha256    = $ExpectedSha256
        ExpectedPublisher = $ExpectedPublisher
        Status            = 'Queued'
        Progress          = 0.0
        DownloadedBytes   = [int64]0
        TotalBytes        = [int64]0
        SpeedBps          = [double]0
        SpeedText         = '—'
        SizeText          = '—'
        EtaText           = '—'
        Verified          = $false
        VerificationText  = 'Не перевірено'
        Sha256            = ''
        Authenticode      = ''
        ErrorMessage      = ''
        Attempts          = 0
        CancelRequested   = $false
        CreatedAt         = (Get-Date).ToString('HH:mm:ss')
    }
}

function Test-SMDownloadedFile {
    param(
        [Parameter(Mandatory = $true)][string]$FilePath,
        [string]$ExpectedSha256 = '',
        [string]$ExpectedPublisher = '',
        [bool]$VerifyAuthenticode = $true,
        [bool]$VerifySha256WhenProvided = $true
    )
    if (-not (Test-Path -LiteralPath $FilePath)) {
        return [PSCustomObject]@{
            Passed           = $false
            Sha256           = ''
            SignatureStatus  = 'Missing'
            Signer           = ''
            Message          = 'Завантажений файл не знайдено.'
            HasWarning       = $false
        }
    }
    $fi = Get-Item -LiteralPath $FilePath
    if ($fi.Length -le 0) {
        return [PSCustomObject]@{
            Passed           = $false
            Sha256           = ''
            SignatureStatus  = 'Empty'
            Signer           = ''
            Message          = 'Завантажений файл порожній (0 байт).'
            HasWarning       = $false
        }
    }

    $sha = Get-SMFileSha256 -FilePath $FilePath
    $hasWarning = $false
    $notes = New-Object System.Collections.Generic.List[string]
    $notes.Add("SHA-256: $($sha.Substring(0, 12))...")

    if ($VerifySha256WhenProvided -and -not [string]::IsNullOrWhiteSpace($ExpectedSha256)) {
        $expClean = $ExpectedSha256.Trim().ToUpperInvariant()
        if ($sha -ne $expClean) {
            return [PSCustomObject]@{
                Passed           = $false
                Sha256           = $sha
                SignatureStatus  = 'HashMismatch'
                Signer           = ''
                Message          = "Контрольна сума SHA-256 НЕ збігається! Очікувалось: $($expClean.Substring(0,12))..., отримано: $($sha.Substring(0,12))..."
                HasWarning       = $true
            }
        }
        $notes.Add('SHA-256 збігається')
    }

    $ext = [System.IO.Path]::GetExtension($FilePath).ToLowerInvariant()
    $sigStatus = 'NotApplicable'
    $signer = ''

    if ($VerifyAuthenticode -and $ext -in @('.exe', '.msi', '.msix', '.appx', '.cab', '.dll', '.ps1')) {
        $sig = Get-SMAuthenticodeInfo -FilePath $FilePath
        $sigStatus = $sig.Status
        $signer = $sig.Signer
        if ($sig.IsValid) {
            $notes.Add("Підпис Valid ($signer)")
            if (-not [string]::IsNullOrWhiteSpace($ExpectedPublisher)) {
                $expPub = Normalize-SMString -Value $ExpectedPublisher
                $actualPub = Normalize-SMString -Value $signer
                if ($actualPub -and -not $actualPub.Contains($expPub) -and -not $expPub.Contains($actualPub)) {
                    $hasWarning = $true
                    $notes.Add("УВАГА: видавець '$signer' відрізняється від очікуваного '$ExpectedPublisher'")
                }
            }
        } else {
            $hasWarning = $true
            $notes.Add("Цифровий підпис: $sigStatus")
        }
    } else {
        $notes.Add("Формат $ext (без Authenticode)")
    }

    return [PSCustomObject]@{
        Passed          = $true
        Sha256          = $sha
        SignatureStatus = $sigStatus
        Signer          = $signer
        Message         = ($notes -join ' | ')
        HasWarning      = $hasWarning
    }
}

function Invoke-SMFileDownload {
    param(
        [Parameter(Mandatory = $true)][string]$Url,
        [Parameter(Mandatory = $true)][string]$DestinationPath,
        [string]$Name = '',
        [string]$ExpectedSha256 = '',
        [string]$ExpectedPublisher = '',
        [string[]]$TrustedDomains = @(),
        [bool]$AllowUntrusted = $false,
        [bool]$VerifyAuthenticode = $true,
        [bool]$VerifySha256WhenProvided = $true,
        [int]$TimeoutSeconds = 300,
        [hashtable]$CancelState = $null,
        [scriptblock]$OnProgress = $null,
        [string]$DataRoot = (Get-SMDataRoot)
    )
    if ([string]::IsNullOrWhiteSpace($Name)) { $Name = Split-Path -Path $DestinationPath -Leaf }

    # 1. Перевірка джерела завантаження
    $trust = Test-SMUrlTrusted -Url $Url -TrustedDomains $TrustedDomains -RequireHttps
    if (-not $trust.Trusted -and -not $AllowUntrusted) {
        $msg = "Завантаження заблоковано політикою безпеки: $($trust.Reason)"
        [void](Write-SMLog -Operation 'Download' -AppName $Name -Source $Url -Result 'Error' -ErrorMessage $msg -DataRoot $DataRoot)
        return [PSCustomObject]@{
            Success          = $false
            Cancelled        = $false
            FilePath         = ''
            BytesDownloaded  = 0
            TotalBytes       = 0
            Verification     = $null
            ErrorMessage     = $msg
        }
    }

    $parent = Split-Path -Path $DestinationPath -Parent
    if (-not [string]::IsNullOrWhiteSpace($parent) -and -not (Test-Path -LiteralPath $parent)) {
        New-Item -ItemType Directory -Path $parent -Force | Out-Null
    }
    $partPath = "$DestinationPath.part"

    Ensure-SMTls12
    $req = $null
    $resp = $null
    $inStream = $null
    $outStream = $null
    $totalBytes = [int64]0
    $downloaded = [int64]0
    $cancelled = $false

    try {
        $req = [System.Net.HttpWebRequest]::Create($Url)
        $req.Method = 'GET'
        $req.UserAgent = 'SoftwareManager-PowerShell/1.0'
        $req.Timeout = [Math]::Min($TimeoutSeconds, 60) * 1000
        $req.ReadWriteTimeout = $TimeoutSeconds * 1000
        $req.AllowAutoRedirect = $true
        $req.MaximumAutomaticRedirections = 10

        $resp = $req.GetResponse()
        $finalUri = $resp.ResponseUri
        if ($finalUri -and $finalUri.Scheme -ne 'https' -and -not $AllowUntrusted) {
            throw "Небезпечний редирект на HTTP: $($finalUri.AbsoluteUri)"
        }

        $totalBytes = [int64]$resp.ContentLength
        $inStream = $resp.GetResponseStream()
        $outStream = [System.IO.File]::Open($partPath, [System.IO.FileMode]::Create, [System.IO.FileAccess]::Write, [System.IO.FileShare]::None)

        $buffer = New-Object byte[] 65536
        $sw = [System.Diagnostics.Stopwatch]::StartNew()
        $lastReportMs = [int64]0

        while ($true) {
            if ($CancelState -and $CancelState.CancelRequested) {
                $cancelled = $true
                break
            }
            $read = $inStream.Read($buffer, 0, $buffer.Length)
            if ($read -le 0) { break }
            $outStream.Write($buffer, 0, $read)
            $downloaded += $read

            $elapsedMs = $sw.ElapsedMilliseconds
            if (($elapsedMs - $lastReportMs) -ge 150) {
                $lastReportMs = $elapsedMs
                $speed = if ($elapsedMs -gt 0) { ($downloaded / ($elapsedMs / 1000.0)) } else { 0 }
                $pct = if ($totalBytes -gt 0) { [Math]::Min(100.0, ($downloaded * 100.0 / $totalBytes)) } else { 0 }
                $eta = if ($totalBytes -gt 0 -and $speed -gt 0) { (($totalBytes - $downloaded) / $speed) } else { -1 }
                if ($OnProgress) {
                    & $OnProgress @{
                        Downloaded = $downloaded
                        Total      = $totalBytes
                        Percent    = $pct
                        SpeedBps   = $speed
                        EtaSeconds = $eta
                    }
                }
            }
        }

        $sw.Stop()
        $outStream.Flush()
        $outStream.Close(); $outStream = $null
        $inStream.Close(); $inStream = $null
        $resp.Close(); $resp = $null

        if ($cancelled) {
            if (Test-Path -LiteralPath $partPath) {
                Remove-Item -LiteralPath $partPath -Force -ErrorAction SilentlyContinue
            }
            [void](Write-SMLog -Operation 'Download' -AppName $Name -Source $Url -Result 'Cancelled' -Details 'Скасовано користувачем.' -DataRoot $DataRoot)
            return [PSCustomObject]@{
                Success         = $false
                Cancelled       = $true
                FilePath        = ''
                BytesDownloaded = $downloaded
                TotalBytes      = $totalBytes
                Verification    = $null
                ErrorMessage    = 'Завантаження скасовано користувачем.'
            }
        }

        if (Test-Path -LiteralPath $DestinationPath) {
            Remove-Item -LiteralPath $DestinationPath -Force -ErrorAction SilentlyContinue
        }
        Move-Item -LiteralPath $partPath -Destination $DestinationPath -Force

        # Перевірка цілісності та підпису
        $ver = Test-SMDownloadedFile -FilePath $DestinationPath -ExpectedSha256 $ExpectedSha256 -ExpectedPublisher $ExpectedPublisher -VerifyAuthenticode $VerifyAuthenticode -VerifySha256WhenProvided $VerifySha256WhenProvided
        if (-not $ver.Passed) {
            [void](Write-SMLog -Operation 'Download' -AppName $Name -Source $Url -Result 'Error' -ErrorMessage $ver.Message -DataRoot $DataRoot)
            return [PSCustomObject]@{
                Success         = $false
                Cancelled       = $false
                FilePath        = $DestinationPath
                BytesDownloaded = $downloaded
                TotalBytes      = $totalBytes
                Verification    = $ver
                ErrorMessage    = $ver.Message
            }
        }

        $logResult = if ($ver.HasWarning) { 'Warning' } else { 'Success' }
        [void](Write-SMLog -Operation 'Download' -AppName $Name -Source $Url -Result $logResult -Details $ver.Message -DataRoot $DataRoot)

        return [PSCustomObject]@{
            Success         = $true
            Cancelled       = $false
            FilePath        = $DestinationPath
            BytesDownloaded = $downloaded
            TotalBytes      = if ($totalBytes -gt 0) { $totalBytes } else { $downloaded }
            Verification    = $ver
            ErrorMessage    = ''
        }
    } catch {
        if ($outStream) { try { $outStream.Close() } catch { } }
        if ($inStream) { try { $inStream.Close() } catch { } }
        if ($resp) { try { $resp.Close() } catch { } }
        if (Test-Path -LiteralPath $partPath) {
            Remove-Item -LiteralPath $partPath -Force -ErrorAction SilentlyContinue
        }
        $msg = $_.Exception.Message
        [void](Write-SMLog -Operation 'Download' -AppName $Name -Source $Url -Result 'Error' -ErrorMessage $msg -DataRoot $DataRoot)
        return [PSCustomObject]@{
            Success         = $false
            Cancelled       = $false
            FilePath        = ''
            BytesDownloaded = $downloaded
            TotalBytes      = $totalBytes
            Verification    = $null
            ErrorMessage    = $msg
        }
    }
}

function Open-SMContainingFolder {
    param([Parameter(Mandatory = $true)][string]$Path)
    if (Test-Path -LiteralPath $Path -PathType Leaf) {
        Start-Process -FilePath 'explorer.exe' -ArgumentList "/select,`"$Path`""
        return $true
    }
    if (Test-Path -LiteralPath $Path -PathType Container) {
        Start-Process -FilePath 'explorer.exe' -ArgumentList "`"$Path`""
        return $true
    }
    return $false
}
