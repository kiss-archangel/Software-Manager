# Core\Async.ps1 — асинхронне виконання операцій у Runspaces без блокування WPF UI

function New-SMTaskManager {
    return [PSCustomObject]@{
        Tasks = (New-Object System.Collections.Generic.List[object])
    }
}

function Start-SMAsyncTask {
    param(
        [Parameter(Mandatory = $true)]$TaskManager,
        [Parameter(Mandatory = $true)][string]$Name,
        [Parameter(Mandatory = $true)][string]$AppRoot,
        [Parameter(Mandatory = $true)][scriptblock]$ScriptBlock,
        [hashtable]$Arguments = @{},
        [scriptblock]$OnProgress = $null,
        [scriptblock]$OnComplete = $null,
        [scriptblock]$OnError = $null,
        [string]$Group = 'default'
    )
    $state = [hashtable]::Synchronized(@{
        TaskId          = [guid]::NewGuid().ToString('N')
        Name            = $Name
        Group           = $Group
        Status          = 'Running'
        Progress        = 0.0
        Message         = 'Виконання...'
        CancelRequested = $false
        Result          = $null
        Error           = ''
        Events          = (New-Object System.Collections.Concurrent.ConcurrentQueue[object])
        Context         = $Arguments
        StartedAt       = (Get-Date)
        CompletedAt     = $null
    })

    $rs = [System.Management.Automation.Runspaces.RunspaceFactory]::CreateRunspace()
    $rs.ApartmentState = 'MTA'
    $rs.ThreadOptions = 'ReuseThread'
    $rs.Open()

    $ps = [System.Management.Automation.PowerShell]::Create()
    $ps.Runspace = $rs

    # Завантажуємо всі модулі бекенду всередині фонового Runspace
    $wrapperScript = @'
param($SM_AppRoot, $SM_State, $SM_Args, $SM_UserScript)
$ErrorActionPreference = 'Stop'
try {
    $moduleFiles = @(
        'src\Core\Common.ps1',
        'src\Core\Catalog.ps1',
        'src\Logging\Logger.ps1',
        'src\Settings\Settings.ps1',
        'src\Detection\Detection.ps1',
        'src\Update\Update.ps1',
        'src\Download\Download.ps1',
        'src\Install\Install.ps1',
        'src\Profiles\Profiles.ps1'
    )
    foreach ($rel in $moduleFiles) {
        $full = Join-Path $SM_AppRoot $rel
        if (Test-Path -LiteralPath $full) {
            # Явно читаємо як UTF-8 для сумісності з PS 5.1 навіть без BOM
            $code = [System.IO.File]::ReadAllText($full, [System.Text.Encoding]::UTF8)
            if ($code.Length -gt 0 -and [int]$code[0] -eq 0xFEFF) {
                $code = $code.Substring(1)
            }
            . ([scriptblock]::Create($code))
        }
    }
    $userSb = [scriptblock]::Create($SM_UserScript)
    $res = & $userSb $SM_State $SM_Args
    $SM_State.Result = $res
    if ($SM_State.CancelRequested) {
        $SM_State.Status = 'Cancelled'
    } else {
        $SM_State.Status = 'Completed'
    }
} catch {
    $SM_State.Error = $_.Exception.Message
    if ($SM_State.CancelRequested) {
        $SM_State.Status = 'Cancelled'
    } else {
        $SM_State.Status = 'Failed'
    }
} finally {
    $SM_State.CompletedAt = Get-Date
}
'@

    [void]$ps.AddScript($wrapperScript)
    [void]$ps.AddArgument($AppRoot)
    [void]$ps.AddArgument($state)
    [void]$ps.AddArgument($Arguments)
    [void]$ps.AddArgument($ScriptBlock.ToString())

    $handle = $ps.BeginInvoke()

    $task = [PSCustomObject]@{
        Id         = $state.TaskId
        Name       = $Name
        Group      = $Group
        State      = $state
        PowerShell = $ps
        Runspace   = $rs
        Handle     = $handle
        OnProgress = $OnProgress
        OnComplete = $OnComplete
        OnError    = $OnError
        Disposed   = $false
    }

    $TaskManager.Tasks.Add($task)
    return $task
}

function Test-SMTaskGroupRunning {
    param(
        [Parameter(Mandatory = $true)]$TaskManager,
        [Parameter(Mandatory = $true)][string]$Group
    )
    foreach ($t in $TaskManager.Tasks) {
        if (-not $t.Disposed -and $t.Group -eq $Group -and -not $t.Handle.IsCompleted) {
            return $true
        }
    }
    return $false
}

function Stop-SMAsyncTask {
    param([Parameter(Mandatory = $true)]$Task)
    if ($null -eq $Task) { return }
    $Task.State.CancelRequested = $true
    $Task.State.Message = 'Скасування...'
}

function Update-SMAsyncTasks {
    param([Parameter(Mandatory = $true)]$TaskManager)
    $finished = New-Object System.Collections.Generic.List[object]

    foreach ($task in @($TaskManager.Tasks.ToArray())) {
        if ($task.Disposed) {
            $finished.Add($task)
            continue
        }

        # Зливаємо проміжні події з черги
        $evt = $null
        while ($task.State.Events.TryDequeue([ref]$evt)) {
            if ($task.OnProgress) {
                try { & $task.OnProgress $task.State $evt } catch { }
            }
        }

        if ($task.OnProgress -and -not $task.Handle.IsCompleted) {
            try { & $task.OnProgress $task.State $null } catch { }
        }

        if ($task.Handle.IsCompleted) {
            try {
                [void]$task.PowerShell.EndInvoke($task.Handle)
            } catch {
                if ([string]::IsNullOrEmpty($task.State.Error)) {
                    $task.State.Error = $_.Exception.Message
                }
                if ($task.State.Status -eq 'Running') {
                    $task.State.Status = 'Failed'
                }
            }

            if ($task.State.Status -eq 'Failed' -and $task.OnError) {
                try { & $task.OnError $task.State } catch { }
            } elseif ($task.OnComplete) {
                try { & $task.OnComplete $task.State } catch { }
            }

            try { $task.PowerShell.Dispose() } catch { }
            try { $task.Runspace.Close(); $task.Runspace.Dispose() } catch { }
            $task.Disposed = $true
            $finished.Add($task)
        }
    }

    foreach ($f in $finished) {
        [void]$TaskManager.Tasks.Remove($f)
    }
}

function Stop-AllSMAsyncTasks {
    param(
        [Parameter(Mandatory = $true)]$TaskManager,
        [int]$WaitMilliseconds = 1500
    )
    foreach ($t in @($TaskManager.Tasks.ToArray())) {
        $t.State.CancelRequested = $true
    }
    $deadline = (Get-Date).AddMilliseconds($WaitMilliseconds)
    while ((Get-Date) -lt $deadline) {
        $anyRunning = $false
        foreach ($t in @($TaskManager.Tasks.ToArray())) {
            if (-not $t.Handle.IsCompleted) {
                $anyRunning = $true
                break
            }
        }
        if (-not $anyRunning) { break }
        Start-Sleep -Milliseconds 100
    }
    foreach ($t in @($TaskManager.Tasks.ToArray())) {
        try {
            if (-not $t.Handle.IsCompleted) {
                $t.PowerShell.Stop()
            }
        } catch { }
        try { $t.PowerShell.Dispose() } catch { }
        try { $t.Runspace.Close(); $t.Runspace.Dispose() } catch { }
        $t.Disposed = $true
    }
    $TaskManager.Tasks.Clear()
}
