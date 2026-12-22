# UI\MainWindow.ps1 — контролер WPF-інтерфейсу Software Manager (Windows PowerShell 5.1)

function Start-SMSoftwareManagerUI {
    param(
        [Parameter(Mandatory = $true)][string]$AppRoot
    )

    Add-Type -AssemblyName PresentationFramework -ErrorAction Stop
    Add-Type -AssemblyName PresentationCore -ErrorAction Stop
    Add-Type -AssemblyName WindowsBase -ErrorAction Stop
    Add-Type -AssemblyName System.Windows.Forms -ErrorAction Stop

    # Ініціалізуємо дані та налаштування
    $dataRoot = Initialize-SMDirectories
    $defaultSettingsPath = Join-Path $AppRoot 'config\default-settings.json'
    $catalogPath = Join-Path $AppRoot 'catalog\programs.json'
    $bundledProfilesDir = Join-Path $AppRoot 'profiles'

    $settings = Load-SMSettings -DefaultSettingsPath $defaultSettingsPath -DataRoot $dataRoot
    $null = Invoke-SMLogRetention -RetentionDays ([int]$settings.logRetentionDays) -DataRoot $dataRoot

    $catalog = Load-SMCatalog -CatalogPath $catalogPath -CustomSources $settings.customSources -HiddenIds $settings.hiddenCatalogIds
    $profiles = Load-SMProfiles -BundledProfilesDir $bundledProfilesDir -DataRoot $dataRoot

    # Стан застосунку
    $app = @{
        AppRoot             = $AppRoot
        DataRoot            = $dataRoot
        DefaultSettingsPath = $defaultSettingsPath
        CatalogPath         = $catalogPath
        BundledProfilesDir  = $bundledProfilesDir
        Settings            = $settings
        Catalog             = $catalog
        Profiles            = $profiles
        InstalledApps       = @()
        UpdateItems         = @()
        CatalogVersions     = (Load-SMCatalogVersionCache -DataRoot $dataRoot)
        NavEditMain         = @()
        NavEditSub          = @()
        CatEditItems        = @()
        SelectedCategoryId  = 'All'
        Downloads           = (New-Object System.Collections.ObjectModel.ObservableCollection[object])
        CatalogRows         = (New-Object System.Collections.ObjectModel.ObservableCollection[object])
        InstalledRows       = (New-Object System.Collections.ObjectModel.ObservableCollection[object])
        UpdateRows          = (New-Object System.Collections.ObjectModel.ObservableCollection[object])
        ProfileProgRows     = (New-Object System.Collections.ObjectModel.ObservableCollection[object])
        BackupRows          = (New-Object System.Collections.ObjectModel.ObservableCollection[object])
        GhProfileRows       = (New-Object System.Collections.ObjectModel.ObservableCollection[object])
        LogRows             = (New-Object System.Collections.ObjectModel.ObservableCollection[object])
        TaskManager         = (New-SMTaskManager)
        CurrentModalConfirm = $null
        CurrentModalCancel  = $null
        CurrentModalContext = @{}
        ActiveRecovery      = $null
        SelectedProfile     = $null
        ActiveDownloadTasks = @{}
        IsAdmin             = (Test-SMIsAdministrator)
        WinGetAvailable     = (Test-SMWinGetAvailable)
        SysArch             = (Get-SMSystemArchitecture)
    }

    # Завантаження XAML
    $xamlPath = Join-Path $AppRoot 'src\UI\MainWindow.xaml'
    $xamlRaw = [System.IO.File]::ReadAllText($xamlPath, [System.Text.Encoding]::UTF8)
    # Замінюємо відносні Source у MergedDictionaries на абсолютні pack/file URI
    $uiDirUri = ([System.Uri]((Join-Path $AppRoot 'src\UI') + '\')).AbsoluteUri
    $xamlRaw = $xamlRaw -replace 'Source="Themes/Dark\.xaml"', "Source=`"${uiDirUri}Themes/Dark.xaml`""
    $xamlRaw = $xamlRaw -replace 'Source="Icons\.xaml"', "Source=`"${uiDirUri}Icons.xaml`""

    $reader = [System.Xml.XmlReader]::Create((New-Object System.IO.StringReader($xamlRaw)))
    $window = [System.Windows.Markup.XamlReader]::Load($reader)
    $reader.Close()

    # Мапінг усіх іменованих елементів
    $ui = @{}
    foreach ($name in @(
        'DotWinGetStatus','TxtWinGetBadge','TxtAdminBadge','TxtArchBadge','BtnThemeToggle','TxtThemeToggle',
        'NavPanel','NavHome','NavCatalog','NavInstalled','NavUpdates','NavDownloads','NavSettings',
        'NavLabelHome','NavLabelCatalog','NavLabelInstalled','NavLabelUpdates','NavLabelDownloads','NavLabelSettings',
        'BadgeUpdatesNav','TxtUpdatesBadgeNav','BadgeDownloadsNav','TxtDownloadsBadgeNav',
        'TxtPageTitle','TxtPageSubtitle','GlobalProgressPanel','TxtGlobalProgress','BarGlobalProgress','BtnCancelGlobalTask','BtnHeaderRefresh',
        'NotificationBanner','TxtNotification','BtnCloseNotification',
        'ViewHome','ViewCatalog','ViewInstalled','ViewUpdates','ViewDownloads','TabSettings',
        'RecoveryResumeBanner','TxtRecoveryResumeInfo','BtnResumeRecovery','BtnDiscardRecovery',
        'KpiCatalogCount','KpiInstalledCount','KpiMatchedInfo','KpiUpdatesCount','KpiUpdatesInfo','KpiDownloadsCount','KpiHomeSubDownloads',
        'TxtSafetyMode',
        'BtnQuickScan','BtnQuickCheckUpdates','BtnQuickRestore','BtnQuickOpenCatalog','BtnQuickOpenDownloads',
        'BtnHomeOpenLog','HomeRecentLogsList','TxtHomeNoLogs',
        'TxtCatalogSearch','CategoryPillsPanel','BtnCatalogManageCategories','CmbCatalogCategory','CmbCatalogSource','CmbCatalogInstaller','ChkCatalogSilentOnly','BtnCatalogAddCustom',
        'BtnCatalogCheckVersions','BtnCatalogSelectAll','BtnCatalogClearSel','CmbCatalogInstallMode','ChkCatalogSkipInstalled','TxtCatalogCount',
        'BtnCatalogOpenSite','BtnCatalogDownload','BtnCatalogInstall','BtnCatalogUninstall','GridCatalog',
        'InspectorTitle','InspectorArch','InspectorDesc','InspectorInstalledVer','InspectorLatestVer','InspectorWinGetId','InspectorPublisher','InspectorSource','InspectorSilent','InspectorArgs','InspectorAdmin','BtnInspectorInstall','BtnInspectorUninstall','BtnInspectorRemoveFromCatalog',
        'KpiInstalledTotal','KpiInstalledMatched','KpiInstalledAmbiguous','KpiInstalledProtected',
        'TxtInstalledSearch','CmbInstalledFilter','ChkShowSystemComponents','ChkIncludeAppx','TxtInstalledCount',
        'BtnInstalledScan','BtnInstalledUninstall','GridInstalled',
        'KpiUpdatesAvailable','KpiUpdatesUpToDate','KpiUpdatesUnknown','KpiUpdatesCheckedAt',
        'BtnUpdatesCheck','CmbUpdatesFilter','CmbUpdatesMode','BtnUpdatesOpenSite','BtnUpdatesSelected','BtnUpdatesAll',
        'TxtUpdatesSummary','GridUpdates',
        'KpiDlTotal','KpiDlActive','KpiDlCompleted','KpiDlFailed',
        'TxtDownloadUrl','BtnDownloadAddUrl','BtnDownloadsOpenFolder','BtnDownloadsRetry','BtnDownloadsClear','GridDownloads',
        'TabItemGeneral','TabItemInterface','TabItemProfiles','TabItemBackups','TabItemGitHub','TabItemLogs',
        'CmbSettingTheme','TxtSettingDownloadDir','BtnBrowseDownloadDir','TxtSettingPortableDir','CmbSettingInstallMode',
        'ChkSettingPreferWinGet','ChkSettingSkipInstalled','ChkSettingVerifyAuth','ChkSettingVerifySha','TxtSettingTrustedDomains','BtnSaveSettings',
        'BtnInterfaceReset','BtnInterfaceSave','PanelEditMainTabs','PanelEditSettingsTabs',
        'BtnProfileNew','BtnProfileImport','BtnProfileExport','LstProfiles','TxtProfileDetailName','TxtProfileDetailDesc',
        'BtnProfileEdit','BtnProfileDelete','BtnProfileAddProgram','BtnProfileRemovePrograms','BtnProfileRestoreWizard','BtnProfileInstallSelected','TxtProfileProgCount','GridProfilePrograms',
        'BtnBackupCreate','BtnBackupExport','BtnBackupImport','BtnBackupRestoreSelected','BtnBackupRefresh','GridBackups',
        'TxtGhOwner','TxtGhRepo','TxtGhBranch','TxtGhProfilesPath','TxtGhSettingsPath','BtnGhSaveConfig','BtnGhPullSettings','BtnGhPushSettings','TxtGhSettingsSyncStatus',
        'TxtGhTokenStatus','PwdGhToken','BtnGhSaveToken','BtnGhRemoveToken',
        'BtnGhListProfiles','BtnGhPullProfile','BtnGhPushProfile','GridGhProfiles',
        'TxtLogSearch','CmbLogOperation','CmbLogResult','BtnLogRefresh','BtnLogExport','BtnLogClear','TxtLogCount','GridLogs',
        'ModalOverlay','ModalTitle','ModalBody','ModalBtnCancel','ModalBtnConfirm'
    )) {
        $ctrl = $window.FindName($name)
        if ($null -ne $ctrl) { $ui[$name] = $ctrl }
    }

    # --- Допоміжні функції UI ---

    $applyTheme = {
        param([string]$ThemeName)
        if ($ThemeName -notin @('Dark', 'Light')) { $ThemeName = 'Dark' }
        # Завантажуємо XAML через XamlReader (у PS 5.1 присвоєння $dict.Source записує ключ 'Source' у IDictionary замість CLR-властивості)
        $themeFile = Join-Path $AppRoot "src\UI\Themes\${ThemeName}.xaml"
        $tReader = [System.Xml.XmlReader]::Create($themeFile)
        try {
            $newDict = [System.Windows.Markup.XamlReader]::Load($tReader)
        } finally {
            $tReader.Close()
        }
        $merged = $window.Resources.MergedDictionaries
        if ($merged.Count -gt 0) {
            $merged[0] = $newDict
        } else {
            $merged.Add($newDict)
        }
        $app.Settings.theme = $ThemeName
        $ui.TxtThemeToggle.Text = 'Тема (Light / Dark)'
    }

    $showNotify = {
        param([string]$Message, [ValidateSet('Info', 'Success', 'Warning', 'Error')][string]$Kind = 'Info')
        $ui.TxtNotification.Text = $Message
        switch ($Kind) {
            'Success' { $bg = 'SuccessSoftBrush'; $bd = 'SuccessBrush' }
            'Warning' { $bg = 'WarningSoftBrush'; $bd = 'WarningBrush' }
            'Error'   { $bg = 'DangerSoftBrush';  $bd = 'DangerBrush' }
            default   { $bg = 'InfoSoftBrush';    $bd = 'InfoBrush' }
        }
        $ui.NotificationBanner.Background = $window.FindResource($bg)
        $ui.NotificationBanner.BorderBrush = $window.FindResource($bd)
        $ui.NotificationBanner.Visibility = 'Visible'
    }

    $showModal = {
        param(
            [string]$Title,
            [System.Windows.UIElement[]]$Elements,
            [string]$ConfirmText = 'Підтвердити',
            [string]$CancelText = 'Скасувати',
            [scriptblock]$OnConfirm = $null,
            [scriptblock]$OnCancel = $null,
            [hashtable]$Context = @{},
            [switch]$HideCancel
        )
        $ui.ModalTitle.Text = $Title
        $ui.ModalBody.Children.Clear()
        foreach ($el in @($Elements)) {
            if ($el) { [void]$ui.ModalBody.Children.Add($el) }
        }
        $ui.ModalBtnConfirm.Content = $ConfirmText
        $ui.ModalBtnCancel.Content = $CancelText
        $ui.ModalBtnCancel.Visibility = if ($HideCancel) { 'Collapsed' } else { 'Visible' }
        $app.CurrentModalConfirm = $OnConfirm
        $app.CurrentModalCancel = $OnCancel
        $app.CurrentModalContext = if ($null -ne $Context) { $Context } else { @{} }
        $ui.ModalOverlay.Visibility = 'Visible'
    }

    $closeModal = {
        $ui.ModalOverlay.Visibility = 'Collapsed'
        $ui.ModalBody.Children.Clear()
        $app.CurrentModalConfirm = $null
        $app.CurrentModalCancel = $null
        $app.CurrentModalContext = @{}
    }

    $ui.ModalBtnConfirm.Add_Click({
        $cb = $app.CurrentModalConfirm
        $ctx = $app.CurrentModalContext
        $keepOpen = $false
        if ($cb) {
            try {
                $r = & $cb $ctx
                if ($r -eq 'KEEP_OPEN') { $keepOpen = $true }
            } catch {
                & $showNotify $_.Exception.Message 'Error'
            }
        }
        if (-not $keepOpen) { & $closeModal }
    })

    $ui.ModalBtnCancel.Add_Click({
        $cb = $app.CurrentModalCancel
        & $closeModal
        if ($cb) { try { & $cb } catch { } }
    })

    $ui.BtnCloseNotification.Add_Click({
        $ui.NotificationBanner.Visibility = 'Collapsed'
    })

    $makeText = {
        param([string]$Text, [double]$FontSize = 13, [string]$BrushKey = 'TextPrimary', [string]$Weight = 'Normal', [double]$MarginBottom = 6)
        $tb = New-Object System.Windows.Controls.TextBlock
        $tb.Text = $Text
        $tb.FontSize = $FontSize
        $tb.TextWrapping = 'Wrap'
        $tb.Foreground = $window.FindResource($BrushKey)
        $tb.FontWeight = $Weight
        $tb.Margin = New-Object System.Windows.Thickness(0, 0, 0, $MarginBottom)
        return $tb
    }

    # --- Оновлення представлень ---

    $refreshStatusBadges = {
        $ui.TxtWinGetBadge.Text = if ($app.WinGetAvailable) { 'Ready' } else { 'Missing' }
        $wgBrush = if ($app.WinGetAvailable) { $window.FindResource('SuccessBrush') } else { $window.FindResource('WarningBrush') }
        $ui.TxtWinGetBadge.Foreground = $wgBrush
        if ($ui.DotWinGetStatus) { $ui.DotWinGetStatus.Fill = $wgBrush }
        $ui.TxtAdminBadge.Text = if ($app.IsAdmin) { 'PS 5.1 • Admin' } else { 'PS 5.1 • User' }
        $ui.TxtArchBadge.Text = "$($app.SysArch)"
        if ($ui.TxtSafetyMode) {
            $ui.TxtSafetyMode.Text = if ($app.Settings.defaultInstallMode -eq 'Interactive') { 'Interactive' } else { 'SilentIfSupported' }
        }
    }

    # --- Динамічна навігація (приховування, перейменування, порядок вкладок та підвкладок) ---
    $mainNavMap = @{
        'Home'      = @{ Button = $ui.NavHome;      Label = $ui.NavLabelHome }
        'Catalog'   = @{ Button = $ui.NavCatalog;   Label = $ui.NavLabelCatalog }
        'Installed' = @{ Button = $ui.NavInstalled; Label = $ui.NavLabelInstalled }
        'Updates'   = @{ Button = $ui.NavUpdates;   Label = $ui.NavLabelUpdates }
        'Downloads' = @{ Button = $ui.NavDownloads; Label = $ui.NavLabelDownloads }
        'Settings'  = @{ Button = $ui.NavSettings;  Label = $ui.NavLabelSettings }
    }
    $settingsTabMap = @{
        'General'   = $ui.TabItemGeneral
        'Interface' = $ui.TabItemInterface
        'Profiles'  = $ui.TabItemProfiles
        'Backups'   = $ui.TabItemBackups
        'GitHub'    = $ui.TabItemGitHub
        'Logs'      = $ui.TabItemLogs
    }

    $applyNavigation = {
        $nav = Normalize-SMNavigation -Navigation $app.Settings.navigation
        $app.Settings.navigation = $nav

        $ui.NavPanel.Children.Clear()
        foreach ($cfg in @($nav.mainTabs | Sort-Object order)) {
            $entry = $mainNavMap[$cfg.id]
            if (-not $entry) { continue }
            $entry.Label.Text = [string]$cfg.label
            $entry.Button.Visibility = if ($cfg.visible) { 'Visible' } else { 'Collapsed' }
            [void]$ui.NavPanel.Children.Add($entry.Button)
        }

        $prevSel = $ui.TabSettings.SelectedItem
        $ui.TabSettings.Items.Clear()
        foreach ($cfg in @($nav.settingsTabs | Sort-Object order)) {
            $ti = $settingsTabMap[$cfg.id]
            if (-not $ti) { continue }
            $ti.Header = [string]$cfg.label
            $ti.Visibility = if ($cfg.visible) { 'Visible' } else { 'Collapsed' }
            [void]$ui.TabSettings.Items.Add($ti)
        }
        if ($prevSel -and $prevSel.Visibility -eq 'Visible' -and $ui.TabSettings.Items.Contains($prevSel)) {
            $ui.TabSettings.SelectedItem = $prevSel
        } else {
            $firstVis = @($ui.TabSettings.Items | Where-Object { $_.Visibility -eq 'Visible' } | Select-Object -First 1)
            if ($firstVis) { $ui.TabSettings.SelectedItem = $firstVis }
        }
    }

    $renderNavEditorList = {
        param(
            [System.Windows.Controls.StackPanel]$Container,
            [string]$ListKey,
            [string[]]$AlwaysVisibleIds
        )
        $Container.Children.Clear()
        $items = @($app.$ListKey)
        for ($i = 0; $i -lt $items.Count; $i++) {
            $it = $items[$i]
            $row = New-Object System.Windows.Controls.Border
            $row.Background = $window.FindResource('BgCardSub')
            $row.BorderBrush = $window.FindResource('BorderSubtle')
            $row.BorderThickness = New-Object System.Windows.Thickness(1)
            $row.CornerRadius = New-Object System.Windows.CornerRadius(10)
            $row.Padding = New-Object System.Windows.Thickness(10, 7, 10, 7)
            $row.Margin = New-Object System.Windows.Thickness(0, 0, 0, 7)

            $g = New-Object System.Windows.Controls.Grid
            $c0 = New-Object System.Windows.Controls.ColumnDefinition; $c0.Width = [System.Windows.GridLength]::Auto
            $c1 = New-Object System.Windows.Controls.ColumnDefinition; $c1.Width = New-Object System.Windows.GridLength(1, [System.Windows.GridUnitType]::Star)
            $c2 = New-Object System.Windows.Controls.ColumnDefinition; $c2.Width = [System.Windows.GridLength]::Auto
            [void]$g.ColumnDefinitions.Add($c0)
            [void]$g.ColumnDefinitions.Add($c1)
            [void]$g.ColumnDefinitions.Add($c2)

            $chk = New-Object System.Windows.Controls.CheckBox
            $chk.IsChecked = [bool]$it.visible
            $chk.Margin = New-Object System.Windows.Thickness(0, 0, 8, 0)
            $chk.ToolTip = 'Показати / приховати'
            if ($AlwaysVisibleIds -contains $it.id) {
                $chk.IsChecked = $true
                $chk.IsEnabled = $false
                $chk.ToolTip = 'Обов''язкова вкладка (не можна приховати)'
            } else {
                $chk.Tag = @{ ListKey = $ListKey; Id = $it.id }
                $chk.Add_Click({
                    param($s, $ev)
                    $meta = $s.Tag
                    foreach ($x in @($app.$($meta.ListKey))) {
                        if ($x.id -eq $meta.Id) { $x.visible = ($s.IsChecked -eq $true); break }
                    }
                })
            }
            [System.Windows.Controls.Grid]::SetColumn($chk, 0)
            [void]$g.Children.Add($chk)

            $tb = New-Object System.Windows.Controls.TextBox
            $tb.Text = [string]$it.label
            $tb.Style = $window.FindResource('InputBox')
            $tb.Margin = New-Object System.Windows.Thickness(0, 0, 8, 0)
            $tb.Tag = @{ ListKey = $ListKey; Id = $it.id }
            $tb.Add_TextChanged({
                param($s, $ev)
                $meta = $s.Tag
                foreach ($x in @($app.$($meta.ListKey))) {
                    if ($x.id -eq $meta.Id) { $x.label = $s.Text; break }
                }
            })
            [System.Windows.Controls.Grid]::SetColumn($tb, 1)
            [void]$g.Children.Add($tb)

            $btns = New-Object System.Windows.Controls.StackPanel
            $btns.Orientation = 'Horizontal'
            $bUp = New-Object System.Windows.Controls.Button
            $bUp.Content = '▲'
            $bUp.Style = $window.FindResource('BtnSecondary')
            $bUp.Padding = New-Object System.Windows.Thickness(8, 3, 8, 3)
            $bUp.FontSize = 10
            $bUp.Margin = New-Object System.Windows.Thickness(0, 0, 4, 0)
            $bUp.IsEnabled = ($i -gt 0)
            $bUp.Tag = @{ ListKey = $ListKey; Index = $i; Delta = -1; Container = $Container; Always = $AlwaysVisibleIds; RenderFn = $renderNavEditorList }
            $bUp.Add_Click({
                param($s, $ev)
                $m = $s.Tag
                $arr = @($app.$($m.ListKey))
                $idx = [int]$m.Index
                $target = $idx + [int]$m.Delta
                if ($target -ge 0 -and $target -lt $arr.Count) {
                    $tmp = $arr[$idx]; $arr[$idx] = $arr[$target]; $arr[$target] = $tmp
                    for ($k = 0; $k -lt $arr.Count; $k++) { $arr[$k].order = $k }
                    $app.$($m.ListKey) = $arr
                    & $m.RenderFn $m.Container $m.ListKey $m.Always
                }
            })

            $bDn = New-Object System.Windows.Controls.Button
            $bDn.Content = '▼'
            $bDn.Style = $window.FindResource('BtnSecondary')
            $bDn.Padding = New-Object System.Windows.Thickness(8, 3, 8, 3)
            $bDn.FontSize = 10
            $bDn.IsEnabled = ($i -lt ($items.Count - 1))
            $bDn.Tag = @{ ListKey = $ListKey; Index = $i; Delta = 1; Container = $Container; Always = $AlwaysVisibleIds; RenderFn = $renderNavEditorList }
            $bDn.Add_Click({
                param($s, $ev)
                $m = $s.Tag
                $arr = @($app.$($m.ListKey))
                $idx = [int]$m.Index
                $target = $idx + [int]$m.Delta
                if ($target -ge 0 -and $target -lt $arr.Count) {
                    $tmp = $arr[$idx]; $arr[$idx] = $arr[$target]; $arr[$target] = $tmp
                    for ($k = 0; $k -lt $arr.Count; $k++) { $arr[$k].order = $k }
                    $app.$($m.ListKey) = $arr
                    & $m.RenderFn $m.Container $m.ListKey $m.Always
                }
            })

            [void]$btns.Children.Add($bUp)
            [void]$btns.Children.Add($bDn)
            [System.Windows.Controls.Grid]::SetColumn($btns, 2)
            [void]$g.Children.Add($btns)

            $row.Child = $g
            [void]$Container.Children.Add($row)
        }
    }

    $loadInterfaceEditor = {
        $nav = Normalize-SMNavigation -Navigation $app.Settings.navigation
        $app.NavEditMain = @($nav.mainTabs | ForEach-Object { [PSCustomObject]@{ id = $_.id; label = $_.label; visible = [bool]$_.visible; order = [int]$_.order } })
        $app.NavEditSub = @($nav.settingsTabs | ForEach-Object { [PSCustomObject]@{ id = $_.id; label = $_.label; visible = [bool]$_.visible; order = [int]$_.order } })
        & $renderNavEditorList $ui.PanelEditMainTabs 'NavEditMain' @('Settings')
        & $renderNavEditorList $ui.PanelEditSettingsTabs 'NavEditSub' @('Interface')
    }

    $refreshHomeLogs = {
        $recent = Get-SMLogEntries -MaxEntries 6 -DataRoot $app.DataRoot
        $rows = @()
        foreach ($e in @($recent)) {
            $rows += [PSCustomObject]@{
                AppName = $e.appName
                SubText = "$($e.timestamp) • $($e.operation)"
                Result  = $e.result
            }
        }
        $ui.HomeRecentLogsList.ItemsSource = $rows
        $ui.TxtHomeNoLogs.Visibility = if ($rows.Count -eq 0) { 'Visible' } else { 'Collapsed' }
    }

    $refreshRecoveryBanner = {
        $rec = Get-SMRecoverySession -DataRoot $app.DataRoot
        $app.ActiveRecovery = $rec
        if ($rec) {
            $done = @($rec.items | Where-Object { $_.status -in @('Success', 'Skipped') }).Count
            $pending = @($rec.items | Where-Object { $_.status -in @('Pending', 'InProgress') }).Count
            $ui.TxtRecoveryResumeInfo.Text = "Профіль «$($rec.profileName)»: виконано/пропущено $done, залишилось встановити $pending."
            $ui.RecoveryResumeBanner.Visibility = 'Visible'
        } else {
            $ui.RecoveryResumeBanner.Visibility = 'Collapsed'
        }
    }

    $refreshKpis = {
        $ui.KpiCatalogCount.Text = [string]@($app.Catalog).Count
        $ui.KpiDownloadsCount.Text = [string]@($app.Profiles).Count

        $totalInst = @($app.InstalledApps).Count
        if ($totalInst -gt 0) {
            $ui.KpiInstalledCount.Text = [string]$totalInst
            $matched = @($app.InstalledApps | Where-Object { $_.MatchStatus -eq 'Matched' }).Count
            $amb = @($app.InstalledApps | Where-Object { $_.MatchStatus -eq 'Ambiguous' }).Count
            $prot = @($app.InstalledApps | Where-Object { $_.IsCriticalWindows }).Count
            $ui.KpiMatchedInfo.Text = "Зіставлено: $matched | Неоднозначних: $amb"
            $ui.KpiInstalledTotal.Text = [string]$totalInst
            $ui.KpiInstalledMatched.Text = [string]$matched
            $ui.KpiInstalledAmbiguous.Text = [string]$amb
            $ui.KpiInstalledProtected.Text = [string]$prot
        }

        $dlTotal = $app.Downloads.Count
        $dlActive = @($app.Downloads | Where-Object { $_.Status -in @('Downloading', 'Queued') }).Count
        $dlDone = @($app.Downloads | Where-Object { $_.Status -eq 'Completed' }).Count
        $dlFail = @($app.Downloads | Where-Object { $_.Status -in @('Failed', 'Cancelled') }).Count
        $ui.KpiHomeSubDownloads.Text = "Черга завантажень: $dlTotal"
        $ui.KpiDlTotal.Text = [string]$dlTotal
        $ui.KpiDlActive.Text = [string]$dlActive
        $ui.KpiDlCompleted.Text = [string]$dlDone
        $ui.KpiDlFailed.Text = [string]$dlFail

        if ($dlActive -gt 0) {
            $ui.TxtDownloadsBadgeNav.Text = [string]$dlActive
            $ui.BadgeDownloadsNav.Visibility = 'Visible'
        } else {
            $ui.BadgeDownloadsNav.Visibility = 'Collapsed'
        }
    }

    $updateInspector = {
        $sel = $ui.GridCatalog.SelectedItem
        if (-not $sel -and $app.CatalogRows.Count -gt 0) {
            $sel = $app.CatalogRows[0]
        }
        if (-not $sel -or -not $sel.Entry) {
            $ui.InspectorTitle.Text = 'Оберіть програму'
            $ui.InspectorArch.Text = '—'
            $ui.InspectorDesc.Text = 'Натисніть на рядок у каталозі, щоб переглянути параметри встановлення.'
            $ui.InspectorWinGetId.Text = '—'
            $ui.InspectorPublisher.Text = '—'
            $ui.InspectorSource.Text = '—'
            $ui.InspectorSilent.Text = '—'
            $ui.InspectorArgs.Text = '—'
            $ui.InspectorAdmin.Text = '—'
            $ui.BtnInspectorRemoveFromCatalog.Visibility = 'Collapsed'
            return
        }
        $e = $sel.Entry
        $ui.InspectorTitle.Text = $e.name
        $ui.InspectorArch.Text = if ($e.architectures -and @($e.architectures).Count -gt 0) { ($e.architectures -join ' / ') } else { 'x64' }
        $ui.InspectorDesc.Text = if ($e.description) { $e.description } else { 'Опис відсутній.' }
        $ui.InspectorInstalledVer.Text = if ($sel.InstalledVersion) { $sel.InstalledVersion } else { '—' }
        $ui.InspectorLatestVer.Text = if ($sel.LatestVersion) { $sel.LatestVersion } else { '—' }
        $ui.InspectorWinGetId.Text = if ($e.wingetId) { $e.wingetId } else { '—' }
        $ui.InspectorPublisher.Text = if ($e.publisher) { $e.publisher } else { '—' }
        $ui.InspectorSource.Text = "$($e.installerType.ToUpperInvariant()) • $($e.sourceType)"
        $ui.InspectorSilent.Text = if ($e.supportsSilent) { 'Підтримується' } else { 'Лише звичайний' }
        $ui.InspectorSilent.Foreground = if ($e.supportsSilent) { $window.FindResource('SuccessBrush') } else { $window.FindResource('WarningBrush') }
        $ui.InspectorArgs.Text = if ($e.silentArgs) { $e.silentArgs } else { '—' }
        $ui.InspectorAdmin.Text = if ($e.requiresAdmin -eq $true) { 'Потрібні (Admin)' } elseif ($e.requiresAdmin -eq $false) { 'Не потрібні (User)' } else { 'Залежить від пакета' }
        $ui.BtnInspectorInstall.Content = "Встановити $($e.name)"
        if ($sel.InstalledApp) {
            $ui.BtnInspectorUninstall.Content = "Видалити $($e.name) з ПК"
            $ui.BtnInspectorUninstall.IsEnabled = (-not $sel.InstalledApp.IsCriticalWindows)
            $ui.BtnInspectorUninstall.Visibility = 'Visible'
        } else {
            $ui.BtnInspectorUninstall.Visibility = 'Collapsed'
        }
        $ui.BtnInspectorRemoveFromCatalog.IsEnabled = $true
        $ui.BtnInspectorRemoveFromCatalog.Visibility = 'Visible'
    }

    $getCategoryLabelMap = {
        $cats = Normalize-SMCatalogCategories -SavedCategories $app.Settings.catalogCategories -Catalog $app.Catalog
        $map = @{}
        foreach ($c in @($cats)) {
            $map[([string]$c.id).ToLowerInvariant()] = [string]$c.label
        }
        return $map
    }

    $refreshCatalogGrid = {
        $q = if ($ui.TxtCatalogSearch.Text) { $ui.TxtCatalogSearch.Text } else { '' }
        $catSel = if ($ui.CmbCatalogCategory.SelectedItem -and $ui.CmbCatalogCategory.SelectedItem.Tag) {
            [string]$ui.CmbCatalogCategory.SelectedItem.Tag
        } elseif ($app.SelectedCategoryId) {
            [string]$app.SelectedCategoryId
        } else {
            'All'
        }
        $srcSel = if ($ui.CmbCatalogSource.SelectedItem) { [string]$ui.CmbCatalogSource.SelectedItem } else { 'All' }
        $instSel = if ($ui.CmbCatalogInstaller.SelectedItem) { [string]$ui.CmbCatalogInstaller.SelectedItem } else { 'All' }
        $silentOnly = ($ui.ChkCatalogSilentOnly.IsChecked -eq $true)

        $filtered = Search-SMCatalog -Catalog $app.Catalog -Query $q -Category $catSel -SourceType $srcSel -InstallerType $instSel -SilentOnly:$silentOnly
        $catLabels = & $getCategoryLabelMap

        $app.CatalogRows.Clear()
        $successBg = $window.FindResource('SuccessSoftBrush')
        $successFg = $window.FindResource('SuccessBrush')
        $accentBg = $window.FindResource('AccentSoftBrush')
        $accentFg = $window.FindResource('AccentBrush')
        $neutralBg = $window.FindResource('BgElevated')
        $neutralFg = $window.FindResource('TextMuted')

        foreach ($item in @($filtered)) {
            $matchedInst = $null
            foreach ($ins in @($app.InstalledApps)) {
                if ($ins.CatalogId -and $ins.MatchStatus -eq 'Matched' -and [string]::Equals($ins.CatalogId, $item.id, [System.StringComparison]::OrdinalIgnoreCase)) {
                    $matchedInst = $ins; break
                }
            }
            $upEntry = $null
            foreach ($u in @($app.UpdateItems)) {
                if ([string]::Equals([string]$u.Id, $item.id, [System.StringComparison]::OrdinalIgnoreCase) -or
                    (-not [string]::IsNullOrWhiteSpace($item.wingetId) -and [string]::Equals([string]$u.WinGetId, $item.wingetId, [System.StringComparison]::OrdinalIgnoreCase))) {
                    $upEntry = $u; break
                }
            }

            $instVer = if ($matchedInst -and $matchedInst.Version) { [string]$matchedInst.Version } else { '—' }
            $latestVer = '—'
            if ($upEntry -and $upEntry.AvailableVersion -and $upEntry.AvailableVersion -ne '—') {
                $latestVer = [string]$upEntry.AvailableVersion
            } elseif ($app.CatalogVersions -and $app.CatalogVersions.ContainsKey($item.id.ToLowerInvariant())) {
                $latestVer = [string]$app.CatalogVersions[$item.id.ToLowerInvariant()]
            }

            $hasUpdate = $false
            if ($upEntry -and $upEntry.Status -eq 'UpdateAvailable') {
                $hasUpdate = $true
            } elseif ($matchedInst -and $instVer -ne '—' -and $latestVer -ne '—') {
                $cmp = Compare-SMVersion -VersionA $instVer -VersionB $latestVer
                if ($cmp -eq -1) { $hasUpdate = $true }
            }

            $rowState = 'NotInstalled'
            $statusLabel = 'Не виявлено'
            $badgeBg = $neutralBg
            $badgeFg = $neutralFg
            if ($hasUpdate) {
                $rowState = 'UpdateAvailable'
                $statusLabel = "Є оновлення"
                $badgeBg = $accentBg
                $badgeFg = $accentFg
            } elseif ($matchedInst) {
                $rowState = 'Installed'
                $statusLabel = 'Встановлено'
                $badgeBg = $successBg
                $badgeFg = $successFg
            }

            $catKey = ([string]$item.category).ToLowerInvariant()
            $catDisplay = if ($catLabels.ContainsKey($catKey)) { $catLabels[$catKey] } else { [string]$item.category }
            $srcBadge = if ($item.wingetId) { $item.wingetId } elseif ($item.sourceType -eq 'portable_zip') { 'Portable ZIP' } elseif ($item.sourceType -eq 'direct') { 'Direct URL' } else { 'Офіційний сайт' }
            $app.CatalogRows.Add([PSCustomObject]@{
                IsSelected       = $false
                CatalogId        = $item.id
                Name             = $item.name
                Category         = $catDisplay
                CategoryId       = $item.category
                Publisher        = $item.publisher
                SourceBadge      = $srcBadge
                InstallerType    = $item.installerType.ToUpperInvariant()
                SilentText       = if ($item.supportsSilent) { 'Так' } else { 'Ні' }
                InstalledVersion = $instVer
                LatestVersion    = $latestVer
                InstalledStatus  = $statusLabel
                RowState         = $rowState
                BadgeBg          = $badgeBg
                BadgeFg          = $badgeFg
                Description      = $item.description
                Entry            = $item
                InstalledApp     = $matchedInst
            })
        }
        $ui.TxtCatalogCount.Text = "Показано: $($app.CatalogRows.Count)"
        & $updateInspector
    }

    $populateCatalogFilters = {
        $allCats = @(Normalize-SMCatalogCategories -SavedCategories $app.Settings.catalogCategories -Catalog $app.Catalog)
        $app.Settings.catalogCategories = $allCats
        $activeCats = @($allCats | Where-Object { -not $_.deleted } | Sort-Object order)

        $prevCatId = if ($app.SelectedCategoryId) { [string]$app.SelectedCategoryId } else { 'All' }
        if ($prevCatId -ne 'All' -and (@($activeCats | Where-Object { $_.id -eq $prevCatId }).Count -eq 0)) {
            $prevCatId = 'All'
        }
        $app.SelectedCategoryId = $prevCatId

        $ui.CmbCatalogCategory.Items.Clear()
        $allItem = New-Object System.Windows.Controls.ComboBoxItem
        $allItem.Content = 'Усі'
        $allItem.Tag = 'All'
        [void]$ui.CmbCatalogCategory.Items.Add($allItem)
        $selItemObj = $allItem
        foreach ($c in $activeCats) {
            $ci = New-Object System.Windows.Controls.ComboBoxItem
            $ci.Content = [string]$c.label
            $ci.Tag = [string]$c.id
            [void]$ui.CmbCatalogCategory.Items.Add($ci)
            if ($c.id -eq $prevCatId) { $selItemObj = $ci }
        }
        $ui.CmbCatalogCategory.SelectedItem = $selItemObj

        # Populate tenonUI category pill toggles (all visible non-deleted categories!)
        $ui.CategoryPillsPanel.Children.Clear()
        $pillStyle = $window.FindResource('CategoryPill')
        $pillEntries = @([PSCustomObject]@{ id = 'All'; label = 'Усі' }) + @($activeCats | Where-Object { $_.visible })
        foreach ($pc in $pillEntries) {
            $rb = New-Object System.Windows.Controls.RadioButton
            $rb.Content = [string]$pc.label
            $rb.Tag = [string]$pc.id
            $rb.GroupName = 'CatalogCategoryPills'
            $rb.Style = $pillStyle
            $rb.Margin = New-Object System.Windows.Thickness(0, 0, 4, 4)
            if ($pc.id -eq $prevCatId) { $rb.IsChecked = $true }
            $rb.Add_Click({
                param($s, $ev)
                $tag = [string]$s.Tag
                $app.SelectedCategoryId = $tag
                foreach ($it in $ui.CmbCatalogCategory.Items) {
                    if ([string]$it.Tag -eq $tag) { $ui.CmbCatalogCategory.SelectedItem = $it; break }
                }
            })
            [void]$ui.CategoryPillsPanel.Children.Add($rb)
        }

        if ($ui.CmbCatalogSource.Items.Count -eq 0) {
            foreach ($s in @('All', 'winget', 'direct', 'portable_zip', 'manual')) {
                [void]$ui.CmbCatalogSource.Items.Add($s)
            }
            $ui.CmbCatalogSource.SelectedIndex = 0
        }
        if ($ui.CmbCatalogInstaller.Items.Count -eq 0) {
            foreach ($t in @('All', 'exe', 'msi', 'msix', 'zip')) {
                [void]$ui.CmbCatalogInstaller.Items.Add($t)
            }
            $ui.CmbCatalogInstaller.SelectedIndex = 0
        }
    }

    $refreshInstalledGrid = {
        $q = Normalize-SMString -Value $ui.TxtInstalledSearch.Text
        $filterTag = 'All'
        if ($ui.CmbInstalledFilter.SelectedItem -and $ui.CmbInstalledFilter.SelectedItem.Tag) {
            $filterTag = [string]$ui.CmbInstalledFilter.SelectedItem.Tag
        }

        $app.InstalledRows.Clear()
        foreach ($ins in @($app.InstalledApps)) {
            if ($filterTag -eq 'Matched' -and $ins.MatchStatus -ne 'Matched') { continue }
            if ($filterTag -eq 'Ambiguous' -and $ins.MatchStatus -ne 'Ambiguous') { continue }
            if ($filterTag -eq 'Unmatched' -and $ins.MatchStatus -ne 'Unmatched') { continue }
            if ($filterTag -eq 'Critical' -and -not $ins.IsCriticalWindows) { continue }
            if (-not [string]::IsNullOrEmpty($q)) {
                $blob = Normalize-SMString "$($ins.Name) $($ins.Publisher) $($ins.WinGetId) $($ins.CatalogId)"
                if (-not $blob.Contains($q)) { continue }
            }
            $matchLabel = switch ($ins.MatchStatus) {
                'Matched'   { "Зіставлено ($($ins.MatchMethod))" }
                'Ambiguous' { 'Неоднозначно ⚠' }
                default     { 'Поза каталогом' }
            }
            $note = if ($ins.IsCriticalWindows) { "🛡 Захищено: $($ins.CriticalReason)" }
                    elseif ($ins.MatchStatus -eq 'Ambiguous') { $ins.AmbiguityReason }
                    else { $ins.InstallLocation }
            $app.InstalledRows.Add([PSCustomObject]@{
                IsSelected = $false
                Name       = $ins.Name
                Version    = $ins.Version
                Publisher  = $ins.Publisher
                Source     = $ins.Source
                MatchText  = $matchLabel
                WinGetId   = $ins.WinGetId
                NoteText   = $note
                Raw        = $ins
            })
        }
        $ui.TxtInstalledCount.Text = "Показано: $($app.InstalledRows.Count) / $(@($app.InstalledApps).Count)"
    }

    $refreshUpdatesGrid = {
        $filterTag = 'UpdateAvailable'
        if ($ui.CmbUpdatesFilter.SelectedItem -and $ui.CmbUpdatesFilter.SelectedItem.Tag) {
            $filterTag = [string]$ui.CmbUpdatesFilter.SelectedItem.Tag
        }
        $app.UpdateRows.Clear()
        foreach ($u in @($app.UpdateItems)) {
            if ($filterTag -ne 'All' -and $u.Status -ne $filterTag) { continue }
            $app.UpdateRows.Add([PSCustomObject]@{
                IsSelected       = ($u.Status -eq 'UpdateAvailable' -and $u.CanAutoUpdate)
                Name             = $u.Name
                InstalledVersion = $u.InstalledVersion
                AvailableVersion = $u.AvailableVersion
                Source           = $u.Source
                StatusText       = $u.StatusText
                Note             = $u.Note
                Raw              = $u
            })
        }
    }

    $refreshLogsGrid = {
        $op = if ($ui.CmbLogOperation.SelectedItem) { [string]$ui.CmbLogOperation.SelectedItem.Content } else { 'All' }
        $res = if ($ui.CmbLogResult.SelectedItem) { [string]$ui.CmbLogResult.SelectedItem.Content } else { 'All' }
        $search = if ($ui.TxtLogSearch.Text) { $ui.TxtLogSearch.Text } else { '' }
        $entries = Get-SMLogEntries -Operation $op -Result $res -Search $search -MaxEntries 500 -DataRoot $app.DataRoot
        $app.LogRows.Clear()
        foreach ($e in @($entries)) {
            $msg = @($e.errorMessage, $e.details) | Where-Object { -not [string]::IsNullOrWhiteSpace($_) }
            $app.LogRows.Add([PSCustomObject]@{
                timestamp      = $e.timestamp
                operation      = $e.operation
                appName        = $e.appName
                source         = $e.source
                result         = $e.result
                exitCode       = if ($null -ne $e.exitCode) { [string]$e.exitCode } else { '' }
                DisplayMessage = ($msg -join ' | ')
            })
        }
        $ui.TxtLogCount.Text = "$($app.LogRows.Count) записів"
        & $refreshHomeLogs
    }

    $refreshProfileDetails = {
        $sel = $ui.LstProfiles.SelectedItem
        $app.SelectedProfile = $sel
        $app.ProfileProgRows.Clear()
        if ($null -eq $sel) {
            $ui.TxtProfileDetailName.Text = 'Оберіть профіль'
            $ui.TxtProfileDetailDesc.Text = ''
            $ui.TxtProfileProgCount.Text = ''
            return
        }
        $ui.TxtProfileDetailName.Text = $sel.name
        $ui.TxtProfileDetailDesc.Text = $sel.description
        foreach ($progId in @($sel.programIds)) {
            $entry = Get-SMCatalogEntryById -Catalog $app.Catalog -Id $progId
            if ($entry) {
                $inst = @($app.InstalledApps | Where-Object { $_.MatchStatus -eq 'Matched' -and $_.CatalogId -eq $entry.id } | Select-Object -First 1)
                $app.ProfileProgRows.Add([PSCustomObject]@{
                    IsSelected      = $true
                    CatalogId       = $entry.id
                    Name            = $entry.name
                    Category        = $entry.category
                    WinGetId        = $entry.wingetId
                    InstalledStatus = if ($inst) { "Встановлено ($($inst.Version))" } else { 'Не встановлено' }
                    Entry           = $entry
                })
            } else {
                $app.ProfileProgRows.Add([PSCustomObject]@{
                    IsSelected      = $false
                    CatalogId       = $progId
                    Name            = "$progId (відсутня у каталозі)"
                    Category        = '—'
                    WinGetId        = ''
                    InstalledStatus = 'Потрібне джерело'
                    Entry           = $null
                })
            }
        }
        $ui.TxtProfileProgCount.Text = "Програм: $($app.ProfileProgRows.Count) | Режим: $($sel.defaultMode)"
    }

    $refreshProfilesList = {
        $app.Profiles = Load-SMProfiles -BundledProfilesDir $app.BundledProfilesDir -DataRoot $app.DataRoot
        $ui.LstProfiles.ItemsSource = $app.Profiles
        if (@($app.Profiles).Count -gt 0 -and $null -eq $ui.LstProfiles.SelectedItem) {
            $ui.LstProfiles.SelectedIndex = 0
        }
        & $refreshProfileDetails
    }

    $refreshBackupsGrid = {
        $app.BackupRows.Clear()
        foreach ($b in (Get-SMBackups -DataRoot $app.DataRoot)) {
            $app.BackupRows.Add($b)
        }
    }

    $loadSettingsIntoUi = {
        $ui.CmbSettingTheme.SelectedIndex = if ($app.Settings.theme -eq 'Light') { 1 } else { 0 }
        $ui.TxtSettingDownloadDir.Text = [string]$app.Settings.downloadDirectory
        $ui.TxtSettingPortableDir.Text = [string]$app.Settings.portableDirectory
        $ui.CmbSettingInstallMode.SelectedIndex = if ($app.Settings.defaultInstallMode -eq 'Interactive') { 1 } else { 0 }
        $ui.ChkSettingPreferWinGet.IsChecked = [bool]$app.Settings.preferWinGet
        $ui.ChkSettingSkipInstalled.IsChecked = [bool]$app.Settings.skipInstalledByDefault
        $ui.ChkSettingVerifyAuth.IsChecked = [bool]$app.Settings.verifyAuthenticode
        $ui.ChkSettingVerifySha.IsChecked = [bool]$app.Settings.verifySha256WhenProvided
        $ui.TxtSettingTrustedDomains.Text = (@($app.Settings.trustedDomains) -join [Environment]::NewLine)

        $ui.TxtGhOwner.Text = [string]$app.Settings.github.owner
        $ui.TxtGhRepo.Text = [string]$app.Settings.github.repo
        $ui.TxtGhBranch.Text = [string]$app.Settings.github.branch
        $ui.TxtGhProfilesPath.Text = [string]$app.Settings.github.profilesPath
        $ui.TxtGhSettingsPath.Text = if ($app.Settings.github.settingsSyncPath) { [string]$app.Settings.github.settingsSyncPath } else { 'config/user-settings.sync.json' }
        if ($app.Settings.ContainsKey('syncedAt') -and $app.Settings.syncedAt) {
            $fromHost = if ($app.Settings.ContainsKey('syncedFromHost')) { " ($($app.Settings.syncedFromHost))" } else { '' }
            $ui.TxtGhSettingsSyncStatus.Text = "Остання синхронізація: $($app.Settings.syncedAt)$fromHost"
        }
        $hasToken = Test-SMGitHubTokenStored -Target ([string]$app.Settings.github.credentialTarget) -DataRoot $app.DataRoot
        $ui.TxtGhTokenStatus.Text = if ($hasToken) { 'Статус: токен збережено (зашифровано DPAPI CurrentUser) ✓' } else { 'Статус: токен не збережено (публічні репозиторії доступні без токена).' }
        & $loadInterfaceEditor
    }

    # --- Прив'язка колекцій ---
    $ui.GridCatalog.ItemsSource = $app.CatalogRows
    $ui.GridInstalled.ItemsSource = $app.InstalledRows
    $ui.GridUpdates.ItemsSource = $app.UpdateRows
    $ui.GridDownloads.ItemsSource = $app.Downloads
    $ui.GridProfilePrograms.ItemsSource = $app.ProfileProgRows
    $ui.GridBackups.ItemsSource = $app.BackupRows
    $ui.GridGhProfiles.ItemsSource = $app.GhProfileRows
    $ui.GridLogs.ItemsSource = $app.LogRows

    # --- Навігація ---
    $switchView = {
        param([string]$ViewKey)
        $ui.ViewHome.Visibility = 'Collapsed'
        $ui.ViewCatalog.Visibility = 'Collapsed'
        $ui.ViewInstalled.Visibility = 'Collapsed'
        $ui.ViewUpdates.Visibility = 'Collapsed'
        $ui.ViewDownloads.Visibility = 'Collapsed'
        $ui.TabSettings.Visibility = 'Collapsed'

        switch ($ViewKey) {
            'Home' {
                $ui.ViewHome.Visibility = 'Visible'
                $ui.TxtPageTitle.Text = 'Головна панель'
                $ui.TxtPageSubtitle.Text = 'Стан програм, швидкі дії та відновлення після перевстановлення Windows'
                & $refreshRecoveryBanner
                & $refreshHomeLogs
            }
            'Catalog' {
                $ui.ViewCatalog.Visibility = 'Visible'
                $ui.TxtPageTitle.Text = 'Каталог програм'
                $ui.TxtPageSubtitle.Text = 'Вибір програм, фільтри та налаштування власних джерел'
                & $refreshCatalogGrid
            }
            'Installed' {
                $ui.ViewInstalled.Visibility = 'Visible'
                $ui.TxtPageTitle.Text = 'Встановлені програми'
                $ui.TxtPageSubtitle.Text = 'Виявлення з реєстру Windows, WinGet, AppX/MSIX і портативних маніфестів'
                & $refreshInstalledGrid
            }
            'Updates' {
                $ui.ViewUpdates.Visibility = 'Visible'
                $ui.TxtPageTitle.Text = 'Оновлення'
                $ui.TxtPageSubtitle.Text = 'Перевірка актуальних версій через WinGet і власні джерела'
                & $refreshUpdatesGrid
            }
            'Downloads' {
                $ui.ViewDownloads.Visibility = 'Visible'
                $ui.TxtPageTitle.Text = 'Завантаження'
                $ui.TxtPageSubtitle.Text = 'Черга завантажень із контролем цілісності (SHA-256 та Authenticode)'
            }
            'Settings' {
                $ui.TabSettings.Visibility = 'Visible'
                $ui.TxtPageTitle.Text = 'Налаштування'
                $ui.TxtPageSubtitle.Text = 'Теми, профілі, резервні копії, GitHub-синхронізація та журнал операцій'
                & $loadSettingsIntoUi
                & $refreshBackupsGrid
                & $refreshLogsGrid
            }
        }
    }

    $ui.NavHome.Add_Click({ & $switchView 'Home' })
    $ui.NavCatalog.Add_Click({ & $switchView 'Catalog' })
    $ui.NavInstalled.Add_Click({ & $switchView 'Installed' })
    $ui.NavUpdates.Add_Click({ & $switchView 'Updates' })
    $ui.NavDownloads.Add_Click({ & $switchView 'Downloads' })
    $ui.NavSettings.Add_Click({ & $switchView 'Settings' })

    $ui.BtnThemeToggle.Add_Click({
        $next = if ($app.Settings.theme -eq 'Dark') { 'Light' } else { 'Dark' }
        & $applyTheme $next
        & $refreshStatusBadges
        & $refreshCatalogGrid
        & $updateInspector
        & $loadInterfaceEditor
        [void](Save-SMSettings -Settings $app.Settings -DataRoot $app.DataRoot)
    })

    # --- Асинхронний таймер ---
    $timer = New-Object System.Windows.Threading.DispatcherTimer
    $timer.Interval = [TimeSpan]::FromMilliseconds(120)
    $timer.Add_Tick({
        Update-SMAsyncTasks -TaskManager $app.TaskManager
        $running = @($app.TaskManager.Tasks | Where-Object { -not $_.Disposed })
        if ($running.Count -gt 0) {
            $first = $running[0]
            $ui.GlobalProgressPanel.Visibility = 'Visible'
            $ui.TxtGlobalProgress.Text = "$($first.Name): $($first.State.Message)"
            if ($first.State.Progress -gt 0) {
                $ui.BarGlobalProgress.IsIndeterminate = $false
                $ui.BarGlobalProgress.Value = [Math]::Min(100, [double]$first.State.Progress)
            } else {
                $ui.BarGlobalProgress.IsIndeterminate = $true
            }
        } else {
            $ui.GlobalProgressPanel.Visibility = 'Collapsed'
        }
        & $refreshKpis
    })
    $timer.Start()

    $ui.BtnCancelGlobalTask.Add_Click({
        foreach ($t in @($app.TaskManager.Tasks.ToArray())) {
            Stop-SMAsyncTask -Task $t
        }
    })

    # --- Операція 1: Сканування встановлених програм ---
    $startInstalledScan = {
        if (Test-SMTaskGroupRunning -TaskManager $app.TaskManager -Group 'scan') {
            & $showNotify 'Сканування вже виконується.' 'Warning'
            return
        }
        $incSys = ($ui.ChkShowSystemComponents.IsChecked -eq $true)
        $incAppx = ($ui.ChkIncludeAppx.IsChecked -eq $true)
        $portableDir = Expand-SMPath $app.Settings.portableDirectory

        $null = Start-SMAsyncTask -TaskManager $app.TaskManager -Name 'Сканування програм' -Group 'scan' -AppRoot $app.AppRoot -Arguments @{
            Catalog                 = $app.Catalog
            PortableRoot            = $portableDir
            IncludeSystemComponents = $incSys
            IncludeAppx             = $incAppx
            DataRoot                = $app.DataRoot
        } -ScriptBlock {
            param($State, $ArgsMap)
            $State.Message = 'Читання реєстру, WinGet і портативних програм...'
            $res = Get-SMAllInstalledApps -Catalog $ArgsMap.Catalog -PortableRoot $ArgsMap.PortableRoot -IncludeSystemComponents:$ArgsMap.IncludeSystemComponents -IncludeAppx:$ArgsMap.IncludeAppx -CancelState $State
            [void](Write-SMLog -Operation 'Detection' -AppName 'System' -Source 'Registry+WinGet' -Result 'Success' -Details "Виявлено програм: $(@($res.Apps).Count)" -DataRoot $ArgsMap.DataRoot)
            return $res
        } -OnComplete {
            param($State)
            if ($State.Status -eq 'Cancelled') {
                & $showNotify 'Сканування скасовано.' 'Warning'
                return
            }
            $res = $State.Result
            $app.InstalledApps = @($res.Apps)
            $app.WinGetAvailable = [bool]$res.WinGetAvailable
            & $refreshStatusBadges
            & $refreshInstalledGrid
            & $refreshCatalogGrid
            & $refreshProfileDetails
            & $refreshKpis
            $matched = @($app.InstalledApps | Where-Object { $_.MatchStatus -eq 'Matched' }).Count
            $amb = @($app.InstalledApps | Where-Object { $_.MatchStatus -eq 'Ambiguous' }).Count
            $warnSuffix = if (@($res.Warnings).Count -gt 0) { " Попередження: $($res.Warnings -join '; ')" } else { '' }
            & $showNotify "Виявлено $(@($app.InstalledApps).Count) програм (зіставлено: $matched, неоднозначних: $amb).$warnSuffix" 'Success'
        } -OnError {
            param($State)
            [void](Write-SMLog -Operation 'Detection' -AppName 'System' -Result 'Error' -ErrorMessage $State.Error -DataRoot $app.DataRoot)
            & $showNotify "Помилка сканування: $($State.Error)" 'Error'
        }
    }

    # --- Операція 2: Перевірка оновлень ---
    $startUpdateCheck = {
        if (Test-SMTaskGroupRunning -TaskManager $app.TaskManager -Group 'updates') {
            & $showNotify 'Перевірка оновлень вже виконується.' 'Warning'
            return
        }
        $tok = ''
        try {
            $t = Get-SMGitHubToken -Target ([string]$app.Settings.github.credentialTarget) -DataRoot $app.DataRoot
            if ($t) { $tok = $t }
        } catch { }

        $null = Start-SMAsyncTask -TaskManager $app.TaskManager -Name 'Перевірка оновлень' -Group 'updates' -AppRoot $app.AppRoot -Arguments @{
            Catalog       = $app.Catalog
            InstalledApps = $app.InstalledApps
            Token         = $tok
            DataRoot      = $app.DataRoot
        } -ScriptBlock {
            param($State, $ArgsMap)
            $State.Message = 'Опитування WinGet та налаштованих джерел оновлень...'
            $installed = @($ArgsMap.InstalledApps)
            if ($installed.Count -eq 0) {
                $scan = Get-SMAllInstalledApps -Catalog $ArgsMap.Catalog -CancelState $State
                $installed = @($scan.Apps)
            }
            $up = Invoke-SMCheckUpdates -Catalog $ArgsMap.Catalog -InstalledApps $installed -GitHubToken $ArgsMap.Token -CancelState $State
            [void](Write-SMLog -Operation 'UpdateCheck' -AppName 'System' -Source 'WinGet+Custom' -Result 'Success' -Details "Доступно: $($up.AvailableCount), Оновлено: $($up.UpToDateCount), Недоступно перевірити: $($up.UnknownCount)" -DataRoot $ArgsMap.DataRoot)
            return [PSCustomObject]@{ Installed = $installed; Updates = $up }
        } -OnComplete {
            param($State)
            if ($State.Status -eq 'Cancelled') { return }
            $app.InstalledApps = @($State.Result.Installed)
            $up = $State.Result.Updates
            $app.UpdateItems = @($up.Items)
            $ui.KpiUpdatesCount.Text = [string]$up.AvailableCount
            $ui.KpiUpdatesInfo.Text = "Неможливо перевірити: $($up.UnknownCount)"
            $ui.KpiUpdatesAvailable.Text = [string]$up.AvailableCount
            $ui.KpiUpdatesUpToDate.Text = [string]$up.UpToDateCount
            $ui.KpiUpdatesUnknown.Text = [string]$up.UnknownCount
            $ui.KpiUpdatesCheckedAt.Text = $up.CheckedAt
            $ui.TxtUpdatesSummary.Text = "Перевірено: $($up.CheckedAt) | Доступно оновлень: $($up.AvailableCount) | Оновлено: $($up.UpToDateCount) | Перевірка недоступна: $($up.UnknownCount)"
            if ($up.AvailableCount -gt 0) {
                $ui.TxtUpdatesBadgeNav.Text = [string]$up.AvailableCount
                $ui.BadgeUpdatesNav.Visibility = 'Visible'
            } else {
                $ui.BadgeUpdatesNav.Visibility = 'Collapsed'
            }
            & $refreshUpdatesGrid
            & $refreshInstalledGrid
            & $refreshCatalogGrid
            & $refreshKpis
            $warnText = if (@($up.Warnings).Count -gt 0) { " ($($up.Warnings -join '; '))" } else { '' }
            & $showNotify "Перевірка завершена: доступно оновлень — $($up.AvailableCount), неможливо перевірити — $($up.UnknownCount).$warnText" 'Success'
        } -OnError {
            param($State)
            & $showNotify "Помилка перевірки оновлень: $($State.Error)" 'Error'
        }
    }

    # --- Операція 3: Побудова плану та підтвердження встановлення / відновлення ---
    $openInstallPlanModal = {
        param(
            [object[]]$Programs,
            [string]$Mode = 'Silent',
            [bool]$SkipInstalled = $true,
            [string]$Title = 'Підтвердження встановлення',
            [string]$ProfileId = '',
            [string]$ProfileName = '',
            [object]$ExistingRecoverySession = $null
        )
        if (@($Programs).Count -eq 0) {
            & $showNotify 'Не вибрано жодної програми для встановлення.' 'Warning'
            return
        }
        $plan = New-SMInstallPlan -Programs $Programs -InstalledApps $app.InstalledApps -RequestedMode $Mode -SkipInstalled $SkipInstalled -PreferWinGet ([bool]$app.Settings.preferWinGet) -WinGetAvailable $app.WinGetAvailable -TrustedDomains @($app.Settings.trustedDomains)

        $elems = New-Object System.Collections.Generic.List[System.Windows.UIElement]
        $installCount = @($plan | Where-Object { $_.Action -eq 'Install' }).Count
        $skipCount = @($plan | Where-Object { $_.Action -eq 'SkipInstalled' }).Count
        $manualCount = @($plan | Where-Object { $_.Action -eq 'ManualWebsite' }).Count
        $blockedCount = @($plan | Where-Object { $_.Action -in @('BlockedUntrusted', 'Unavailable', 'MissingSource') }).Count

        $elems.Add((& $makeText "Буде встановлено: $installCount | Пропущено (вже встановлені): $skipCount | Лише вручну: $manualCount | Недоступно/заблоковано: $blockedCount" 13 'TextSecondary' 'SemiBold' 10))
        $elems.Add((& $makeText "Увага: програми запускатимуться послідовно. Перед стартом перевірте джерела, режими (Silent/Interactive) та примітки нижче." 12 'TextMuted' 'Normal' 10))

        foreach ($item in @($plan)) {
            $card = New-Object System.Windows.Controls.Border
            $card.Background = $window.FindResource('BgElevated')
            $card.BorderBrush = switch ($item.Action) {
                'Install'          { $window.FindResource('AccentBrush') }
                'SkipInstalled'    { $window.FindResource('SuccessBrush') }
                'ManualWebsite'    { $window.FindResource('WarningBrush') }
                default            { $window.FindResource('DangerBrush') }
            }
            $card.BorderThickness = New-Object System.Windows.Thickness(3, 0, 0, 0)
            $card.CornerRadius = New-Object System.Windows.CornerRadius(6)
            $card.Padding = New-Object System.Windows.Thickness(10, 7, 10, 7)
            $card.Margin = New-Object System.Windows.Thickness(0, 0, 0, 6)

            $sp = New-Object System.Windows.Controls.StackPanel
            $actionLabel = switch ($item.Action) {
                'Install'          { "Встановити [$($item.Mode)]" }
                'SkipInstalled'    { 'Пропустити (вже встановлено)' }
                'ManualWebsite'    { 'Ручне завантаження' }
                'BlockedUntrusted' { 'Заблоковано політикою безпеки' }
                default            { 'Недоступно' }
            }
            $admTxt = if ($item.RequiresAdmin) { ' • Адмін' } else { '' }
            $sp.Children.Add((& $makeText "$($item.Name) — $actionLabel$admTxt" 12.5 'TextPrimary' 'SemiBold' 2)) | Out-Null
            if ($item.SourceText) {
                $sp.Children.Add((& $makeText "Джерело: $($item.SourceText)$(if ($item.Arguments) { " | Аргументи: $($item.Arguments)" })" 11.5 'TextSecondary' 'Normal' 1)) | Out-Null
            }
            if ($item.Reason) {
                $sp.Children.Add((& $makeText $item.Reason 11 'TextMuted' 'Normal' 0)) | Out-Null
            }
            $card.Child = $sp
            $elems.Add($card)
        }

        $confirmLabel = if ($installCount -gt 0) { "Почати встановлення ($installCount)" } else { 'Закрити' }
        $modalCtx = @{
            InstallCount            = $installCount
            Plan                    = $plan
            Programs                = @($Programs)
            Mode                    = $Mode
            ProfileId               = $ProfileId
            ProfileName             = $ProfileName
            ExistingRecoverySession = $ExistingRecoverySession
        }
        & $showModal -Title $Title -Elements $elems.ToArray() -ConfirmText $confirmLabel -CancelText 'Скасувати' -Context $modalCtx -OnConfirm {
            param($Ctx)
            if ([int]$Ctx.InstallCount -eq 0) { return }
            if (Test-SMTaskGroupRunning -TaskManager $app.TaskManager -Group 'install') {
                & $showNotify 'Інша операція встановлення вже виконується.' 'Warning'
                return
            }

            $session = $Ctx.ExistingRecoverySession
            if (-not $session -and -not [string]::IsNullOrWhiteSpace([string]$Ctx.ProfileId)) {
                $session = New-SMRecoverySession -ProfileId $Ctx.ProfileId -ProfileName $Ctx.ProfileName -PlanItems $Ctx.Plan -Mode $Ctx.Mode -DataRoot $app.DataRoot
            }

            $toRun = @($Ctx.Plan | Where-Object { $_.Action -eq 'Install' })
            $catalogMap = @{}
            foreach ($p in @($Ctx.Programs)) {
                if ($null -ne $p -and -not [string]::IsNullOrWhiteSpace([string]$p.id)) {
                    $catalogMap[([string]$p.id).ToLowerInvariant()] = $p
                }
            }

            $null = Start-SMAsyncTask -TaskManager $app.TaskManager -Name 'Встановлення програм' -Group 'install' -AppRoot $app.AppRoot -Arguments @{
                PlanItems       = $toRun
                CatalogMap      = $catalogMap
                PreferWinGet    = [bool]$app.Settings.preferWinGet
                DownloadDir     = (Expand-SMPath $app.Settings.downloadDirectory)
                PortableDir     = (Expand-SMPath $app.Settings.portableDirectory)
                TrustedDomains  = @($app.Settings.trustedDomains)
                VerifyAuth      = [bool]$app.Settings.verifyAuthenticode
                VerifySha       = [bool]$app.Settings.verifySha256WhenProvided
                DataRoot        = $app.DataRoot
                RecoverySession = $session
            } -ScriptBlock {
                param($State, $ArgsMap)
                $report = New-Object System.Collections.Generic.List[object]
                $items = @($ArgsMap.PlanItems)
                $total = $items.Count
                $idx = 0

                foreach ($pi in $items) {
                    if ($State.CancelRequested) { break }
                    $idx++
                    $State.Progress = (($idx - 1) * 100.0 / [Math]::Max(1, $total))
                    $State.Message = "($idx/$total) $($pi.Name)..."
                    $progObj = $ArgsMap.CatalogMap[([string]$pi.CatalogId).ToLowerInvariant()]
                    if ($null -eq $progObj) {
                        $report.Add([PSCustomObject]@{
                            Name     = $pi.Name
                            Success  = $false
                            ExitCode = -1
                            Message  = 'Програму не знайдено у переданому плані встановлення.'
                        })
                        continue
                    }

                    if ($ArgsMap.RecoverySession) {
                        Update-SMRecoveryItemStatus -Session $ArgsMap.RecoverySession -CatalogId $pi.CatalogId -Status 'InProgress' -Message 'Встановлення...' -DataRoot $ArgsMap.DataRoot
                    }

                    $res = Invoke-SMAppInstall -Program $progObj -Mode $pi.Mode -PreferWinGet $ArgsMap.PreferWinGet -DownloadDirectory $ArgsMap.DownloadDir -PortableDirectory $ArgsMap.PortableDir -TrustedDomains $ArgsMap.TrustedDomains -VerifyAuthenticode $ArgsMap.VerifyAuth -VerifySha256WhenProvided $ArgsMap.VerifySha -UserConfirmed $true -CancelState $State -DataRoot $ArgsMap.DataRoot

                    if ($ArgsMap.RecoverySession) {
                        $recStatus = if ($State.CancelRequested) { 'Pending' } elseif ($res.Success) { 'Success' } else { 'Failed' }
                        Update-SMRecoveryItemStatus -Session $ArgsMap.RecoverySession -CatalogId $pi.CatalogId -Status $recStatus -ExitCode $res.ExitCode -Message $res.Message -DataRoot $ArgsMap.DataRoot
                    }

                    $report.Add([PSCustomObject]@{
                        Name     = $pi.Name
                        Success  = $res.Success
                        ExitCode = $res.ExitCode
                        Message  = $res.Message
                    })
                }
                $State.Progress = 100
                return $report.ToArray()
            } -OnComplete {
                param($State)
                & $refreshRecoveryBanner
                & $refreshLogsGrid
                $rep = @($State.Result)
                $okCount = @($rep | Where-Object { $_.Success }).Count
                $failCount = @($rep | Where-Object { -not $_.Success }).Count

                $repElems = New-Object System.Collections.Generic.List[System.Windows.UIElement]
                $repElems.Add((& $makeText "Успішно: $okCount | З помилкою: $failCount$(if ($State.Status -eq 'Cancelled') { ' (перервано — можна продовжити пізніше)' })" 13 'TextSecondary' 'SemiBold' 10))
                foreach ($r in $rep) {
                    $col = if ($r.Success) { 'SuccessBrush' } else { 'DangerBrush' }
                    $icon = if ($r.Success) { '✓' } else { '✗' }
                    $repElems.Add((& $makeText "$icon $($r.Name) — Код: $($r.ExitCode) — $($r.Message)" 12 $col 'Normal' 5))
                }
                & $showModal -Title 'Звіт про встановлення' -Elements $repElems.ToArray() -ConfirmText 'OK' -HideCancel
                & $showNotify "Встановлення завершено: успішно $okCount, помилок $failCount." $(if ($failCount -eq 0) { 'Success' } else { 'Warning' })
            } -OnError {
                param($State)
                & $refreshRecoveryBanner
                & $showNotify "Помилка пакетного встановлення: $($State.Error)" 'Error'
            }
        }
    }

    # --- Операція 4: Завантаження файлу в чергу ---
    $enqueueDownload = {
        param(
            [string]$Name,
            [string]$Url,
            [string]$CatalogId = '',
            [string]$ExpectedSha256 = '',
            [string]$ExpectedPublisher = ''
        )
        if (-not (Test-SMUrlValid -Url $Url)) {
            & $showNotify "Некоректний URL: $Url" 'Error'
            return
        }
        $trust = Test-SMUrlTrusted -Url $Url -TrustedDomains @($app.Settings.trustedDomains) -RequireHttps
        $startNow = {
            param([bool]$AllowUntrustedFlag, [hashtable]$DlInfo)
            $dlDir = Expand-SMPath $app.Settings.downloadDirectory
            if (-not (Test-Path -LiteralPath $dlDir)) {
                New-Item -ItemType Directory -Path $dlDir -Force | Out-Null
            }
            $uri = [System.Uri]$DlInfo.Url
            $leaf = [System.IO.Path]::GetFileName($uri.AbsolutePath)
            if ([string]::IsNullOrWhiteSpace($leaf)) { $leaf = "$(Get-SMSafeFileName $DlInfo.Name).bin" }
            $destPath = Join-Path $dlDir (Get-SMSafeFileName $leaf)

            $row = [PSCustomObject]@{
                Id                = [guid]::NewGuid().ToString('N')
                Name              = $DlInfo.Name
                Url               = $DlInfo.Url
                DestinationPath   = $destPath
                CatalogId         = $DlInfo.CatalogId
                ExpectedSha256    = $DlInfo.ExpectedSha256
                ExpectedPublisher = $DlInfo.ExpectedPublisher
                Status            = 'Downloading'
                StatusText        = 'Завантаження...'
                ProgressText      = '0%'
                SpeedText         = '—'
                SizeText          = '—'
                EtaText           = '—'
                VerificationText  = 'Очікування...'
                AllowUntrusted    = $AllowUntrustedFlag
            }
            $app.Downloads.Add($row)
            & $refreshKpis

            $task = Start-SMAsyncTask -TaskManager $app.TaskManager -Name "Завантаження: $($DlInfo.Name)" -Group "dl_$($row.Id)" -AppRoot $app.AppRoot -Arguments @{
                Row            = $row
                TrustedDomains = @($app.Settings.trustedDomains)
                VerifyAuth     = [bool]$app.Settings.verifyAuthenticode
                VerifySha      = [bool]$app.Settings.verifySha256WhenProvided
                TimeoutSec     = [int]$app.Settings.downloadTimeoutSeconds
                DataRoot       = $app.DataRoot
            } -ScriptBlock {
                param($State, $ArgsMap)
                $r = $ArgsMap.Row
                $res = Invoke-SMFileDownload -Url $r.Url -DestinationPath $r.DestinationPath -Name $r.Name -ExpectedSha256 $r.ExpectedSha256 -ExpectedPublisher $r.ExpectedPublisher -TrustedDomains $ArgsMap.TrustedDomains -AllowUntrusted $r.AllowUntrusted -VerifyAuthenticode $ArgsMap.VerifyAuth -VerifySha256WhenProvided $ArgsMap.VerifySha -TimeoutSeconds $ArgsMap.TimeoutSec -CancelState $State -DataRoot $ArgsMap.DataRoot -OnProgress {
                    param($p)
                    $State.Progress = $p.Percent
                    $State.Message = "$([Math]::Round($p.Percent, 0))% ($(Format-SMSpeed $p.SpeedBps))"
                    $State.Events.Enqueue([PSCustomObject]@{
                        RowId = $r.Id
                        Pct   = $p.Percent
                        Down  = $p.Downloaded
                        Total = $p.Total
                        Speed = $p.SpeedBps
                        Eta   = $p.EtaSeconds
                    })
                }
                return $res
            } -OnProgress {
                param($State, $Evt)
                if ($null -eq $Evt) { return }
                $r = $State.Context.Row
                if ($null -eq $r) { return }
                $r.ProgressText = ('{0:N0}%' -f $Evt.Pct)
                $r.SpeedText = Format-SMSpeed -BytesPerSecond $Evt.Speed
                $r.SizeText = if ($Evt.Total -gt 0) { "$(Format-SMBytes $Evt.Down) / $(Format-SMBytes $Evt.Total)" } else { Format-SMBytes $Evt.Down }
                $r.EtaText = Format-SMDuration -Seconds $Evt.Eta
                $ui.GridDownloads.Items.Refresh()
            } -OnComplete {
                param($State)
                $r = $State.Context.Row
                if ($null -eq $r) { return }
                $res = $State.Result
                if ($res.Cancelled) {
                    $r.Status = 'Cancelled'
                    $r.StatusText = 'Скасовано'
                    $r.VerificationText = 'Перервано'
                } elseif ($res.Success) {
                    $r.Status = 'Completed'
                    $r.StatusText = 'Завершено ✓'
                    $r.ProgressText = '100%'
                    $r.SpeedText = '—'
                    $r.EtaText = '00:00'
                    $r.SizeText = Format-SMBytes -Bytes $res.TotalBytes
                    $r.VerificationText = if ($res.Verification) { $res.Verification.Message } else { 'ОК' }
                } else {
                    $r.Status = 'Failed'
                    $r.StatusText = 'Помилка'
                    $r.SpeedText = '—'
                    $r.EtaText = '—'
                    $r.VerificationText = $res.ErrorMessage
                }
                $ui.GridDownloads.Items.Refresh()
                & $refreshLogsGrid
            } -OnError {
                param($State)
                $r = $State.Context.Row
                if ($null -eq $r) { return }
                $r.Status = 'Failed'
                $r.StatusText = 'Помилка'
                $r.VerificationText = $State.Error
                $ui.GridDownloads.Items.Refresh()
            }
            $app.ActiveDownloadTasks[$row.Id] = $task
        }

        $dlInfo = @{
            Name              = $Name
            Url               = $Url
            CatalogId         = $CatalogId
            ExpectedSha256    = $ExpectedSha256
            ExpectedPublisher = $ExpectedPublisher
        }
        if (-not $trust.Trusted) {
            & $showModal -Title 'Неперевірене джерело завантаження' -Elements @(
                (& $makeText "Домен не входить до списку довірених:" 13 'WarningBrush' 'SemiBold' 4),
                (& $makeText $trust.Reason 12.5 'TextPrimary' 'Normal' 8),
                (& $makeText "URL: $Url" 11.5 'TextSecondary' 'Normal' 8),
                (& $makeText "Ви впевнені, що довіряєте цьому посиланню? Завантажений файл НЕ буде запущено автоматично." 12 'TextMuted' 'Normal' 0)
            ) -ConfirmText 'Дозволити завантаження' -Context @{ DlInfo = $dlInfo; StartFn = $startNow } -OnConfirm {
                param($Ctx)
                & $Ctx.StartFn $true $Ctx.DlInfo
            }
        } else {
            & $startNow $false $dlInfo
        }
    }

    # --- Прив'язка кнопок Header та Home ---
    $ui.BtnHeaderRefresh.Add_Click({ & $startInstalledScan })
    $ui.BtnQuickScan.Add_Click({ & $startInstalledScan })
    $ui.BtnQuickCheckUpdates.Add_Click({ & $startUpdateCheck })
    $ui.BtnQuickOpenCatalog.Add_Click({ $ui.NavCatalog.IsChecked = $true; & $switchView 'Catalog' })
    $ui.BtnQuickOpenDownloads.Add_Click({
        $dlDir = Expand-SMPath $app.Settings.downloadDirectory
        if (-not (Test-Path -LiteralPath $dlDir)) { New-Item -ItemType Directory -Path $dlDir -Force | Out-Null }
        [void](Open-SMContainingFolder -Path $dlDir)
    })
    $ui.BtnHomeOpenLog.Add_Click({
        $ui.NavSettings.IsChecked = $true
        $ui.TabSettings.SelectedItem = $ui.TabItemLogs
        & $switchView 'Settings'
    })
    $ui.BtnQuickRestore.Add_Click({
        $ui.NavSettings.IsChecked = $true
        $ui.TabSettings.SelectedItem = $ui.TabItemProfiles
        & $switchView 'Settings'
    })

    $ui.BtnResumeRecovery.Add_Click({
        $rec = Get-SMRecoverySession -DataRoot $app.DataRoot
        if (-not $rec) { & $refreshRecoveryBanner; return }
        $pendingIds = @($rec.items | Where-Object { $_.status -in @('Pending', 'InProgress') } | ForEach-Object { $_.catalogId })
        $progs = @($pendingIds | ForEach-Object { Get-SMCatalogEntryById -Catalog $app.Catalog -Id $_ } | Where-Object { $null -ne $_ })
        & $openInstallPlanModal -Programs $progs -Mode $rec.mode -SkipInstalled $false -Title "Продовження відновлення: $($rec.profileName)" -ProfileId $rec.profileId -ProfileName $rec.profileName -ExistingRecoverySession $rec
    })
    $ui.BtnDiscardRecovery.Add_Click({
        Clear-SMRecoverySession -DataRoot $app.DataRoot
        & $refreshRecoveryBanner
        & $showNotify 'Сеанс відновлення скинуто.' 'Info'
    })

    # --- Прив'язка Catalog ---
    $ui.TxtCatalogSearch.Add_TextChanged({ & $refreshCatalogGrid })
    $ui.CmbCatalogCategory.Add_SelectionChanged({
        $curCat = if ($ui.CmbCatalogCategory.SelectedItem -and $ui.CmbCatalogCategory.SelectedItem.Tag) { [string]$ui.CmbCatalogCategory.SelectedItem.Tag } else { 'All' }
        $app.SelectedCategoryId = $curCat
        foreach ($child in $ui.CategoryPillsPanel.Children) {
            $child.IsChecked = ([string]$child.Tag -eq $curCat)
        }
        & $refreshCatalogGrid
    })

    # --- Управління категоріями каталогу (додавання, перейменування, приховування, порядок, видалення) ---
    $renderCategoryEditor = {
        param([System.Windows.Controls.StackPanel]$Container)
        $Container.Children.Clear()
        $items = @($app.CatEditItems | Where-Object { -not $_.deleted })
        for ($i = 0; $i -lt $items.Count; $i++) {
            $it = $items[$i]
            $row = New-Object System.Windows.Controls.Border
            $row.Background = $window.FindResource('BgCardSub')
            $row.BorderBrush = $window.FindResource('BorderSubtle')
            $row.BorderThickness = New-Object System.Windows.Thickness(1)
            $row.CornerRadius = New-Object System.Windows.CornerRadius(10)
            $row.Padding = New-Object System.Windows.Thickness(10, 6, 10, 6)
            $row.Margin = New-Object System.Windows.Thickness(0, 0, 0, 6)

            $g = New-Object System.Windows.Controls.Grid
            $c0 = New-Object System.Windows.Controls.ColumnDefinition; $c0.Width = [System.Windows.GridLength]::Auto
            $c1 = New-Object System.Windows.Controls.ColumnDefinition; $c1.Width = New-Object System.Windows.GridLength(1, [System.Windows.GridUnitType]::Star)
            $c2 = New-Object System.Windows.Controls.ColumnDefinition; $c2.Width = [System.Windows.GridLength]::Auto
            [void]$g.ColumnDefinitions.Add($c0); [void]$g.ColumnDefinitions.Add($c1); [void]$g.ColumnDefinitions.Add($c2)

            $chk = New-Object System.Windows.Controls.CheckBox
            $chk.IsChecked = [bool]$it.visible
            $chk.Margin = New-Object System.Windows.Thickness(0, 0, 8, 0)
            $chk.ToolTip = 'Показувати кнопку категорії вгорі каталогу'
            $chk.Tag = $it.id
            $chk.Add_Click({
                param($s, $ev)
                $cid = [string]$s.Tag
                foreach ($x in @($app.CatEditItems)) {
                    if ($x.id -eq $cid) { $x.visible = ($s.IsChecked -eq $true); break }
                }
            })
            [System.Windows.Controls.Grid]::SetColumn($chk, 0)
            [void]$g.Children.Add($chk)

            $tb = New-Object System.Windows.Controls.TextBox
            $tb.Text = [string]$it.label
            $tb.Style = $window.FindResource('InputBox')
            $tb.Margin = New-Object System.Windows.Thickness(0, 0, 8, 0)
            $tb.ToolTip = "Код категорії: $($it.id)"
            $tb.Tag = $it.id
            $tb.Add_TextChanged({
                param($s, $ev)
                $cid = [string]$s.Tag
                foreach ($x in @($app.CatEditItems)) {
                    if ($x.id -eq $cid) { $x.label = $s.Text; break }
                }
            })
            [System.Windows.Controls.Grid]::SetColumn($tb, 1)
            [void]$g.Children.Add($tb)

            $btns = New-Object System.Windows.Controls.StackPanel
            $btns.Orientation = 'Horizontal'
            $bUp = New-Object System.Windows.Controls.Button
            $bUp.Content = '▲'; $bUp.Style = $window.FindResource('BtnSecondary')
            $bUp.Padding = New-Object System.Windows.Thickness(8, 3, 8, 3); $bUp.FontSize = 10
            $bUp.Margin = New-Object System.Windows.Thickness(0, 0, 4, 0)
            $bUp.IsEnabled = ($i -gt 0)
            $bUp.Tag = @{ Id = $it.id; Delta = -1; Container = $Container; RenderFn = $renderCategoryEditor }
            $bUp.Add_Click({
                param($s, $ev)
                $m = $s.Tag
                $act = @($app.CatEditItems | Where-Object { -not $_.deleted })
                $idx = -1
                for ($k = 0; $k -lt $act.Count; $k++) { if ($act[$k].id -eq $m.Id) { $idx = $k; break } }
                $tgt = $idx + [int]$m.Delta
                if ($idx -ge 0 -and $tgt -ge 0 -and $tgt -lt $act.Count) {
                    $tmp = $act[$idx]; $act[$idx] = $act[$tgt]; $act[$tgt] = $tmp
                    for ($k = 0; $k -lt $act.Count; $k++) { $act[$k].order = $k }
                    $delItems = @($app.CatEditItems | Where-Object { $_.deleted })
                    $app.CatEditItems = @($act) + @($delItems)
                    & $m.RenderFn $m.Container
                }
            })

            $bDn = New-Object System.Windows.Controls.Button
            $bDn.Content = '▼'; $bDn.Style = $window.FindResource('BtnSecondary')
            $bDn.Padding = New-Object System.Windows.Thickness(8, 3, 8, 3); $bDn.FontSize = 10
            $bDn.Margin = New-Object System.Windows.Thickness(0, 0, 4, 0)
            $bDn.IsEnabled = ($i -lt ($items.Count - 1))
            $bDn.Tag = @{ Id = $it.id; Delta = 1; Container = $Container; RenderFn = $renderCategoryEditor }
            $bDn.Add_Click({
                param($s, $ev)
                $m = $s.Tag
                $act = @($app.CatEditItems | Where-Object { -not $_.deleted })
                $idx = -1
                for ($k = 0; $k -lt $act.Count; $k++) { if ($act[$k].id -eq $m.Id) { $idx = $k; break } }
                $tgt = $idx + [int]$m.Delta
                if ($idx -ge 0 -and $tgt -ge 0 -and $tgt -lt $act.Count) {
                    $tmp = $act[$idx]; $act[$idx] = $act[$tgt]; $act[$tgt] = $tmp
                    for ($k = 0; $k -lt $act.Count; $k++) { $act[$k].order = $k }
                    $delItems = @($app.CatEditItems | Where-Object { $_.deleted })
                    $app.CatEditItems = @($act) + @($delItems)
                    & $m.RenderFn $m.Container
                }
            })

            $bDel = New-Object System.Windows.Controls.Button
            $bDel.Content = '✕'; $bDel.Style = $window.FindResource('BtnDanger')
            $bDel.Padding = New-Object System.Windows.Thickness(8, 3, 8, 3); $bDel.FontSize = 10
            $bDel.ToolTip = 'Видалити категорію'
            $bDel.Tag = @{ Id = $it.id; Container = $Container; RenderFn = $renderCategoryEditor }
            $bDel.Add_Click({
                param($s, $ev)
                $m = $s.Tag
                foreach ($x in @($app.CatEditItems)) {
                    if ($x.id -eq $m.Id) { $x.deleted = $true; $x.visible = $false; break }
                }
                & $m.RenderFn $m.Container
            })

            [void]$btns.Children.Add($bUp)
            [void]$btns.Children.Add($bDn)
            [void]$btns.Children.Add($bDel)
            [System.Windows.Controls.Grid]::SetColumn($btns, 2)
            [void]$g.Children.Add($btns)

            $row.Child = $g
            [void]$Container.Children.Add($row)
        }
    }

    $ui.BtnCatalogManageCategories.Add_Click({
        $allCats = @(Normalize-SMCatalogCategories -SavedCategories $app.Settings.catalogCategories -Catalog $app.Catalog)
        $app.CatEditItems = @($allCats | ForEach-Object {
            [PSCustomObject]@{ id = $_.id; label = $_.label; visible = [bool]$_.visible; order = [int]$_.order; deleted = [bool]$_.deleted }
        })

        $addGrid = New-Object System.Windows.Controls.Grid
        $ac0 = New-Object System.Windows.Controls.ColumnDefinition; $ac0.Width = New-Object System.Windows.GridLength(1, [System.Windows.GridUnitType]::Star)
        $ac1 = New-Object System.Windows.Controls.ColumnDefinition; $ac1.Width = [System.Windows.GridLength]::Auto
        [void]$addGrid.ColumnDefinitions.Add($ac0); [void]$addGrid.ColumnDefinitions.Add($ac1)
        $addGrid.Margin = New-Object System.Windows.Thickness(0, 0, 0, 10)

        $tbNewCat = New-Object System.Windows.Controls.TextBox
        $tbNewCat.Style = $window.FindResource('InputBox')
        $tbNewCat.Margin = New-Object System.Windows.Thickness(0, 0, 8, 0)
        $tbNewCat.ToolTip = 'Назва нової категорії'
        [System.Windows.Controls.Grid]::SetColumn($tbNewCat, 0)
        [void]$addGrid.Children.Add($tbNewCat)

        $listPanel = New-Object System.Windows.Controls.StackPanel
        $btnAddCat = New-Object System.Windows.Controls.Button
        $btnAddCat.Content = '+ Додати'
        $btnAddCat.Style = $window.FindResource('BtnPrimary')
        $btnAddCat.Tag = @{ Tb = $tbNewCat; Panel = $listPanel; RenderFn = $renderCategoryEditor }
        $btnAddCat.Add_Click({
            param($s, $ev)
            $m = $s.Tag
            $nm = $m.Tb.Text.Trim()
            if ([string]::IsNullOrWhiteSpace($nm)) { return }
            $existing = @($app.CatEditItems | Where-Object { ([string]$_.id).ToLowerInvariant() -eq $nm.ToLowerInvariant() } | Select-Object -First 1)
            if ($existing) {
                $existing.deleted = $false
                $existing.visible = $true
                $existing.label = $nm
            } else {
                $maxOrd = if (@($app.CatEditItems).Count -gt 0) { [int](($app.CatEditItems | Measure-Object -Property order -Maximum).Maximum) + 1 } else { 0 }
                $app.CatEditItems = @($app.CatEditItems) + @([PSCustomObject]@{ id = $nm; label = $nm; visible = $true; order = $maxOrd; deleted = $false })
            }
            $m.Tb.Text = ''
            & $m.RenderFn $m.Panel
        })
        [System.Windows.Controls.Grid]::SetColumn($btnAddCat, 1)
        [void]$addGrid.Children.Add($btnAddCat)

        $chkHideApps = New-Object System.Windows.Controls.CheckBox
        $chkHideApps.Content = 'Також прибрати з каталогу програми всередині видалених категорій (не видаляє з ПК)'
        $chkHideApps.Margin = New-Object System.Windows.Thickness(0, 8, 0, 6)

        $btnResetCats = New-Object System.Windows.Controls.Button
        $btnResetCats.Content = 'Скинути категорії до стандартних'
        $btnResetCats.Style = $window.FindResource('BtnSecondary')
        $btnResetCats.HorizontalAlignment = 'Left'
        $btnResetCats.Tag = @{ Panel = $listPanel; RenderFn = $renderCategoryEditor }
        $btnResetCats.Add_Click({
            param($s, $ev)
            $m = $s.Tag
            $defs = @(Normalize-SMCatalogCategories -SavedCategories @() -Catalog $app.Catalog)
            $app.CatEditItems = @($defs | ForEach-Object {
                [PSCustomObject]@{ id = $_.id; label = $_.label; visible = $true; order = [int]$_.order; deleted = $false }
            })
            & $m.RenderFn $m.Panel
        })

        & $renderCategoryEditor $listPanel

        & $showModal -Title 'Керування категоріями каталогу' -Elements @(
            (& $makeText 'Додати нову категорію:' 12 'TextSecondary' 'Normal' 3), $addGrid,
            (& $makeText 'Перейменовуйте, приховуйте/показуйте кнопки (галочка), змінюйте порядок (▲/▼) або видаляйте (✕):' 11.5 'TextMuted' 'Normal' 6),
            $listPanel,
            $chkHideApps,
            $btnResetCats
        ) -ConfirmText 'Зберегти категорії' -Context @{ ChkHideApps = $chkHideApps } -OnConfirm {
            param($Ctx)
            $cleanCats = @($app.CatEditItems | ForEach-Object {
                [PSCustomObject]@{
                    id      = [string]$_.id
                    label   = if ([string]::IsNullOrWhiteSpace([string]$_.label)) { [string]$_.id } else { ([string]$_.label).Trim() }
                    visible = [bool]$_.visible
                    order   = [int]$_.order
                    deleted = [bool]$_.deleted
                }
            })
            $app.Settings.catalogCategories = $cleanCats

            if ($Ctx.ChkHideApps.IsChecked -eq $true) {
                $deletedIds = @($cleanCats | Where-Object { $_.deleted } | ForEach-Object { ([string]$_.id).ToLowerInvariant() })
                if ($deletedIds.Count -gt 0) {
                    $hidden = @($app.Settings.hiddenCatalogIds | ForEach-Object { ([string]$_).ToLowerInvariant() } | Select-Object -Unique)
                    foreach ($entry in @($app.Catalog)) {
                        if ($deletedIds -contains ([string]$entry.category).ToLowerInvariant()) {
                            $eid = ([string]$entry.id).ToLowerInvariant()
                            if ($hidden -notcontains $eid) { $hidden += $eid }
                        }
                    }
                    $app.Settings.hiddenCatalogIds = @($hidden)
                    $app.Catalog = Load-SMCatalog -CatalogPath $app.CatalogPath -CustomSources $app.Settings.customSources -HiddenIds $app.Settings.hiddenCatalogIds
                }
            }

            [void](Save-SMSettings -Settings $app.Settings -DataRoot $app.DataRoot)
            & $populateCatalogFilters
            & $refreshCatalogGrid
            & $refreshKpis
            & $showNotify 'Категорії каталогу збережено.' 'Success'
        }
    })
    $ui.GridCatalog.Add_SelectionChanged({ & $updateInspector })
    $openUninstallModal = {
        param([object[]]$Targets)
        $selected = @($Targets | Where-Object { $null -ne $_ })
        if ($selected.Count -eq 0) {
            & $showNotify 'Оберіть встановлену програму для видалення. Якщо статус не оновлено — натисніть «Оновити стан».' 'Warning'
            return
        }
        $blocked = @($selected | Where-Object { $_.IsCriticalWindows })
        if ($blocked.Count -gt 0) {
            & $showNotify "Видалення заблоковано: $($blocked[0].Name) — $($blocked[0].CriticalReason)" 'Error'
            return
        }
        $elems = New-Object System.Collections.Generic.List[System.Windows.UIElement]
        $elems.Add((& $makeText "Буде видалено наступні програми ($($selected.Count)). Ця дія незворотна:" 13 'DangerBrush' 'SemiBold' 8))
        foreach ($s in $selected) {
            $elems.Add((& $makeText "• $($s.Name) ($($s.Version)) — $($s.Publisher) [$($s.Source)]" 12.5 'TextPrimary' 'Normal' 4))
        }
        & $showModal -Title 'Підтвердження видалення' -Elements $elems.ToArray() -ConfirmText "Видалити ($($selected.Count))" -Context @{ Apps = $selected } -OnConfirm {
            param($Ctx)
            if (Test-SMTaskGroupRunning -TaskManager $app.TaskManager -Group 'uninstall') {
                & $showNotify 'Інша операція видалення вже виконується.' 'Warning'
                return
            }
            $null = Start-SMAsyncTask -TaskManager $app.TaskManager -Name 'Видалення програм' -Group 'uninstall' -AppRoot $app.AppRoot -Arguments @{
                Apps     = $Ctx.Apps
                DataRoot = $app.DataRoot
            } -ScriptBlock {
                param($State, $ArgsMap)
                $ok = 0; $fail = 0
                $removed = New-Object System.Collections.Generic.List[object]
                $errors = New-Object System.Collections.Generic.List[string]
                foreach ($a in @($ArgsMap.Apps)) {
                    if ($State.CancelRequested) { break }
                    $State.Message = "Видалення $($a.Name)..."
                    $r = Invoke-SMAppUninstall -InstalledApp $a -UserConfirmed $true -CancelState $State -DataRoot $ArgsMap.DataRoot
                    if ($r.Success) {
                        $ok++
                        $removed.Add($a)
                    } else {
                        $fail++
                        $errors.Add("$($a.Name): $($r.Message)")
                    }
                }
                return [PSCustomObject]@{ Ok = $ok; Fail = $fail; Removed = $removed.ToArray(); Errors = $errors.ToArray() }
            } -OnComplete {
                param($State)
                $rem = @($State.Result.Removed)
                if ($rem.Count -gt 0) {
                    $app.InstalledApps = @($app.InstalledApps | Where-Object {
                        $cur = $_
                        $wasRemoved = $false
                        foreach ($rm in $rem) {
                            if ([object]::ReferenceEquals($cur, $rm) -or ($cur.CatalogId -and $cur.CatalogId -eq $rm.CatalogId -and $cur.Name -eq $rm.Name)) {
                                $wasRemoved = $true; break
                            }
                        }
                        -not $wasRemoved
                    })
                    & $refreshInstalledGrid
                    & $refreshCatalogGrid
                    & $refreshKpis
                }
                & $refreshLogsGrid
                $errTxt = if (@($State.Result.Errors).Count -gt 0) { " Деталі: $($State.Result.Errors -join ' | ')" } else { '' }
                & $showNotify "Видалення завершено: успішно $($State.Result.Ok), помилок $($State.Result.Fail).$errTxt" $(if ($State.Result.Fail -eq 0) { 'Success' } else { 'Warning' })
            }
        }
    }

    $ui.BtnInspectorInstall.Add_Click({
        $sel = $ui.GridCatalog.SelectedItem
        if (-not $sel -and $app.CatalogRows.Count -gt 0) { $sel = $app.CatalogRows[0] }
        if (-not $sel -or -not $sel.Entry) { return }
        $mode = if ($ui.CmbCatalogInstallMode.SelectedItem) { [string]$ui.CmbCatalogInstallMode.SelectedItem.Content } else { 'Silent' }
        $skip = ($ui.ChkCatalogSkipInstalled.IsChecked -eq $true)
        & $openInstallPlanModal -Programs @($sel.Entry) -Mode $mode -SkipInstalled $skip -Title "Встановлення: $($sel.Entry.name)"
    })
    $ui.BtnInspectorUninstall.Add_Click({
        $sel = $ui.GridCatalog.SelectedItem
        if (-not $sel -and $app.CatalogRows.Count -gt 0) { $sel = $app.CatalogRows[0] }
        if (-not $sel -or -not $sel.InstalledApp) {
            & $showNotify 'Ця програма не виявлена як встановлена на ПК. Натисніть «Оновити стан» для сканування.' 'Warning'
            return
        }
        & $openUninstallModal -Targets @($sel.InstalledApp)
    })
    $ui.BtnInspectorRemoveFromCatalog.Add_Click({
        $sel = $ui.GridCatalog.SelectedItem
        if (-not $sel -and $app.CatalogRows.Count -gt 0) { $sel = $app.CatalogRows[0] }
        if (-not $sel -or -not $sel.Entry) {
            & $showNotify 'Оберіть програму в каталозі.' 'Warning'
            return
        }
        $entry = $sel.Entry
        & $showModal -Title 'Прибрати програму з каталогу' -Elements @(
            (& $makeText "Видалити «$($entry.name)» зі списку каталогу програми?" 13 'TextPrimary' 'SemiBold' 6),
            (& $makeText "Сама програма НЕ буде видалена з вашого ПК — вона лише зникне з каталогу Software Manager. Ви зможете будь-коли додати її знову через «Джерело вручну»." 12 'TextSecondary' 'Normal' 0)
        ) -ConfirmText 'Прибрати з каталогу' -Context @{ Entry = $entry } -OnConfirm {
            param($Ctx)
            $idLower = ([string]$Ctx.Entry.id).ToLowerInvariant()
            $customList = @($app.Settings.customSources | Where-Object { $_ -and ([string]$_.id).ToLowerInvariant() -ne $idLower })
            $app.Settings.customSources = $customList
            $hiddenList = @($app.Settings.hiddenCatalogIds | ForEach-Object { ([string]$_).ToLowerInvariant() } | Where-Object { -not [string]::IsNullOrWhiteSpace($_) } | Select-Object -Unique)
            if ($hiddenList -notcontains $idLower) { $hiddenList += $idLower }
            $app.Settings.hiddenCatalogIds = @($hiddenList)
            [void](Save-SMSettings -Settings $app.Settings -DataRoot $app.DataRoot)
            $app.Catalog = Load-SMCatalog -CatalogPath $app.CatalogPath -CustomSources $app.Settings.customSources -HiddenIds $app.Settings.hiddenCatalogIds
            & $populateCatalogFilters
            & $refreshCatalogGrid
            & $refreshKpis
            & $showNotify "Програму «$($Ctx.Entry.name)» прибрано з каталогу." 'Info'
        }
    })
    $ui.BtnCatalogUninstall.Add_Click({
        $checked = @($app.CatalogRows | Where-Object { $_.IsSelected })
        if ($checked.Count -eq 0 -and $ui.GridCatalog.SelectedItem) {
            $checked = @($ui.GridCatalog.SelectedItem)
        }
        $targets = @($checked | Where-Object { $null -ne $_.InstalledApp } | ForEach-Object { $_.InstalledApp })
        if ($targets.Count -eq 0) {
            & $showNotify 'Серед вибраних у каталозі немає встановлених програм (або ще не виконано сканування ПК).' 'Warning'
            return
        }
        & $openUninstallModal -Targets $targets
    })
    $ui.CmbCatalogSource.Add_SelectionChanged({ & $refreshCatalogGrid })
    $ui.CmbCatalogInstaller.Add_SelectionChanged({ & $refreshCatalogGrid })
    $ui.ChkCatalogSilentOnly.Add_Click({ & $refreshCatalogGrid })

    $ui.BtnCatalogCheckVersions.Add_Click({
        if (Test-SMTaskGroupRunning -TaskManager $app.TaskManager -Group 'catalog_versions') {
            & $showNotify 'Перевірка версій каталогу вже виконується.' 'Warning'
            return
        }
        $null = Start-SMAsyncTask -TaskManager $app.TaskManager -Name 'Версії каталогу' -Group 'catalog_versions' -AppRoot $app.AppRoot -Arguments @{
            Catalog  = $app.Catalog
            DataRoot = $app.DataRoot
        } -ScriptBlock {
            param($State, $ArgsMap)
            return (Get-SMCatalogLatestVersions -Catalog $ArgsMap.Catalog -DataRoot $ArgsMap.DataRoot -CancelState $State)
        } -OnComplete {
            param($State)
            if ($State.Status -eq 'Cancelled') { return }
            $app.CatalogVersions = $State.Result
            & $refreshCatalogGrid
            & $showNotify "Оновлено останні доступні версії для $(@($app.CatalogVersions.Keys).Count) програм каталогу." 'Success'
        } -OnError {
            param($State)
            & $showNotify "Помилка перевірки версій каталогу: $($State.Error)" 'Error'
        }
    })
    $ui.BtnCatalogSelectAll.Add_Click({
        foreach ($r in $app.CatalogRows) { $r.IsSelected = $true }
        $ui.GridCatalog.Items.Refresh()
    })
    $ui.BtnCatalogClearSel.Add_Click({
        foreach ($r in $app.CatalogRows) { $r.IsSelected = $false }
        $ui.GridCatalog.Items.Refresh()
    })
    $ui.BtnCatalogInstall.Add_Click({
        $selected = @($app.CatalogRows | Where-Object { $_.IsSelected } | ForEach-Object { $_.Entry })
        if ($selected.Count -eq 0 -and $ui.GridCatalog.SelectedItem) {
            $selected = @($ui.GridCatalog.SelectedItem.Entry)
        }
        $mode = if ($ui.CmbCatalogInstallMode.SelectedItem) { [string]$ui.CmbCatalogInstallMode.SelectedItem.Content } else { 'Silent' }
        $skip = ($ui.ChkCatalogSkipInstalled.IsChecked -eq $true)
        & $openInstallPlanModal -Programs $selected -Mode $mode -SkipInstalled $skip -Title 'План встановлення вибраних програм'
    })
    $ui.BtnCatalogOpenSite.Add_Click({
        $sel = $ui.GridCatalog.SelectedItem
        if (-not $sel -or -not $sel.Entry.officialUrl) {
            & $showNotify 'Оберіть програму з вказаним офіційним сайтом.' 'Warning'
            return
        }
        Start-Process $sel.Entry.officialUrl
    })
    $ui.BtnCatalogDownload.Add_Click({
        $selected = @($app.CatalogRows | Where-Object { $_.IsSelected } | ForEach-Object { $_.Entry })
        if ($selected.Count -eq 0 -and $ui.GridCatalog.SelectedItem) {
            $selected = @($ui.GridCatalog.SelectedItem.Entry)
        }
        $added = 0
        foreach ($e in $selected) {
            if (-not [string]::IsNullOrWhiteSpace($e.downloadUrl)) {
                & $enqueueDownload -Name $e.name -Url $e.downloadUrl -CatalogId $e.id -ExpectedSha256 $e.expectedSha256 -ExpectedPublisher $e.expectedPublisher
                $added++
            }
        }
        if ($added -eq 0) {
            & $showNotify 'Вибрані програми використовують WinGet або ручний сайт (прямий URL не задано). Налаштуйте URL через «Джерело вручну» або натисніть «Встановити вибрані».' 'Info'
        } else {
            $ui.NavDownloads.IsChecked = $true
            & $switchView 'Downloads'
        }
    })
    $ui.BtnCatalogAddCustom.Add_Click({
        $tbId = New-Object System.Windows.Controls.TextBox; $tbId.Style = $window.FindResource('InputBox'); $tbId.Margin = '0,0,0,8'
        $tbName = New-Object System.Windows.Controls.TextBox; $tbName.Style = $window.FindResource('InputBox'); $tbName.Margin = '0,0,0,8'
        $tbCat = New-Object System.Windows.Controls.TextBox; $tbCat.Style = $window.FindResource('InputBox'); $tbCat.Text = 'Utilities'; $tbCat.Margin = '0,0,0,8'
        $tbUrl = New-Object System.Windows.Controls.TextBox; $tbUrl.Style = $window.FindResource('InputBox'); $tbUrl.Margin = '0,0,0,8'
        $tbSite = New-Object System.Windows.Controls.TextBox; $tbSite.Style = $window.FindResource('InputBox'); $tbSite.Margin = '0,0,0,8'
        $tbWg = New-Object System.Windows.Controls.TextBox; $tbWg.Style = $window.FindResource('InputBox'); $tbWg.Margin = '0,0,0,8'
        $tbType = New-Object System.Windows.Controls.ComboBox; @('exe','msi','msix','zip') | ForEach-Object { [void]$tbType.Items.Add($_) }; $tbType.SelectedIndex = 0; $tbType.Margin = '0,0,0,8'
        $tbSilent = New-Object System.Windows.Controls.TextBox; $tbSilent.Style = $window.FindResource('InputBox'); $tbSilent.Margin = '0,0,0,8'

        if ($ui.GridCatalog.SelectedItem) {
            $cur = $ui.GridCatalog.SelectedItem.Entry
            $tbId.Text = $cur.id; $tbName.Text = $cur.name; $tbCat.Text = $cur.category; $tbUrl.Text = $cur.downloadUrl; $tbSite.Text = $cur.officialUrl; $tbWg.Text = $cur.wingetId; $tbSilent.Text = $cur.silentArgs
        }

        & $showModal -Title 'Додати / перевизначити джерело програми' -Elements @(
            (& $makeText 'ID (латиницею, напр. my-app):' 12 'TextSecondary' 'Normal' 2), $tbId,
            (& $makeText 'Назва:' 12 'TextSecondary' 'Normal' 2), $tbName,
            (& $makeText 'Категорія:' 12 'TextSecondary' 'Normal' 2), $tbCat,
            (& $makeText "Пряме HTTPS посилання (необов'язково, якщо є WinGet ID):" 12 'TextSecondary' 'Normal' 2), $tbUrl,
            (& $makeText 'Офіційний сайт:' 12 'TextSecondary' 'Normal' 2), $tbSite,
            (& $makeText "WinGet ID (необов'язково):" 12 'TextSecondary' 'Normal' 2), $tbWg,
            (& $makeText 'Формат інсталятора:' 12 'TextSecondary' 'Normal' 2), $tbType,
            (& $makeText 'Параметри тихого встановлення (лише якщо перевірено!):' 12 'TextSecondary' 'Normal' 2), $tbSilent
        ) -ConfirmText 'Зберегти джерело' -Context @{
            TbId = $tbId; TbName = $tbName; TbCat = $tbCat; TbUrl = $tbUrl
            TbSite = $tbSite; TbWg = $tbWg; TbType = $tbType; TbSilent = $tbSilent
        } -OnConfirm {
            param($Ctx)
            $id = $Ctx.TbId.Text.Trim()
            $name = $Ctx.TbName.Text.Trim()
            if ([string]::IsNullOrWhiteSpace($id) -or [string]::IsNullOrWhiteSpace($name)) {
                & $showNotify "Поля ID та Назва є обов'язковими." 'Error'
                return 'KEEP_OPEN'
            }
            $fmt = [string]$Ctx.TbType.SelectedItem
            $srcType = if (-not [string]::IsNullOrWhiteSpace($Ctx.TbUrl.Text)) {
                if ($fmt -eq 'zip') { 'portable_zip' } else { 'direct' }
            } elseif (-not [string]::IsNullOrWhiteSpace($Ctx.TbWg.Text)) { 'winget' } else { 'manual' }

            $newObj = [PSCustomObject]@{
                id              = $id
                name            = $name
                description     = 'Користувацьке джерело програми.'
                category        = if ($Ctx.TbCat.Text.Trim()) { $Ctx.TbCat.Text.Trim() } else { 'Other' }
                publisher       = 'Custom'
                wingetId        = $Ctx.TbWg.Text.Trim()
                sourceType      = $srcType
                downloadUrl     = $Ctx.TbUrl.Text.Trim()
                officialUrl     = $Ctx.TbSite.Text.Trim()
                installerType   = $fmt
                supportsSilent  = (-not [string]::IsNullOrWhiteSpace($Ctx.TbSilent.Text))
                silentArgs      = $Ctx.TbSilent.Text.Trim()
                interactiveArgs = ''
                architectures   = @('x64', 'arm64', 'x86')
                updateSource    = [PSCustomObject]@{ type = $(if ($Ctx.TbWg.Text.Trim()) { 'winget' } else { 'manual' }); repo = ''; url = ''; note = 'Користувацьке джерело.' }
                aliases         = @($name)
            }
            $list = @($app.Settings.customSources | Where-Object { $_ -and $_.id -ne $id })
            $list += $newObj
            $app.Settings.customSources = $list
            $idLower = $id.ToLowerInvariant()
            $app.Settings.hiddenCatalogIds = @($app.Settings.hiddenCatalogIds | Where-Object { ([string]$_).ToLowerInvariant() -ne $idLower })
            [void](Save-SMSettings -Settings $app.Settings -DataRoot $app.DataRoot)
            $app.Catalog = Load-SMCatalog -CatalogPath $app.CatalogPath -CustomSources $app.Settings.customSources -HiddenIds $app.Settings.hiddenCatalogIds
            & $populateCatalogFilters
            & $refreshCatalogGrid
            & $refreshKpis
            & $showNotify "Збережено користувацьке джерело «$name»." 'Success'
        }
    })

    # --- Прив'язка Installed Apps ---
    $ui.TxtInstalledSearch.Add_TextChanged({ & $refreshInstalledGrid })
    $ui.CmbInstalledFilter.Add_SelectionChanged({ & $refreshInstalledGrid })
    $ui.BtnInstalledScan.Add_Click({ & $startInstalledScan })
    $ui.BtnInstalledUninstall.Add_Click({
        $selected = @($app.InstalledRows | Where-Object { $_.IsSelected } | ForEach-Object { $_.Raw })
        if ($selected.Count -eq 0 -and $ui.GridInstalled.SelectedItem) {
            $selected = @($ui.GridInstalled.SelectedItem.Raw)
        }
        & $openUninstallModal -Targets $selected
    })

    # --- Прив'язка Updates ---
    $ui.BtnUpdatesCheck.Add_Click({ & $startUpdateCheck })
    $ui.CmbUpdatesFilter.Add_SelectionChanged({ & $refreshUpdatesGrid })
    $ui.BtnUpdatesOpenSite.Add_Click({
        $sel = $ui.GridUpdates.SelectedItem
        if (-not $sel -or [string]::IsNullOrWhiteSpace($sel.Raw.OfficialUrl)) {
            & $showNotify 'Для вибраної програми не вказано посилання.' 'Warning'
            return
        }
        Start-Process $sel.Raw.OfficialUrl
    })
    $runUpdatesBatch = {
        param([object[]]$Targets)
        $auto = @($Targets | Where-Object { $_.Status -eq 'UpdateAvailable' -and -not [string]::IsNullOrWhiteSpace($_.WinGetId) })
        if ($auto.Count -eq 0) {
            & $showNotify 'Немає програм, доступних для автоматичного оновлення через WinGet.' 'Warning'
            return
        }
        $mode = if ($ui.CmbUpdatesMode.SelectedItem) { [string]$ui.CmbUpdatesMode.SelectedItem.Content } else { 'Silent' }
        $elems = New-Object System.Collections.Generic.List[System.Windows.UIElement]
        $elems.Add((& $makeText "Буде оновлено ($($auto.Count)) у режимі ${mode}:" 13 'TextSecondary' 'SemiBold' 8))
        foreach ($u in $auto) {
            $elems.Add((& $makeText "• $($u.Name): $($u.InstalledVersion) → $($u.AvailableVersion) [$($u.WinGetId)]" 12.5 'TextPrimary' 'Normal' 4))
        }
        & $showModal -Title 'Підтвердження оновлення' -Elements $elems.ToArray() -ConfirmText "Оновити ($($auto.Count))" -Context @{ Items = $auto; Mode = $mode } -OnConfirm {
            param($Ctx)
            $null = Start-SMAsyncTask -TaskManager $app.TaskManager -Name 'Оновлення програм' -Group 'update_apply' -AppRoot $app.AppRoot -Arguments @{
                Items    = $Ctx.Items
                Mode     = $Ctx.Mode
                DataRoot = $app.DataRoot
            } -ScriptBlock {
                param($State, $ArgsMap)
                $ok = 0; $fail = 0
                $total = @($ArgsMap.Items).Count
                $idx = 0
                foreach ($u in @($ArgsMap.Items)) {
                    if ($State.CancelRequested) { break }
                    $idx++
                    $State.Progress = (($idx - 1) * 100.0 / [Math]::Max(1, $total))
                    $State.Message = "($idx/$total) $($u.Name)..."
                    $r = Invoke-SMWinGetUpdate -WinGetId $u.WinGetId -AppName $u.Name -Mode $ArgsMap.Mode -CancelState $State -DataRoot $ArgsMap.DataRoot
                    if ($r.Success) { $ok++ } else { $fail++ }
                }
                return [PSCustomObject]@{ Ok = $ok; Fail = $fail }
            } -OnComplete {
                param($State)
                & $refreshLogsGrid
                & $showNotify "Оновлення завершено: успішно $($State.Result.Ok), помилок $($State.Result.Fail). Виконайте повторну перевірку для оновлення статусів." $(if ($State.Result.Fail -eq 0) { 'Success' } else { 'Warning' })
            }
        }
    }
    $ui.BtnUpdatesSelected.Add_Click({
        $sel = @($app.UpdateRows | Where-Object { $_.IsSelected } | ForEach-Object { $_.Raw })
        & $runUpdatesBatch $sel
    })
    $ui.BtnUpdatesAll.Add_Click({
        & $runUpdatesBatch $app.UpdateItems
    })

    # --- Прив'язка Downloads ---
    $ui.BtnDownloadAddUrl.Add_Click({
        $url = $ui.TxtDownloadUrl.Text.Trim()
        if ([string]::IsNullOrWhiteSpace($url)) { return }
        & $enqueueDownload -Name 'Користувацьке завантаження' -Url $url
        $ui.TxtDownloadUrl.Text = ''
    })
    $ui.BtnDownloadsOpenFolder.Add_Click({
        $sel = $ui.GridDownloads.SelectedItem
        if ($sel -and (Test-Path -LiteralPath $sel.DestinationPath)) {
            [void](Open-SMContainingFolder -Path $sel.DestinationPath)
        } else {
            $dlDir = Expand-SMPath $app.Settings.downloadDirectory
            if (-not (Test-Path -LiteralPath $dlDir)) { New-Item -ItemType Directory -Path $dlDir -Force | Out-Null }
            [void](Open-SMContainingFolder -Path $dlDir)
        }
    })
    $ui.BtnDownloadsRetry.Add_Click({
        $failed = @($app.Downloads | Where-Object { $_.Status -in @('Failed', 'Cancelled') })
        foreach ($f in $failed) {
            [void]$app.Downloads.Remove($f)
            & $enqueueDownload -Name $f.Name -Url $f.Url -CatalogId $f.CatalogId -ExpectedSha256 $f.ExpectedSha256 -ExpectedPublisher $f.ExpectedPublisher
        }
    })
    $ui.BtnDownloadsClear.Add_Click({
        $done = @($app.Downloads | Where-Object { $_.Status -eq 'Completed' })
        foreach ($d in $done) { [void]$app.Downloads.Remove($d) }
        & $refreshKpis
    })

    # --- Прив'язка Settings: Загальні ---
    $ui.BtnBrowseDownloadDir.Add_Click({
        $dlg = New-Object System.Windows.Forms.FolderBrowserDialog
        $dlg.Description = 'Оберіть папку для збереження завантажених інсталяторів'
        if ($dlg.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK) {
            $ui.TxtSettingDownloadDir.Text = $dlg.SelectedPath
        }
    })
    $ui.BtnSaveSettings.Add_Click({
        $theme = if ($ui.CmbSettingTheme.SelectedItem) { [string]$ui.CmbSettingTheme.SelectedItem.Content } else { 'Dark' }
        $mode = if ($ui.CmbSettingInstallMode.SelectedItem) { [string]$ui.CmbSettingInstallMode.SelectedItem.Content } else { 'Silent' }
        $domains = @($ui.TxtSettingTrustedDomains.Text -split "`r?`n" | ForEach-Object { $_.Trim() } | Where-Object { -not [string]::IsNullOrWhiteSpace($_) } | Select-Object -Unique)

        $app.Settings.theme = $theme
        $app.Settings.downloadDirectory = $ui.TxtSettingDownloadDir.Text.Trim()
        $app.Settings.portableDirectory = $ui.TxtSettingPortableDir.Text.Trim()
        $app.Settings.defaultInstallMode = $mode
        $app.Settings.preferWinGet = ($ui.ChkSettingPreferWinGet.IsChecked -eq $true)
        $app.Settings.skipInstalledByDefault = ($ui.ChkSettingSkipInstalled.IsChecked -eq $true)
        $app.Settings.verifyAuthenticode = ($ui.ChkSettingVerifyAuth.IsChecked -eq $true)
        $app.Settings.verifySha256WhenProvided = ($ui.ChkSettingVerifySha.IsChecked -eq $true)
        $app.Settings.trustedDomains = $domains

        [void](Save-SMSettings -Settings $app.Settings -DataRoot $app.DataRoot)
        & $applyTheme $theme
        & $refreshStatusBadges
        & $showNotify 'Налаштування успішно збережено.' 'Success'
    })

    # --- Прив'язка Settings: Інтерфейс (приховування, перейменування, порядок вкладок) ---
    $ui.BtnInterfaceSave.Add_Click({
        $app.Settings.navigation = Normalize-SMNavigation -Navigation @{
            mainTabs     = @($app.NavEditMain)
            settingsTabs = @($app.NavEditSub)
        }
        [void](Save-SMSettings -Settings $app.Settings -DataRoot $app.DataRoot)
        & $applyNavigation
        & $loadInterfaceEditor
        & $showNotify 'Налаштування вкладок та підвкладок застосовано і збережено.' 'Success'
    })
    $ui.BtnInterfaceReset.Add_Click({
        $app.Settings.navigation = Normalize-SMNavigation -Navigation (Get-SMDefaultNavigation)
        [void](Save-SMSettings -Settings $app.Settings -DataRoot $app.DataRoot)
        & $applyNavigation
        & $loadInterfaceEditor
        & $showNotify 'Вкладки повернуто до стандартних назв, видимості та порядку.' 'Info'
    })

    # --- Прив'язка Settings: Профілі ---
    $ui.LstProfiles.Add_SelectionChanged({ & $refreshProfileDetails })

    $openProfileEditorModal = {
        param($ExistingProfile = $null)
        $isEdit = ($null -ne $ExistingProfile)
        $tbName = New-Object System.Windows.Controls.TextBox; $tbName.Style = $window.FindResource('InputBox'); $tbName.Margin = '0,0,0,8'
        $tbDesc = New-Object System.Windows.Controls.TextBox; $tbDesc.Style = $window.FindResource('InputBox'); $tbDesc.Margin = '0,0,0,8'
        $cmbMode = New-Object System.Windows.Controls.ComboBox; [void]$cmbMode.Items.Add('Silent'); [void]$cmbMode.Items.Add('Interactive'); $cmbMode.SelectedIndex = 0; $cmbMode.Margin = '0,0,0,8'
        if ($isEdit) {
            $tbName.Text = $ExistingProfile.name
            $tbDesc.Text = $ExistingProfile.description
            $cmbMode.SelectedIndex = if ($ExistingProfile.defaultMode -eq 'Interactive') { 1 } else { 0 }
        }

        $existingIds = if ($isEdit) { @($ExistingProfile.programIds) } else { @() }
        $checks = @()
        $listPanel = New-Object System.Windows.Controls.StackPanel
        foreach ($c in @($app.Catalog | Sort-Object name)) {
            $cb = New-Object System.Windows.Controls.CheckBox
            $cb.Content = "$($c.name) ($($c.category))"
            $cb.Tag = $c.id
            $cb.IsChecked = ($existingIds -contains $c.id)
            $cb.Margin = New-Object System.Windows.Thickness(0, 2, 0, 2)
            $checks += $cb
            [void]$listPanel.Children.Add($cb)
        }

        & $showModal -Title $(if ($isEdit) { "Редагувати профіль: $($ExistingProfile.name)" } else { 'Створити новий профіль' }) -Elements @(
            (& $makeText 'Назва профілю:' 12 'TextSecondary' 'Normal' 2), $tbName,
            (& $makeText 'Опис:' 12 'TextSecondary' 'Normal' 2), $tbDesc,
            (& $makeText 'Режим встановлення за замовчуванням:' 12 'TextSecondary' 'Normal' 2), $cmbMode,
            (& $makeText 'Програми у профілі:' 12 'TextSecondary' 'SemiBold' 4), $listPanel
        ) -ConfirmText 'Зберегти профіль' -Context @{
            IsEdit = $isEdit; ExistingProfile = $ExistingProfile
            TbName = $tbName; TbDesc = $tbDesc; CmbMode = $cmbMode; Checks = $checks
        } -OnConfirm {
            param($Ctx)
            $nm = $Ctx.TbName.Text.Trim()
            if ([string]::IsNullOrWhiteSpace($nm)) {
                & $showNotify 'Вкажіть назву профілю.' 'Error'
                return 'KEEP_OPEN'
            }
            $ids = @($Ctx.Checks | Where-Object { $_.IsChecked -eq $true } | ForEach-Object { [string]$_.Tag })
            $dm = [string]$Ctx.CmbMode.SelectedItem
            if ($Ctx.IsEdit) {
                $prof = $Ctx.ExistingProfile
                $prof.name = $nm
                $prof.description = $Ctx.TbDesc.Text.Trim()
                $prof.defaultMode = $dm
                $prof.programIds = $ids
                [void](Save-SMProfile -Profile $prof -DataRoot $app.DataRoot)
            } else {
                [void](New-SMProfile -Name $nm -Description $Ctx.TbDesc.Text.Trim() -ProgramIds $ids -DefaultMode $dm -DataRoot $app.DataRoot)
            }
            & $refreshProfilesList
            & $showNotify "Профіль «$nm» збережено." 'Success'
        }
    }

    $ui.BtnProfileNew.Add_Click({ & $openProfileEditorModal $null })
    $ui.BtnProfileEdit.Add_Click({
        if (-not $app.SelectedProfile) { return }
        & $openProfileEditorModal $app.SelectedProfile
    })
    $ui.BtnProfileDelete.Add_Click({
        if (-not $app.SelectedProfile) { return }
        $p = $app.SelectedProfile
        & $showModal -Title 'Видалення профілю' -Elements @((& $makeText "Видалити профіль «$($p.name)»?" 13 'TextPrimary' 'Normal' 0)) -ConfirmText 'Видалити' -Context @{ Profile = $p } -OnConfirm {
            param($Ctx)
            $prof = $Ctx.Profile
            [void](Remove-SMProfile -ProfileId $prof.id -BundledProfilesDir $app.BundledProfilesDir -DataRoot $app.DataRoot)
            & $refreshProfilesList
            & $showNotify "Профіль «$($prof.name)» видалено." 'Info'
        }
    })
    $ui.BtnProfileAddProgram.Add_Click({
        if (-not $app.SelectedProfile) {
            & $showNotify 'Спершу оберіть профіль у списку зліва.' 'Warning'
            return
        }
        $prof = $app.SelectedProfile
        $existingIds = @($prof.programIds | ForEach-Object { ([string]$_).ToLowerInvariant() })
        $available = @($app.Catalog | Where-Object { $existingIds -notcontains ([string]$_.id).ToLowerInvariant() } | Sort-Object name)
        if ($available.Count -eq 0) {
            & $showNotify 'Усі програми з каталогу вже додані до цього профілю.' 'Info'
            return
        }

        $tbSearch = New-Object System.Windows.Controls.TextBox
        $tbSearch.Style = $window.FindResource('InputBox')
        $tbSearch.Margin = New-Object System.Windows.Thickness(0, 0, 0, 10)
        $tbSearch.ToolTip = 'Пошук програми за назвою, категорією або WinGet ID'

        $listPanel = New-Object System.Windows.Controls.StackPanel
        $checks = @()
        foreach ($c in $available) {
            $cb = New-Object System.Windows.Controls.CheckBox
            $cb.Content = "$($c.name) ($($c.category))$(if ($c.wingetId) { " — $($c.wingetId)" })"
            $cb.Tag = @{ Id = $c.id; Blob = (Normalize-SMString "$($c.name) $($c.category) $($c.wingetId) $($c.publisher)") }
            $cb.Margin = New-Object System.Windows.Thickness(0, 3, 0, 3)
            $checks += $cb
            [void]$listPanel.Children.Add($cb)
        }

        $tbSearch.Tag = $checks
        $tbSearch.Add_TextChanged({
            param($s, $ev)
            $q = Normalize-SMString -Value $s.Text
            foreach ($cb in @($s.Tag)) {
                $match = [string]::IsNullOrEmpty($q) -or ([string]$cb.Tag.Blob).Contains($q)
                $cb.Visibility = if ($match) { 'Visible' } else { 'Collapsed' }
            }
        })

        & $showModal -Title "Додати програми у «$($prof.name)»" -Elements @(
            (& $makeText 'Пошук програми:' 12 'TextSecondary' 'Normal' 3), $tbSearch,
            (& $makeText 'Позначте програми, які потрібно додати до профілю:' 12 'TextSecondary' 'SemiBold' 4), $listPanel
        ) -ConfirmText 'Додати вибрані' -Context @{ Profile = $prof; Checks = $checks } -OnConfirm {
            param($Ctx)
            $toAdd = @($Ctx.Checks | Where-Object { $_.IsChecked -eq $true } | ForEach-Object { [string]$_.Tag.Id })
            if ($toAdd.Count -eq 0) {
                & $showNotify 'Не позначено жодної програми для додавання.' 'Warning'
                return 'KEEP_OPEN'
            }
            $targetProf = $Ctx.Profile
            $targetId = $targetProf.id
            $targetProf.programIds = @(@($targetProf.programIds) + $toAdd | Select-Object -Unique)
            [void](Save-SMProfile -Profile $targetProf -DataRoot $app.DataRoot)
            & $refreshProfilesList
            $reSel = $app.Profiles | Where-Object { $_.id -eq $targetId } | Select-Object -First 1
            if ($reSel) { $ui.LstProfiles.SelectedItem = $reSel }
            & $refreshProfileDetails
            & $showNotify "Додано програм у «$($targetProf.name)»: $($toAdd.Count)." 'Success'
        }
    })
    $ui.BtnProfileRemovePrograms.Add_Click({
        if (-not $app.SelectedProfile) {
            & $showNotify 'Спершу оберіть профіль у списку зліва.' 'Warning'
            return
        }
        $prof = $app.SelectedProfile
        $checked = @($app.ProfileProgRows | Where-Object { $_.IsSelected })
        if ($checked.Count -eq 0 -and $ui.GridProfilePrograms.SelectedItem) {
            $checked = @($ui.GridProfilePrograms.SelectedItem)
        }
        if ($checked.Count -eq 0) {
            & $showNotify 'Позначте галочками програми, які потрібно видалити з профілю.' 'Warning'
            return
        }
        $elems = New-Object System.Collections.Generic.List[System.Windows.UIElement]
        $elems.Add((& $makeText "Видалити ці програми ($($checked.Count)) із профілю «$($prof.name)»? (Самі програми на ПК не видаляються.)" 12.5 'TextSecondary' 'SemiBold' 8))
        foreach ($r in $checked) {
            $elems.Add((& $makeText "• $($r.Name)" 12.5 'TextPrimary' 'Normal' 3))
        }
        $remIds = @($checked | ForEach-Object { [string]$_.CatalogId })
        & $showModal -Title 'Видалити програми з профілю' -Elements $elems.ToArray() -ConfirmText "Видалити ($($remIds.Count))" -Context @{ Profile = $prof; RemoveIds = $remIds } -OnConfirm {
            param($Ctx)
            $targetProf = $Ctx.Profile
            $targetId = $targetProf.id
            $rmLower = @($Ctx.RemoveIds | ForEach-Object { $_.ToLowerInvariant() })
            $targetProf.programIds = @($targetProf.programIds | Where-Object { $rmLower -notcontains ([string]$_).ToLowerInvariant() })
            [void](Save-SMProfile -Profile $targetProf -DataRoot $app.DataRoot)
            & $refreshProfilesList
            $reSel = $app.Profiles | Where-Object { $_.id -eq $targetId } | Select-Object -First 1
            if ($reSel) { $ui.LstProfiles.SelectedItem = $reSel }
            & $refreshProfileDetails
            & $showNotify "Видалено програм із «$($targetProf.name)»: $($Ctx.RemoveIds.Count)." 'Info'
        }
    })
    $ui.BtnProfileImport.Add_Click({
        $dlg = New-Object Microsoft.Win32.OpenFileDialog
        $dlg.Filter = 'JSON профілі (*.json)|*.json'
        if ($dlg.ShowDialog() -eq $true) {
            try {
                $imp = Import-SMProfileFromFile -SourcePath $dlg.FileName -DataRoot $app.DataRoot
                & $refreshProfilesList
                & $showNotify "Імпортовано профіль «$($imp.Name)»." 'Success'
            } catch {
                & $showNotify $_.Exception.Message 'Error'
            }
        }
    })
    $ui.BtnProfileExport.Add_Click({
        if (-not $app.SelectedProfile) { return }
        $dlg = New-Object Microsoft.Win32.SaveFileDialog
        $dlg.Filter = 'JSON профілі (*.json)|*.json'
        $dlg.FileName = "$($app.SelectedProfile.id).json"
        if ($dlg.ShowDialog() -eq $true) {
            try {
                [void](Export-SMProfileToFile -Profile $app.SelectedProfile -DestinationPath $dlg.FileName)
                & $showNotify "Профіль експортовано: $($dlg.FileName)" 'Success'
            } catch {
                & $showNotify $_.Exception.Message 'Error'
            }
        }
    })
    $ui.BtnProfileRestoreWizard.Add_Click({
        if (-not $app.SelectedProfile) { return }
        $prof = $app.SelectedProfile
        $cmp = Compare-SMProfileWithInstalled -Profile $prof -Catalog $app.Catalog -InstalledApps $app.InstalledApps
        $progs = @($prof.programIds | ForEach-Object { Get-SMCatalogEntryById -Catalog $app.Catalog -Id $_ } | Where-Object { $null -ne $_ })
        if (@($cmp.MissingFromCatalog).Count -gt 0) {
            & $showNotify "Увага: деякі ID відсутні у каталозі: $($cmp.MissingFromCatalog -join ', ')" 'Warning'
        }
        & $openInstallPlanModal -Programs $progs -Mode $prof.defaultMode -SkipInstalled ([bool]$app.Settings.skipInstalledByDefault) -Title "Порівняння та відновлення: $($prof.name)" -ProfileId $prof.id -ProfileName $prof.name
    })
    $ui.BtnProfileInstallSelected.Add_Click({
        if (-not $app.SelectedProfile) { return }
        $progs = @($app.ProfileProgRows | Where-Object { $_.IsSelected -and $null -ne $_.Entry } | ForEach-Object { $_.Entry })
        & $openInstallPlanModal -Programs $progs -Mode $app.SelectedProfile.defaultMode -SkipInstalled ([bool]$app.Settings.skipInstalledByDefault) -Title "Встановлення вибраних із «$($app.SelectedProfile.name)»"
    })

    # --- Прив'язка Settings: Резервні копії ---
    $ui.BtnBackupCreate.Add_Click({
        try {
            $path = New-SMConfigBackup -Settings $app.Settings -DataRoot $app.DataRoot
            & $refreshBackupsGrid
            & $showNotify "Резервну копію створено: $path" 'Success'
        } catch { & $showNotify $_.Exception.Message 'Error' }
    })
    $ui.BtnBackupExport.Add_Click({
        $dlg = New-Object Microsoft.Win32.SaveFileDialog
        $dlg.Filter = 'Backup JSON (*.json)|*.json'
        $dlg.FileName = "software-manager-backup-$((Get-Date).ToString('yyyyMMdd')).json"
        if ($dlg.ShowDialog() -eq $true) {
            try {
                [void](New-SMConfigBackup -Settings $app.Settings -DataRoot $app.DataRoot -DestinationPath $dlg.FileName)
                & $showNotify "Конфігурацію експортовано: $($dlg.FileName)" 'Success'
            } catch { & $showNotify $_.Exception.Message 'Error' }
        }
    })
    $ui.BtnBackupImport.Add_Click({
        $dlg = New-Object Microsoft.Win32.OpenFileDialog
        $dlg.Filter = 'Backup JSON (*.json)|*.json'
        if ($dlg.ShowDialog() -eq $true) {
            try {
                $r = Restore-SMConfigBackup -BackupPath $dlg.FileName -DataRoot $app.DataRoot
                $app.Settings = $r.Settings
                & $loadSettingsIntoUi
                & $refreshProfilesList
                & $applyTheme $app.Settings.theme
                & $showNotify "Відновлено конфігурацію та профілів: $($r.RestoredProfiles)." 'Success'
            } catch { & $showNotify $_.Exception.Message 'Error' }
        }
    })
    $ui.BtnBackupRestoreSelected.Add_Click({
        $sel = $ui.GridBackups.SelectedItem
        if (-not $sel) { & $showNotify 'Оберіть резервну копію у списку.' 'Warning'; return }
        try {
            $r = Restore-SMConfigBackup -BackupPath $sel.Path -DataRoot $app.DataRoot
            $app.Settings = $r.Settings
            & $loadSettingsIntoUi
            & $refreshProfilesList
            & $applyTheme $app.Settings.theme
            & $showNotify "Відновлено резервну копію «$($sel.Name)» (профілів: $($r.RestoredProfiles))." 'Success'
        } catch { & $showNotify $_.Exception.Message 'Error' }
    })
    $ui.BtnBackupRefresh.Add_Click({ & $refreshBackupsGrid })

    # --- Прив'язка Settings: GitHub ---
    $ui.BtnGhSaveConfig.Add_Click({
        $app.Settings.github.owner = $ui.TxtGhOwner.Text.Trim()
        $app.Settings.github.repo = $ui.TxtGhRepo.Text.Trim()
        $app.Settings.github.branch = if ($ui.TxtGhBranch.Text.Trim()) { $ui.TxtGhBranch.Text.Trim() } else { 'main' }
        $app.Settings.github.profilesPath = if ($ui.TxtGhProfilesPath.Text.Trim()) { $ui.TxtGhProfilesPath.Text.Trim() } else { 'profiles' }
        $app.Settings.github.settingsSyncPath = if ($ui.TxtGhSettingsPath.Text.Trim()) { $ui.TxtGhSettingsPath.Text.Trim() } else { 'config/user-settings.sync.json' }
        [void](Save-SMSettings -Settings $app.Settings -DataRoot $app.DataRoot)
        & $showNotify 'Параметри GitHub збережено.' 'Success'
    })
    $ui.BtnGhPullSettings.Add_Click({
        $tok = ''
        try { $t = Get-SMGitHubToken -Target ([string]$app.Settings.github.credentialTarget) -DataRoot $app.DataRoot; if ($t) { $tok = $t } } catch { }
        $null = Start-SMAsyncTask -TaskManager $app.TaskManager -Name 'GitHub: завантаження налаштувань' -Group 'gh_pull_settings' -AppRoot $app.AppRoot -Arguments @{
            Owner               = $ui.TxtGhOwner.Text.Trim()
            Repo                = $ui.TxtGhRepo.Text.Trim()
            Branch              = if ($ui.TxtGhBranch.Text.Trim()) { $ui.TxtGhBranch.Text.Trim() } else { 'main' }
            FilePath            = if ($ui.TxtGhSettingsPath.Text.Trim()) { $ui.TxtGhSettingsPath.Text.Trim() } else { 'config/user-settings.sync.json' }
            DefaultSettingsPath = $app.DefaultSettingsPath
            Token               = $tok
            DataRoot            = $app.DataRoot
        } -ScriptBlock {
            param($State, $ArgsMap)
            return (Pull-SMGitHubSettings -Owner $ArgsMap.Owner -Repo $ArgsMap.Repo -FilePath $ArgsMap.FilePath -Branch $ArgsMap.Branch -DefaultSettingsPath $ArgsMap.DefaultSettingsPath -Token $ArgsMap.Token -DataRoot $ArgsMap.DataRoot)
        } -OnComplete {
            param($State)
            $app.Settings = $State.Result
            & $applyTheme $app.Settings.theme
            & $applyNavigation
            & $loadSettingsIntoUi
            & $refreshStatusBadges
            $app.Catalog = Load-SMCatalog -CatalogPath $app.CatalogPath -CustomSources $app.Settings.customSources -HiddenIds $app.Settings.hiddenCatalogIds
            & $populateCatalogFilters
            & $refreshCatalogGrid
            & $showNotify 'Налаштування успішно синхронізовано з GitHub та застосовано.' 'Success'
        } -OnError {
            param($State)
            & $showNotify "Помилка завантаження налаштувань із GitHub: $($State.Error)" 'Error'
        }
    })
    $ui.BtnGhPushSettings.Add_Click({
        $tok = ''
        try { $t = Get-SMGitHubToken -Target ([string]$app.Settings.github.credentialTarget) -DataRoot $app.DataRoot; if ($t) { $tok = $t } } catch { }
        if ([string]::IsNullOrWhiteSpace($tok)) {
            & $showNotify 'Спершу збережіть GitHub-токен (PAT) із дозволом на запис вмісту репозиторію.' 'Warning'
            return
        }
        $null = Start-SMAsyncTask -TaskManager $app.TaskManager -Name 'GitHub: надсилання налаштувань' -Group 'gh_push_settings' -AppRoot $app.AppRoot -Arguments @{
            Owner    = $ui.TxtGhOwner.Text.Trim()
            Repo     = $ui.TxtGhRepo.Text.Trim()
            Branch   = if ($ui.TxtGhBranch.Text.Trim()) { $ui.TxtGhBranch.Text.Trim() } else { 'main' }
            FilePath = if ($ui.TxtGhSettingsPath.Text.Trim()) { $ui.TxtGhSettingsPath.Text.Trim() } else { 'config/user-settings.sync.json' }
            Settings = $app.Settings
            Token    = $tok
        } -ScriptBlock {
            param($State, $ArgsMap)
            return (Push-SMGitHubSettings -Owner $ArgsMap.Owner -Repo $ArgsMap.Repo -FilePath $ArgsMap.FilePath -Branch $ArgsMap.Branch -Settings $ArgsMap.Settings -Token $ArgsMap.Token)
        } -OnComplete {
            param($State)
            $ui.TxtGhSettingsSyncStatus.Text = "Надіслано у GitHub: $((Get-Date).ToString('yyyy-MM-dd HH:mm:ss')) ($($env:COMPUTERNAME))"
            & $showNotify 'Налаштування успішно надіслано в GitHub (без секретів і токенів).' 'Success'
        } -OnError {
            param($State)
            & $showNotify "Помилка надсилання налаштувань у GitHub: $($State.Error)" 'Error'
        }
    })
    $ui.BtnGhSaveToken.Add_Click({
        try {
            $tok = $ui.PwdGhToken.Password
            $res = Save-SMGitHubToken -Token $tok -Target ([string]$app.Settings.github.credentialTarget) -DataRoot $app.DataRoot
            $ui.PwdGhToken.Password = ''
            & $loadSettingsIntoUi
            & $showNotify "Токен безпечно збережено ($($res.Method))." 'Success'
        } catch { & $showNotify $_.Exception.Message 'Error' }
    })
    $ui.BtnGhRemoveToken.Add_Click({
        $removed = Remove-SMGitHubToken -Target ([string]$app.Settings.github.credentialTarget) -DataRoot $app.DataRoot
        & $loadSettingsIntoUi
        & $showNotify $(if ($removed) { 'Збережений токен видалено.' } else { 'Токен не був збережений.' }) 'Info'
    })
    $ui.BtnGhListProfiles.Add_Click({
        $owner = $ui.TxtGhOwner.Text.Trim()
        $repo = $ui.TxtGhRepo.Text.Trim()
        $branch = if ($ui.TxtGhBranch.Text.Trim()) { $ui.TxtGhBranch.Text.Trim() } else { 'main' }
        $pPath = if ($ui.TxtGhProfilesPath.Text.Trim()) { $ui.TxtGhProfilesPath.Text.Trim() } else { 'profiles' }
        $tok = ''
        try { $t = Get-SMGitHubToken -Target ([string]$app.Settings.github.credentialTarget) -DataRoot $app.DataRoot; if ($t) { $tok = $t } } catch { }

        $null = Start-SMAsyncTask -TaskManager $app.TaskManager -Name 'GitHub: список профілів' -Group 'gh_list' -AppRoot $app.AppRoot -Arguments @{
            Owner = $owner; Repo = $repo; Branch = $branch; Path = $pPath; Token = $tok
        } -ScriptBlock {
            param($State, $ArgsMap)
            return (Get-SMGitHubProfileList -Owner $ArgsMap.Owner -Repo $ArgsMap.Repo -Branch $ArgsMap.Branch -ProfilesPath $ArgsMap.Path -Token $ArgsMap.Token)
        } -OnComplete {
            param($State)
            $app.GhProfileRows.Clear()
            foreach ($it in @($State.Result)) { $app.GhProfileRows.Add($it) }
            & $showNotify "Знайдено профілів у GitHub: $($app.GhProfileRows.Count)." 'Success'
        } -OnError {
            param($State)
            & $showNotify "Помилка GitHub: $($State.Error)" 'Error'
        }
    })
    $ui.BtnGhPullProfile.Add_Click({
        $sel = $ui.GridGhProfiles.SelectedItem
        if (-not $sel) { & $showNotify 'Оберіть файл профілю зі списку GitHub.' 'Warning'; return }
        $tok = ''
        try { $t = Get-SMGitHubToken -Target ([string]$app.Settings.github.credentialTarget) -DataRoot $app.DataRoot; if ($t) { $tok = $t } } catch { }

        $null = Start-SMAsyncTask -TaskManager $app.TaskManager -Name "GitHub: імпорт $($sel.Name)" -Group 'gh_pull' -AppRoot $app.AppRoot -Arguments @{
            Owner = $ui.TxtGhOwner.Text.Trim()
            Repo = $ui.TxtGhRepo.Text.Trim()
            Branch = if ($ui.TxtGhBranch.Text.Trim()) { $ui.TxtGhBranch.Text.Trim() } else { 'main' }
            FilePath = $sel.Path
            Token = $tok
            DataRoot = $app.DataRoot
        } -ScriptBlock {
            param($State, $ArgsMap)
            $prof = Get-SMGitHubProfileContent -Owner $ArgsMap.Owner -Repo $ArgsMap.Repo -FilePath $ArgsMap.FilePath -Branch $ArgsMap.Branch -Token $ArgsMap.Token
            $saved = Save-SMProfile -Profile $prof -DataRoot $ArgsMap.DataRoot
            return [PSCustomObject]@{ Name = $prof.name; Path = $saved }
        } -OnComplete {
            param($State)
            & $refreshProfilesList
            & $showNotify "Профіль «$($State.Result.Name)» завантажено з GitHub." 'Success'
        } -OnError {
            param($State)
            & $showNotify "Помилка завантаження профілю: $($State.Error)" 'Error'
        }
    })
    $ui.BtnGhPushProfile.Add_Click({
        if (-not $app.SelectedProfile) { & $showNotify 'Оберіть профіль на вкладці «Профілі».' 'Warning'; return }
        $tok = ''
        try { $t = Get-SMGitHubToken -Target ([string]$app.Settings.github.credentialTarget) -DataRoot $app.DataRoot; if ($t) { $tok = $t } } catch { }
        if ([string]::IsNullOrWhiteSpace($tok)) {
            & $showNotify 'Спершу збережіть GitHub-токен (PAT) із дозволом на запис вмісту репозиторію.' 'Warning'
            return
        }
        $p = $app.SelectedProfile
        $basePath = if ($ui.TxtGhProfilesPath.Text.Trim()) { $ui.TxtGhProfilesPath.Text.Trim().Trim('/') } else { 'profiles' }
        $pPath = "$basePath/$($p.id).json"
        $profName = $p.name
        $null = Start-SMAsyncTask -TaskManager $app.TaskManager -Name "GitHub: відправка $profName" -Group 'gh_push' -AppRoot $app.AppRoot -Arguments @{
            Owner = $ui.TxtGhOwner.Text.Trim()
            Repo = $ui.TxtGhRepo.Text.Trim()
            Branch = if ($ui.TxtGhBranch.Text.Trim()) { $ui.TxtGhBranch.Text.Trim() } else { 'main' }
            FilePath = $pPath
            Profile = $p
            ProfileName = $profName
            Token = $tok
        } -ScriptBlock {
            param($State, $ArgsMap)
            return (Push-SMGitHubProfile -Owner $ArgsMap.Owner -Repo $ArgsMap.Repo -FilePath $ArgsMap.FilePath -Profile $ArgsMap.Profile -Token $ArgsMap.Token -Branch $ArgsMap.Branch)
        } -OnComplete {
            param($State)
            & $showNotify "Профіль «$($State.Context.ProfileName)» відправлено до GitHub." 'Success'
        } -OnError {
            param($State)
            & $showNotify "Помилка відправки в GitHub: $($State.Error)" 'Error'
        }
    })

    # --- Прив'язка Settings: Журнал ---
    $ui.TxtLogSearch.Add_TextChanged({ & $refreshLogsGrid })
    $ui.CmbLogOperation.Add_SelectionChanged({ & $refreshLogsGrid })
    $ui.CmbLogResult.Add_SelectionChanged({ & $refreshLogsGrid })
    $ui.BtnLogRefresh.Add_Click({ & $refreshLogsGrid })
    $ui.BtnLogExport.Add_Click({
        $dlg = New-Object Microsoft.Win32.SaveFileDialog
        $dlg.Filter = 'Текстовий журнал (*.txt)|*.txt'
        $dlg.FileName = "software-manager-log-$((Get-Date).ToString('yyyyMMdd-HHmm')).txt"
        if ($dlg.ShowDialog() -eq $true) {
            try {
                [void](Export-SMLogToTxt -DestinationPath $dlg.FileName -DataRoot $app.DataRoot)
                & $showNotify "Журнал експортовано: $($dlg.FileName)" 'Success'
            } catch { & $showNotify $_.Exception.Message 'Error' }
        }
    })
    $ui.BtnLogClear.Add_Click({
        & $showModal -Title 'Очищення журналу' -Elements @((& $makeText 'Очистити журнал операцій? Поточний файл буде збережено як резервну копію (.bak).' 13 'TextPrimary' 'Normal' 0)) -ConfirmText 'Очистити' -OnConfirm {
            Clear-SMLog -DataRoot $app.DataRoot -CreateBackup
            & $refreshLogsGrid
            & $showNotify 'Журнал очищено (резервну копію створено).' 'Info'
        }
    })

    # --- Початкова ініціалізація UI ---
    & $applyTheme $app.Settings.theme
    & $applyNavigation
    & $refreshStatusBadges
    & $populateCatalogFilters
    & $refreshProfilesList
    & $refreshCatalogGrid
    & $refreshRecoveryBanner
    & $refreshHomeLogs
    & $refreshKpis
    & $loadSettingsIntoUi

    # Коректне завершення фонових потоків при закритті вікна
    $window.Add_Closing({
        $timer.Stop()
        Stop-AllSMAsyncTasks -TaskManager $app.TaskManager -WaitMilliseconds 1500
    })

    [void]$window.ShowDialog()
}
