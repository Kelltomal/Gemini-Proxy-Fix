from pathlib import Path
import re, unittest
class TrayContract(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.s = Path('proxy-recovery-tray.ps1').read_text(encoding='utf-8-sig')
    def test_autorun_interactive_logon_not_periodic(self):
        self.assertIn('New-ScheduledTaskTrigger -AtLogOn', self.s)
        self.assertIn('-LogonType Interactive', self.s)
        self.assertNotRegex(self.s, r'(?i)\bRepetitionInterval\b')
        self.assertNotRegex(self.s, r'(?i)-Schedule\s+MINUTE')
    def test_distinct_existing_dns_task_and_tray_task(self):
        self.assertIn("$taskName = 'AG Unlocker DNS'", self.s)
        self.assertIn("$trayTaskName = 'AG Unlocker Proxy Recovery Tray'", self.s)
    def test_tray_keeps_recovery_manual(self):
        self.assertIn('System.Windows.Forms.NotifyIcon', self.s)
        self.assertIn("Start-TrayAction 'Recover'", self.s)
        self.assertIn("Start-TrayAction 'Check'", self.s)
        self.assertIn("'Install'", self.s)
        self.assertIn("'Tray'", self.s)
        self.assertIn("'Uninstall'", self.s)
    def test_preserves_original_proxy_values(self):
        self.assertIn("$upstream = '127.0.0.1:3067'", self.s)
        self.assertIn("$localProxy = 'http://127.0.0.1:53129'", self.s)
        self.assertIn("Stop-ScheduledTask -TaskName $taskName", self.s)
        self.assertIn("Start-ScheduledTask -TaskName $taskName", self.s)
    def test_nonmutating_check_is_separate(self):
        block = self.s.split('function Invoke-CheckOnly {')[1].split('function New-HealthState {')[0]
        self.assertIn('Get-ProxyProbe',block)
        self.assertNotIn('Stop-ScheduledTask',block)
        self.assertNotIn('WriteAllText',block)
    def test_install_once_and_explicit_recovery_modes(self):
        self.assertIn('Register-ScheduledTask', self.s)
        self.assertIn("switch ($Mode)", self.s)
        self.assertIn("[Threading.Mutex]",self.s)
    def test_owner_resolves_short_qualified_and_sid_forms(self):
        self.assertIn('function Test-CurrentTaskOwner', self.s)
        self.assertIn('Translate([Security.Principal.SecurityIdentifier])', self.s)
        self.assertIn('Test-CurrentTaskOwner $existing.Principal.UserId', self.s)
        self.assertIn('Test-CurrentTaskOwner $candidate.Principal.UserId', self.s)
        self.assertNotIn("$owner -eq $identity.Name -or $owner -eq $ownerSid", self.s)
        self.assertNotIn("KELLTOMAL", self.s.upper())
    def test_legacy_scan_does_not_parse_untrusted_execute_as_path(self):
        block = self.s.split('function Disable-LegacyRecoveryTasks {')[1].split('function Install-Tray {')[0]
        self.assertNotIn('GetFileNameWithoutExtension', block)
        self.assertIn("if ($actions.Count -ne 1)", block)
        self.assertIn("[string]$actions[0].Execute", block)
        self.assertLess(block.index('$arguments -notmatch $pathPattern'), block.index('Test-CurrentTaskOwner'))
    def test_branded_tray_icons_and_name(self):
        self.assertIn("Gemini Proxy Fix", self.s)
        self.assertIn("FromBase64String", self.s)
        self.assertNotIn("[Drawing.SystemIcons]", self.s)
        self.assertTrue(Path('icon.svg').is_file())
        self.assertTrue(Path('icon.ico').is_file())
    def test_about_menu_describes_purpose(self):
        self.assertIn('ⓘ О программе', self.s)
        self.assertIn('Karing', self.s)
        self.assertIn('AI Unlocker DNS', self.s)
        self.assertIn('вручную', self.s)
    def test_left_and_right_click_use_same_menu(self):
        self.assertIn('Add_MouseClick', self.s)
        self.assertIn('MouseButtons]::Left', self.s)
        self.assertIn('$script:tray.ContextMenuStrip = $script:menu',self.s)
        self.assertIn('$script:menu.Show(', self.s)
    def test_menu_has_visual_hierarchy(self):
        self.assertIn('GeminiMenuColors', self.s)
        self.assertIn('ShowImageMargin = $false', self.s)
        self.assertIn('Karing → AI Unlocker', self.s)
        self.assertIn('ToolStripLabel',self.s)
    def test_icon_uses_distinct_full_tile_status_colors(self):
        for file,color in [('icon.svg','#418DFF'),('icon-ok.svg','#23D995'),('icon-warning.svg','#FFC14B')]:
            self.assertIn('fill="'+color+'"', Path(file).read_text())
    def test_gui_launcher_avoids_console_and_tracks_tray_lifetime(self):
        self.assertIn('-OutputType WindowsApplication',self.s)
        self.assertIn('CreateNoWindow = true',self.s)
        self.assertIn('UseShellExecute = false',self.s)
        self.assertIn('child.WaitForExit()',self.s)
        self.assertIn('New-ScheduledTaskAction -Execute $launcherPath',self.s)
        self.assertIn('$legacyAction',self.s)
        self.assertIn('$guiAction',self.s)
        self.assertIn('CreateNoWindow = $true',self.s)
    def test_upstream_is_configurable_in_tray_menu(self):
        self.assertIn('ToolStripTextBox',self.s)
        self.assertIn('Сохранить прокси',self.s)
        self.assertIn('function Normalize-LocalProxy',self.s)
        self.assertIn('proxy-recovery-tray.config.json',self.s)
        self.assertIn('$script:explicitUpstream',self.s)
        self.assertIn('$routeChanged',self.s)
    def test_worker_result_utf8_and_menu_remains_open(self):
        self.assertIn('Get-Content -LiteralPath $script:workerResult -Raw -Encoding UTF8',self.s)
        self.assertIn('Add_Closing',self.s)
        self.assertIn('ToolStripDropDownCloseReason]::ItemClicked',self.s)
        self.assertIn('$eventArgs.Cancel = $true',self.s)
        self.assertIn('$script:statusDetail',self.s)
    def test_help_has_graphical_client_tabs(self):
        self.assertIn('function Show-HelpWindow',self.s)
        self.assertIn('Windows.Forms.Form',self.s)
        self.assertIn('ShowDialog()',self.s)
        self.assertIn('Karing',self.s)
        self.assertIn('Hoss',self.s)
    def test_log_prefers_notepad_plus_plus_live_monitoring(self):
        self.assertIn('function Find-NotepadPlusPlus',self.s)
        self.assertIn('function Open-RecoveryLog',self.s)
        self.assertIn('-multiInst -nosession -monitor',self.s)
        self.assertIn('notepad++.exe',self.s)
        self.assertIn('notepad.exe',self.s)
        self.assertIn('Open-RecoveryLog',self.s)
    def test_github_release_updates_require_user_approval_and_integrity(self):
        self.assertIn('Start-GitHubUpdateCheck',self.s)
        self.assertIn('github-update.ps1',self.s)
        self.assertIn('update-source.json',self.s)
        updater=Path('github-update.ps1').read_text(encoding='utf-8-sig')
        self.assertIn('releases/latest',updater)
        self.assertIn('Show-UpdatePrompt',updater)
        self.assertIn('Get-FileHash',updater)
        self.assertIn('SHA256',updater)
        self.assertIn('WaitForExit',updater)
        self.assertIn('version.json',updater)
        self.assertTrue(Path('.github/workflows/release.yml').is_file())
    def test_ui_language_detected_and_can_be_changed(self):
        for file in ('proxy-recovery-tray.ps1','github-update.ps1'):
            code=Path(file).read_text(encoding='utf-8-sig')
            self.assertIn('CurrentUICulture',code)
            self.assertIn('gemini-ui-language.json',code)
            self.assertIn('function Tr(',code)
        self.assertIn('Refresh-TrayLanguage',self.s)
        self.assertIn("Set-LanguageChoice 'auto'",self.s)
        self.assertIn("Set-LanguageChoice 'en'",self.s)
        self.assertIn("Set-LanguageChoice 'ru'",self.s)
        self.assertIn('Check connection',self.s)
        self.assertIn('Restore proxy',self.s)
    def test_installer_checks_policy_and_requires_explicit_trust(self):
        cmd=Path('Install.cmd').read_text()
        self.assertIn('Get-ExecutionPolicy',cmd)
        self.assertIn('RemoteSigned',cmd)
        self.assertIn('AllSigned',cmd)
        self.assertIn('Restricted',cmd)
        self.assertIn('Zone.Identifier',cmd)
        self.assertIn('Unblock-File -LiteralPath',cmd)
        self.assertIn('Read-Host',cmd)
        self.assertIn('proxy-recovery-tray.ps1',cmd)
        self.assertIn('github-update.ps1',cmd)
        self.assertLess(cmd.index('Read-Host'),cmd.index('Unblock-File -LiteralPath'))
        self.assertNotIn('Set-ExecutionPolicy',cmd)
        self.assertNotIn('-ExecutionPolicy Bypass',cmd)
        self.assertNotIn('-Recurse',cmd)
    def test_install_guides_include_upstream_and_policy(self):
        for file in ('README.md','README.txt'):
            doc=Path(file).read_text(encoding='utf-8-sig')
            self.assertIn('https://github.com/confeden/Antigravity',doc)
            self.assertIn('RemoteSigned',doc)
            self.assertIn('AllSigned',doc)
            self.assertIn('Unblock-File',doc)
        self.assertIn('https://github.com/confeden/Antigravity',self.s)
    def test_auto_recovery_is_opt_in_and_persistent(self):
        self.assertIn('gemini-auto-recovery.json',self.s)
        self.assertIn('function Read-AutoRecoveryEnabled',self.s)
        self.assertIn('function Set-AutoRecoveryEnabled',self.s)
        self.assertIn('$saved.enabled -is [bool]',self.s)
        self.assertIn('return $false',self.s.split('function Read-AutoRecoveryEnabled {')[1].split('function Set-AutoRecoveryEnabled')[0])
        self.assertIn('$script:autoItem.Checked', self.s)
        self.assertIn('Auto-check and repair (1 min)', self.s)
        self.assertIn('$script:menu.ShowCheckMargin = $false',self.s)
        init=self.s.split('function Initialize-MenuStyle')[1].split('function Add-TrayLabel')[0]
        self.assertNotIn('$script:menu.ShowCheckMargin = $true',init)
    def test_auto_timer_runs_only_when_enabled_and_no_workers(self):
        self.assertIn('$script:autoTimer.Interval = 60000',self.s)
        tick=self.s.split('$script:autoTimer.Add_Tick({')[1].split('})',1)[0]
        self.assertIn('$script:autoEnabled',tick)
        self.assertIn('$script:worker',tick)
        self.assertIn('$script:updateWorker',tick)
        self.assertIn("Start-TrayAction 'Auto'",tick)
        self.assertIn('$script:autoTimer.Dispose()',self.s)
    def test_auto_recovery_checks_before_repair_and_skips_unreachable(self):
        self.assertIn('function Invoke-AutoRecovery',self.s)
        auto=self.s.split('function Invoke-AutoRecovery')[1].split('function Invoke-Recovery {')[0]
        self.assertLess(auto.index('Invoke-CheckOnly'),auto.index('Invoke-RepairAndVerify'))
        self.assertIn('$result.ok -or -not $result.repairEligible',auto)
        self.assertIn('Read-AutoRecoveryEnabled',auto)
        self.assertIn("Invoke-Worker 'Auto'",self.s)
        self.assertIn('repairEligible = $repairEligible',self.s)
        self.assertIn("$upstreamOK -and -not $local",self.s)
    def test_auto_checks_use_worker_and_do_not_spam_notifications(self):
        self.assertIn("$script:workerAction -eq 'Auto'",self.s)
        self.assertIn('-not $quiet -and -not $script:menu.Visible',self.s)
        self.assertIn("elseif ($action -eq 'Auto') { $result = Invoke-AutoRecovery $health }",self.s)
    def test_auto_checkbox_is_inline_and_refreshes_when_toggled(self):
        self.assertIn('function Refresh-AutoCheckbox',self.s)
        self.assertIn('protected override void OnRenderItemText(ToolStripItemTextRenderEventArgs e)',self.s)
        self.assertIn('GeminiAutoRecovery',self.s)
        self.assertIn('DrawAutoCheckbox(e.Graphics, box, menuItem.Checked)',self.s)
        self.assertIn('RectangleF box',self.s)
        self.assertIn('e.TextRectangle = new Rectangle',self.s)
        self.assertIn('$script:autoItem.Text = Tr',self.s)
        self.assertNotIn("'☑'",self.s)
        self.assertNotIn("'☐'",self.s)
        setter=self.s.split('function Set-AutoRecoveryEnabled')[1].split('function Write-RecoveryLog')[0]
        self.assertIn('Refresh-AutoCheckbox',setter)
        lang=self.s.split('function Refresh-TrayLanguage')[1].split('function Set-LanguageChoice')[0]
        self.assertIn('Refresh-AutoCheckbox',lang)
        self.assertIn('$script:languageItem.DropDown.ShowCheckMargin = $false',self.s)
        self.assertIn('$script:languageItem.DropDown.ShowImageMargin = $false',self.s)
    def test_auto_checkbox_is_centered_on_text_rectangle(self):
        self.assertIn('text.Top + (text.Height - size) / 2f',self.s)
        self.assertNotIn('(menuItem.Height - size) / 2f',self.s)
    def test_diagnostics_store_http_latency_and_individual_stage_states(self):
        for label in ('Get-ProxyProbe','upstreamListener','upstreamCode','upstreamMs','serviceState','agListener','googleCode','googleMs','checkedAt'):
            self.assertIn(label,self.s)
        self.assertIn('%{http_code}|%{time_total}',self.s)
        self.assertIn('function Show-DiagnosticsWindow',self.s)
        self.assertIn('Diagnostics and statistics',self.s)
    def test_repair_backoff_persists_and_only_notifies_on_state_change(self):
        for label in ('gemini-proxy-health.json','nextRepairAt','failedRepairCount','lastFailureAt','repairAttempts','successfulRecoveries','outages','Update-HealthState'):
            self.assertIn(label,self.s)
        self.assertIn('Get-RepairDelaySeconds',self.s)
        self.assertIn('$res.notify',self.s)
        self.assertIn('Invoke-HealthOperation',self.s)
    def test_windows_behavior_checks_gate_release(self):
        self.assertTrue(Path('test_windows.ps1').is_file())
        workflow=Path('.github/workflows/release.yml').read_text()
        self.assertIn('runs-on: windows-latest',workflow)
        self.assertIn('test_windows.ps1',workflow)
        self.assertIn('needs: windows-checks',workflow)
        self.assertIn("startsWith(github.ref, 'refs/tags/v')",workflow)
    def test_only_critical_notifications_once_per_outage(self):
        self.assertIn('criticalNotified = $false',self.s)
        self.assertIn('$saved.criticalNotified -is [bool]',self.s)
        self.assertIn('$health.failedRepairCount -ge 3',self.s)
        self.assertIn('-not $health.criticalNotified',self.s)
        self.assertIn("$script:workerAction -eq 'Auto' -and $res.notify",self.s)
        self.assertIn('[bool]$quiet = $true',self.s)
        self.assertEqual(self.s.count('ShowBalloonTip(4000)'), 1)
    def test_network_change_checks_are_coalesced_and_opt_in(self):
        self.assertIn("function Update-NetworkCheck",self.s)
        self.assertIn("NetworkAddressChanged",self.s)
        self.assertIn("PowerModeChanged",self.s)
        self.assertIn("GeminiNetworkWatcher]::Consume()",self.s)
        self.assertIn("$script:networkTimer.Dispose()",self.s)
    def test_proxy_profiles_preserve_legacy_selection(self):
        self.assertIn("function Read-ProxyProfiles",self.s)
        self.assertIn("function Save-ProxyProfile",self.s)
        self.assertIn("function Select-ProxyProfile",self.s)
        self.assertIn("$script:profileItem.DropDownItems",self.s)
    def test_history_records_checks_and_seven_day_buckets(self):
        for name in ("function Write-HistorySample", "function Get-HistoryBuckets", "function Show-HistoryWindow", "gemini-proxy-history", "Write-HistorySample $result"):
            self.assertIn(name,self.s)
    def test_safe_ip_lookup_and_export(self):
        for name in ("function Convert-TraceResponse", "function Invoke-RouteProbe", "function Show-RouteWindow", "function New-RedactedReport", "cdn-cgi/trace", "Clipboard]::SetText"):
            self.assertIn(name,self.s)
    def test_repair_blocks_incompatible_settings_and_conflicts(self):
        self.assertIn("function Get-CompatibilityStatus",self.s)
        self.assertIn("function Get-PortOwners",self.s)
        block=self.s.split("function Invoke-Recovery {")[1].split("function Test-CurrentTaskOwner")[0]
        self.assertLess(block.index("Get-CompatibilityStatus"),block.index("Stop-ScheduledTask"))
        self.assertIn("function Get-NextAction",self.s)
    def test_rollback_and_system_appearance(self):
        updater=Path('github-update.ps1').read_text(encoding='utf-8-sig')
        self.assertIn("function Get-PreviousStableRelease",updater)
        self.assertIn("Rollback",updater)
        self.assertIn("function Get-WindowsTheme",self.s)
        self.assertIn("SetProcessDpiAwarenessContext",self.s)
        self.assertIn("function Apply-WindowTheme",self.s)
    def test_v2_health_budget_and_watchdog(self):
        for label in ("function Get-AutoRepairBudget", "autoRepairTimes", "outageStartedAt", "lastOutageSeconds", "function Get-WorkerTimeoutAction", "Add_BalloonTipClicked"):
            self.assertIn(label,self.s)
    def test_v2_dashboard_integrity_and_setup(self):
        for label in ("function Show-Dashboard", "function Get-InstallIntegrity", "function Wait-TrayReady", "function Show-Onboarding", "function Get-FilteredEvents"):
            self.assertIn(label,self.s)
        self.assertTrue(Path('installer.cs').is_file())
        self.assertIn('GeminiProxyFixPayload',Path('installer.cs').read_text(encoding='utf-8-sig'))
    def test_v2_skip_exact_version(self):
        updater=Path('github-update.ps1').read_text(encoding='utf-8-sig')
        self.assertIn("function Test-SkippedVersion",updater)
        self.assertIn("gemini-update-skip.json",updater)
        self.assertIn("Skip this version",updater)
    def test_default_restricted_policy_requires_local_consent(self):
        launcher=Path('launcher.cs').read_text(encoding='utf-8-sig')
        setup=Path('installer.cs').read_text(encoding='utf-8-sig')
        cmd=Path('Install.cmd').read_text(encoding='utf-8-sig')
        for source in (launcher,setup):
            self.assertIn('ClassifyPolicy',source)
            self.assertIn('Get-ExecutionPolicy -List',source)
            self.assertIn('gemini-default-policy-consent.txt',source)
            self.assertIn('-ExecutionPolicy RemoteSigned',source)
            self.assertNotIn('-ExecutionPolicy Bypass',source)
        self.assertIn('-AllowDefaultPolicy',cmd)
        self.assertIn('function Test-DefaultScopeConsent',self.s)
        self.assertIn('Get-ExecutionPolicy -Scope Process',self.s)
if __name__ == '__main__': unittest.main()
