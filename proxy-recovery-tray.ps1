# Gemini Proxy Fix — Windows PowerShell 5.1 / Windows 11
# Install registers this file for the current user's interactive logon, with optional automatic repair inside the tray.
[CmdletBinding()]
param(
    [ValidateSet('Install','Tray','Check','Recover','Auto','Route','Uninstall','McpStatus','McpCheck','McpRecover')]
    [string]$Mode = 'Install',
    [string]$ResultFile = '',
    [switch]$AllowDefaultPolicy
)
$ErrorActionPreference = 'Stop'
$appName = 'Gemini Proxy Fix'
$appVersion = '2.0.1'
$githubConfigPath = Join-Path (Join-Path $env:LOCALAPPDATA 'AGUnlocker') 'proxy-recovery-tray.github.json'
$appTooltip = 'Gemini Proxy Fix | HTTP proxy + AI Unlocker'
if ($env:OS -ne 'Windows_NT') { throw 'Windows is required.' }
$root = Join-Path $env:LOCALAPPDATA 'AGUnlocker'
$installedScript = Join-Path $root 'proxy-recovery-tray.ps1'
$launcherPath = Join-Path $root 'gemini-proxy-fix-launcher.exe'
$configPath = Join-Path $root 'proxy-recovery-tray.config.json'
$autoPath = Join-Path $root 'gemini-auto-recovery.json'
$healthPath = Join-Path $root 'gemini-proxy-health.json'
$installManifestPath = Join-Path $root 'gemini-install-manifest.json'
$readyPath = Join-Path $root 'gemini-tray-ready.json'
$onboardingPath = Join-Path $root 'gemini-onboarding.json'
$policyConsentPath = Join-Path $root 'gemini-default-policy-consent.txt'
$mcpSettingsPath=Join-Path $root 'gemini-mcp.json'
$mcpKeyPath=Join-Path $root 'gemini-mcp.key'
$mcpAdapterPath=Join-Path $root 'gemini-proxy-mcp.ps1'
$script:mcpCall=$false
$historyPath = Join-Path $root 'gemini-proxy-history'
$taskName = 'AG Unlocker DNS'
$trayTaskName = 'AG Unlocker Proxy Recovery Tray'
$upstream = '127.0.0.1:3067'
$script:explicitUpstream = $false
$script:configError = ''
$localProxy = 'http://127.0.0.1:53129'
$endpoint = 'https://daily-cloudcode-pa.googleapis.com/v1internal:loadCodeAssist'
$utf8 = New-Object System.Text.UTF8Encoding($false)
$windowsPS = Join-Path $env:WINDIR 'System32\WindowsPowerShell\v1.0\powershell.exe'
$identity = [Security.Principal.WindowsIdentity]::GetCurrent()
$ownerSid = $identity.User.Value
$taskPath = '\'



$languagePath = Join-Path $root 'gemini-ui-language.json'
$script:languageChoice = 'auto'
$script:uiLanguage = 'en'
function Read-UiLanguage {
    $script:languageChoice = 'auto'
    try {
        if (Test-Path -LiteralPath $languagePath) {
            $saved = Get-Content -LiteralPath $languagePath -Raw -Encoding UTF8 | ConvertFrom-Json
            if ($saved.language -in @('auto','en','ru')) { $script:languageChoice = [string]$saved.language }
        }
    } catch {}
    $script:uiLanguage = if ($script:languageChoice -eq 'auto') {
        if ([Globalization.CultureInfo]::CurrentUICulture.TwoLetterISOLanguageName -eq 'ru') { 'ru' } else { 'en' }
    } else { $script:languageChoice }
}
function Tr([string]$russian,[string]$english) {
    if ($script:uiLanguage -eq 'ru') { return $russian }
    return $english
}
Read-UiLanguage

function Normalize-LocalProxy([string]$value) {
    $value = $value.Trim()
    if ($value -match '^\d{1,5}$') { $value = '127.0.0.1:' + $value }
    if ($value -notmatch '^(?:http://)?(?:127\.0\.0\.1|localhost):(\d{1,5})/?$') {
        throw (Tr 'Укажи локальный HTTP-прокси: 127.0.0.1:порт.' 'Enter a local HTTP proxy: 127.0.0.1:port.')
    }
    $port = [int]$Matches[1]
    if ($port -lt 1 -or $port -gt 65535 -or $port -in @(53129,53130)) {
        throw (Tr 'Некорректный порт. 53129 и 53130 заняты AI Unlocker.' 'Invalid port. Ports 53129 and 53130 are reserved by AI Unlocker.')
    }
    return ('127.0.0.1:' + $port)
}
function New-ProxyProfiles {
    return [pscustomobject]@{ schema=2; active='karing'; upstream='127.0.0.1:3067'; profiles=[pscustomobject]@{karing='127.0.0.1:3067'; hoss=''; custom=''} }
}
function Read-ProxyProfiles {
    $profiles = New-ProxyProfiles
    if (-not (Test-Path -LiteralPath $configPath)) { return $profiles }
    $saved = Get-Content -LiteralPath $configPath -Raw -Encoding UTF8 | ConvertFrom-Json
    $selected = Normalize-LocalProxy ([string]$saved.upstream)
    if ($saved.schema -eq 2) {
        if ($saved.active -notin @('karing','hoss','custom')) { throw 'Invalid profile' }
        foreach ($id in @('karing','hoss','custom')) {
            if ($saved.profiles.$id) { $profiles.profiles.$id = Normalize-LocalProxy ([string]$saved.profiles.$id) }
            else { $profiles.profiles.$id = '' }
        }
        $activeId = [string]$saved.active
        if ($profiles.profiles.$activeId -ne $selected) { throw 'Invalid selected profile' }
        $profiles.active = [string]$saved.active
    } elseif ($selected -ne $profiles.upstream) {
        $profiles.active = 'custom'
        $profiles.profiles.custom = $selected
    }
    $profiles.upstream = $selected
    return $profiles
}
function Read-ProxySelection {
    $script:configError = ''
    $script:explicitUpstream = $false
    $script:upstream = '127.0.0.1:3067'
    $script:proxyProfiles = New-ProxyProfiles
    if (Test-Path -LiteralPath $configPath) {
        try {
            $script:proxyProfiles = Read-ProxyProfiles
            $script:upstream = $script:proxyProfiles.upstream
            $script:explicitUpstream = $true
        } catch { $script:configError = (Tr 'Не удалось прочитать настройку HTTP-прокси. Сохрани корректный адрес в меню.' 'Cannot read the HTTP proxy setting. Save a valid address in the menu.') }
    }
}
function Save-ProxyProfile([ValidateSet('karing','hoss','custom')][string]$id,[string]$value) {
    $selected = Normalize-LocalProxy $value
    try { $profiles = Read-ProxyProfiles } catch { $profiles = New-ProxyProfiles }
    $profiles.profiles.$id = $selected
    $profiles.active = $id
    $profiles.upstream = $selected
    $tmp = $configPath + '.tmp'
    [IO.File]::WriteAllText($tmp, ($profiles | ConvertTo-Json -Depth 4 -Compress), $utf8)
    if (Test-Path -LiteralPath $configPath) {
        [IO.File]::Replace($tmp, $configPath, ($configPath + '.previous'))
    } else { [IO.File]::Move($tmp,$configPath) }
    Read-ProxySelection
    return $selected
}
function Save-ProxySelection([string]$value) {
    return (Save-ProxyProfile $script:proxyProfiles.active $value)
}

function Read-AutoRecoveryEnabled {
    try {
        if (Test-Path -LiteralPath $autoPath) {
            $saved = Get-Content -LiteralPath $autoPath -Raw -Encoding UTF8 | ConvertFrom-Json
            if ($saved.enabled -is [bool]) { return $saved.enabled }
        }
    } catch {}
    return $false
}
function Set-AutoRecoveryEnabled([bool]$enabled) {
    $tmp = $autoPath + '.tmp'
    [IO.File]::WriteAllText($tmp, (@{enabled=$enabled} | ConvertTo-Json -Compress), $utf8)
    if (Test-Path -LiteralPath $autoPath) {
        [IO.File]::Replace($tmp, $autoPath, ($autoPath + '.previous'))
    } else { [IO.File]::Move($tmp,$autoPath) }
    $script:autoEnabled = Read-AutoRecoveryEnabled
    Refresh-AutoCheckbox
    if ($script:autoEnabled) {
        $script:autoTimer.Start()
        if ($null -eq $script:worker -and $null -eq $script:updateWorker) { Start-TrayAction 'Auto' }
    } else { $script:autoTimer.Stop() }
}

function Write-RecoveryLog([string]$message) {
    $log = Join-Path $root 'proxy-recovery.log'
    if ((Test-Path -LiteralPath $log) -and (Get-Item -LiteralPath $log).Length -gt 131072) {
        Move-Item -LiteralPath $log -Destination (Join-Path $root 'proxy-recovery.previous.log') -Force
    }
    Add-Content -LiteralPath $log -Value ('{0:yyyy-MM-dd HH:mm:ss} {1}' -f (Get-Date), $message) -Encoding UTF8
}
function Get-ProxyProbe([string]$proxy) {
    # Never use the response body or credentials. Force the specified localhost proxy.
    $raw = & curl.exe -q -s --proxy $proxy --noproxy 'no-proxy.invalid' --connect-timeout 4 --max-time 8 -o NUL -w '%{http_code}|%{time_total}' -X POST -H 'Content-Type: application/json' --data '{}' $endpoint
    $exitCode = $LASTEXITCODE
    $status = 0; $millis = $null
    if ([string]$raw -match '^(\d{3})\|(\d+(?:\.\d+)?)$') {
        $status = [int]$Matches[1]
        if ($exitCode -eq 0 -and $status -gt 0) {
            $millis = [int][Math]::Round([double]::Parse($Matches[2], [Globalization.CultureInfo]::InvariantCulture) * 1000)
        }
    }
    return [pscustomobject]@{ ok = ($exitCode -eq 0 -and $status -eq 401); code = $status; ms = $millis }
}
function Test-Proxy([string]$proxy) { return (Get-ProxyProbe $proxy).ok }
function Test-Port([int]$port) {
    $listener = Get-NetTCPConnection -State Listen -LocalAddress '127.0.0.1' -LocalPort $port -ErrorAction SilentlyContinue
    return [bool]($listener | Where-Object { (Get-Process -Id $_.OwningProcess -ErrorAction SilentlyContinue).ProcessName -eq 'ag_dns' })
}
function Test-UpstreamListener([int]$port) {
    return [bool](Get-NetTCPConnection -State Listen -LocalPort $port -ErrorAction SilentlyContinue |
        Where-Object { $_.LocalAddress -in @('127.0.0.1','0.0.0.0','::','::1') })
}
function Get-DnsTaskState {
    try { return [string](Get-ScheduledTask -TaskName $taskName -ErrorAction Stop).State }
    catch { return 'Missing' }
}
function Test-SettingsSchema($settings) {
    if ($null -eq $settings -or $settings -is [array] -or $settings -is [string]) { return $false }
    $fields = @($settings.PSObject.Properties.Name)
    foreach ($name in @('own_proxy','own_proxy_enabled','custom_dns')) {
        if ($name -notin $fields) { return $false }
    }
    if ($null -ne $settings.own_proxy -and $settings.own_proxy -isnot [string]) { return $false }
    if ($settings.own_proxy_enabled -isnot [bool]) { return $false }
    if ($null -ne $settings.custom_dns -and $settings.custom_dns -isnot [string]) { return $false }
    if ('own_proxy_at' -in $fields -and $null -ne $settings.own_proxy_at -and $settings.own_proxy_at -isnot [int] -and $settings.own_proxy_at -isnot [long]) { return $false }
    return $true
}
function Get-CompatibilityStatus {
    try {
        $settings = Get-Content -LiteralPath (Join-Path $root 'settings.json') -Raw -Encoding UTF8 | ConvertFrom-Json
        if (Test-SettingsSchema $settings) { return 'compatible' }
        return 'unknown_schema'
    } catch { return 'unreadable' }
}
function Get-PortOwners([int]$port) {
    foreach ($listener in @(Get-NetTCPConnection -State Listen -LocalPort $port -ErrorAction SilentlyContinue | Where-Object {$_.LocalAddress -in @('127.0.0.1','0.0.0.0','::','::1')} | Sort-Object OwningProcess -Unique)) {
        $process = Get-Process -Id $listener.OwningProcess -ErrorAction SilentlyContinue
        if ($process) { [pscustomobject]@{port=$port;pid=[int]$listener.OwningProcess;name=[string]$process.ProcessName} }
    }
}
function Get-ConflictingOwners {
    foreach ($port in @(53129,53130)) {
        Get-PortOwners $port | Where-Object { $_.name -ne 'ag_dns' }
    }
}
function Get-NextAction($diagnostic) {
    if (-not $diagnostic) { return (Tr 'Открой журнал и повтори проверку.' 'Open the log and retry the check.') }
    switch ($diagnostic.state) {
        'healthy' { Tr 'Действий не требуется.' 'No action needed.' }
        'upstream' { Tr 'Подключи VPN, проверь HTTP/mixed-порт и выбранный профиль.' 'Connect the VPN; check its HTTP/mixed port and selected profile.' }
        'service' { if ($diagnostic.serviceState -ne 'Running') { Tr 'Запусти AI Unlocker и повтори проверку.' 'Start AI Unlocker and check again.' } else { Tr 'Проверь слушатель AI Unlocker; затем попробуй восстановить прокси.' 'Inspect the AI Unlocker listener, then try Restore proxy.' } }
        'api' { Tr 'Проверь доступность Google через VPN и попробуй восстановление.' 'Check Google via VPN, then try Restore proxy.' }
        'mismatch' { Tr 'Сверь выбранный профиль и нажми «Восстановить прокси».' 'Verify the selected profile and choose Restore proxy.' }
        'config' { Tr 'Сохрани корректный локальный HTTP/mixed-прокси в меню.' 'Save a valid local HTTP/mixed proxy in the menu.' }
        'compatibility' { Tr 'Не меняй настройки автоматически. Обнови Fix или приложи обезличенный отчёт к issue.' 'Do not change settings automatically. Update Fix or attach a redacted report to an issue.' }
        'conflict' { Tr 'Проверь указанный конфликтующий процесс; освободи порт штатно. Fix не завершает процессы.' 'Inspect the conflicting process and release the port normally. Fix never terminates processes.' }
        default { Tr 'Открой журнал и повтори проверку.' 'Open the log and retry the check.' }
    }
}

function New-Result([bool]$ok, [string]$message, [bool]$repairEligible = $false, $diagnostic = $null) {
    return [pscustomobject]@{ ok = $ok; message = $message; repairEligible = $repairEligible; diagnostic = $diagnostic
        repairAttempted = $false; repairSucceeded = $false; beforeState = ''; notify = $false }
}
function New-Diagnostic {
    return [pscustomobject]@{ checkedAt = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds(); upstreamAddress = $upstream
        upstreamListener = $false; upstreamOk = $false; upstreamCode = 0; upstreamMs = $null
        serviceState = 'Unknown'; agListener = $false; googleOk = $false; googleCode = 0; googleMs = $null
        configurationMatches = $null; compatibility='unknown'; portOwners=@(); conflicts=@(); state = 'unknown' }
}
function Invoke-CheckOnly {
    $diag = New-Diagnostic
    if ($script:configError) { $diag.state = 'config'; return (New-Result $false $script:configError $false $diag) }
    $diag.upstreamListener = Test-UpstreamListener ([int]($upstream.Split(':')[-1]))
    $external = Get-ProxyProbe ('http://' + $upstream)
    $diag.upstreamOk = $external.ok; $diag.upstreamCode = $external.code; $diag.upstreamMs = $external.ms
    $diag.serviceState = Get-DnsTaskState
    $diag.agListener = Test-Port 53129
    $diag.compatibility = Get-CompatibilityStatus
    $diag.portOwners = @(Get-PortOwners ([int]($upstream.Split(':')[-1]))) + @(Get-PortOwners 53129) + @(Get-PortOwners 53130)
    $diag.conflicts = @($diag.portOwners | Where-Object { $_.port -in @(53129,53130) -and $_.name -ne 'ag_dns' })
    if ($diag.agListener) {
        $internal = Get-ProxyProbe $localProxy
        $diag.googleOk = $internal.ok; $diag.googleCode = $internal.code; $diag.googleMs = $internal.ms
    }
    if ($diag.conflicts.Count -gt 0) {
        $diag.state = 'conflict'
        return (New-Result $false (Tr 'Конфликт порта AI Unlocker. Настройки не изменены.' 'AI Unlocker port conflict. Settings were not changed.') $false $diag)
    }
    if ($diag.compatibility -ne 'compatible') {
        $diag.state = 'compatibility'
        return (New-Result $false (Tr 'Формат настроек AI Unlocker не подтверждён. Восстановление заблокировано.' 'AI Unlocker settings format could not be verified. Repair is blocked.') $false $diag)
    }
    $upstreamOK = $diag.upstreamOk
    $local = $diag.agListener -and $diag.googleOk
    if ($script:explicitUpstream -and $upstreamOK -and $local) {
        try {
            $current = Get-Content -LiteralPath (Join-Path $root 'settings.json') -Raw -Encoding UTF8 | ConvertFrom-Json
            $configured = Normalize-LocalProxy ([string]$current.own_proxy)
            $upstreamFile = Join-Path $root 'upstream.txt'
            $diag.configurationMatches = ($configured -eq $upstream -and $current.own_proxy_enabled -and
                (Test-Path -LiteralPath $upstreamFile) -and (Get-Content -LiteralPath $upstreamFile -Raw).Trim() -eq $upstream)
        } catch { $diag.configurationMatches = $false }
        if (-not $diag.configurationMatches) {
            $diag.state = 'mismatch'
            return (New-Result $false (Tr 'AI Unlocker использует другой маршрут или настройки не подтверждены.' 'AI Unlocker is using a different route or its configuration could not be verified.') ($diag.serviceState -eq 'Running') $diag)
        }
    }
    if (-not $upstreamOK) {
        $diag.state = 'upstream'
        $message = Tr 'Внешний HTTP-прокси недоступен. Настройки не изменены.' 'The upstream HTTP proxy is unreachable. Settings were not changed.'
    } elseif (-not $diag.agListener) {
        $diag.state = 'service'
        $message = if ($diag.serviceState -eq 'Running') { Tr 'Служба AI Unlocker запущена, но порт 53129 не слушает.' 'AI Unlocker service is running, but port 53129 is not listening.' } else { Tr 'AI Unlocker не запущен или порт 53129 недоступен.' 'AI Unlocker is stopped or port 53129 is unavailable.' }
    } elseif (-not $local) {
        $diag.state = 'api'
        $message = Tr 'AI Unlocker слушает порт, но Google API не отвечает ожидаемым HTTP 401.' 'AI Unlocker is listening, but the Google API did not return the expected HTTP 401.'
    } else {
        $diag.state = 'healthy'
        $message = (Tr 'Маршрут доступен; Google HTTP 401, ' 'Route reachable; Google HTTP 401, ') + $diag.googleMs + ' ms.'
    }
    return (New-Result ($upstreamOK -and $local) $message ($upstreamOK -and -not $local -and $diag.serviceState -eq 'Running') $diag)
}
function New-HealthState {
    return [pscustomobject]@{ schema = 1; checks = [long]0; outages = [long]0; repairAttempts = [long]0
        successfulRecoveries = [long]0; failedRepairCount = [int]0; criticalNotified = $false; lastState = 'unknown'
        lastCheckAt = [long]0; lastFailureAt = [long]0; lastRecoveryAt = [long]0; nextRepairAt = [long]0
        lastDiagnostic = $null; autoRepairTimes=@(); outageStartedAt=[long]0; lastOutageSeconds=[long]0; closedOutages=[long]0; totalOutageSeconds=[long]0 }
}
function Read-HealthState {
    $health = New-HealthState
    try {
        if (Test-Path -LiteralPath $healthPath) {
            $saved = Get-Content -LiteralPath $healthPath -Raw -Encoding UTF8 | ConvertFrom-Json
            if ($saved.schema -eq 1) {
                foreach ($key in @('checks','outages','repairAttempts','successfulRecoveries','lastCheckAt','lastFailureAt','lastRecoveryAt','nextRepairAt','outageStartedAt','lastOutageSeconds','closedOutages','totalOutageSeconds')) {
                    $health.$key = [Math]::Max([long]0,[long]$saved.$key)
                }
                $health.failedRepairCount = [int][Math]::Min(4,[Math]::Max(0,[int]$saved.failedRepairCount))
                if ($saved.criticalNotified -is [bool]) { $health.criticalNotified = $saved.criticalNotified }
                if ($saved.lastState -in @('unknown','healthy','config','upstream','service','api','mismatch','compatibility','conflict')) { $health.lastState = [string]$saved.lastState }
                $health.lastDiagnostic = $saved.lastDiagnostic
                $health.autoRepairTimes = @(Get-AutoRepairBudget $saved.autoRepairTimes ([DateTimeOffset]::UtcNow.ToUnixTimeSeconds()))
            }
        }
    } catch { return (New-HealthState) }
    return $health
}
function Write-HealthState($health) {
    $tmp = $healthPath + '.tmp'
    [IO.File]::WriteAllText($tmp, ($health | ConvertTo-Json -Depth 8 -Compress), $utf8)
    if (Test-Path -LiteralPath $healthPath) { [IO.File]::Replace($tmp,$healthPath,($healthPath+'.previous')) }
    else { [IO.File]::Move($tmp,$healthPath) }
}
function Get-RepairDelaySeconds([int]$failedCount) {
    return [int][Math]::Min(900, (60 * [Math]::Pow(2,[Math]::Max(1,[Math]::Min(4,$failedCount)))))
}
function Get-AutoRepairBudget($timestamps,[long]$now) {
    foreach ($time in @($timestamps | Where-Object {$_} | Sort-Object)) {
        try { $t=[long]$time; if ($t -gt ($now-3600) -and $t -le $now) { $t } } catch {}
    }
}
function Update-OutageDuration($health,$result,[long]$now) {
    $before=if ($result.beforeState) { $result.beforeState } else {$result.diagnostic.state}
    $final=$result.diagnostic.state
    if ($health.outageStartedAt -eq 0 -and ($before -notin @('healthy','unknown') -or $final -notin @('healthy','unknown'))) {
        $start=if ($result.beforeCheckedAt -gt 0 -and $result.beforeCheckedAt -le $now) {[long]$result.beforeCheckedAt} else {$now}
        $health.outageStartedAt=$start
    }
    if ($health.outageStartedAt -gt 0 -and $final -eq 'healthy') {
        $duration=[Math]::Max([long]0,($now-$health.outageStartedAt))
        $health.lastOutageSeconds=$duration
        $health.totalOutageSeconds += $duration; $health.closedOutages++
        $health.outageStartedAt=[long]0
    }
}

function Update-HealthState($health, $result, [long]$now, [bool]$automatic = $false) {
    if (-not $result.diagnostic) { return }
    $state = [string]$result.diagnostic.state
    $previous = [string]$health.lastState
    $first = if ($result.beforeState) { [string]$result.beforeState } else { $state }
    $knownFailure = $previous -notin @('unknown','healthy')
    $initialFailure = $first -notin @('unknown','healthy')
    $finalFailure = $state -notin @('unknown','healthy')
    $health.checks++
    Update-OutageDuration $health $result $now
    if ((-not $knownFailure -and ($initialFailure -or $finalFailure)) -or ($first -eq 'healthy' -and $finalFailure -and $knownFailure)) {
        $health.outages++
        $health.lastFailureAt = $now
    }
    if ($result.repairAttempted) {
        $health.repairAttempts++
        if ($result.repairSucceeded -and $initialFailure -and $state -eq 'healthy') {
            $health.successfulRecoveries++
            $health.lastRecoveryAt = $now
        }
        if (-not $result.repairSucceeded -and $state -ne 'healthy') {
            $health.failedRepairCount = [Math]::Min(4, ($health.failedRepairCount + 1))
            $health.nextRepairAt = $now + (Get-RepairDelaySeconds $health.failedRepairCount)
        }
    }
    if ($state -eq 'healthy') {
        $health.failedRepairCount = 0; $health.nextRepairAt = [long]0; $health.criticalNotified = $false
    }
    # Routine outages and recoveries stay silent. Alert once only if three repairs
    # failed and the confirmed upstream is healthy, and the local route is still broken.
    $result.notify = $false
    if ($automatic -and $result.repairAttempted -and -not $result.repairSucceeded -and
        -not $result.ok -and $result.diagnostic.upstreamOk -and $result.diagnostic.serviceState -eq 'Running' -and
        $state -in @('service','api','mismatch') -and $health.failedRepairCount -ge 3 -and -not $health.criticalNotified) {
        $result.notify = $true
        $health.criticalNotified = $true
        $result.message = (Tr 'Длительный сбой: три попытки восстановления не помогли. ' 'Persistent outage: three repair attempts failed. ') + $result.message
    }
    $health.lastCheckAt = $now
    $health.lastState = $state
    $health.lastDiagnostic = $result.diagnostic
}
function Invoke-RepairAndVerify($before) {
    try { $repair = Invoke-Recovery }
    catch { $repair = New-Result $false ((Tr 'Ошибка восстановления: ' 'Repair error: ') + $_.Exception.Message) }
    try { $after = Invoke-CheckOnly }
    catch {
        $unknown = New-Diagnostic
        $after = New-Result $false ((Tr 'Не удалось повторить проверку: ' 'Could not verify the repair: ') + $_.Exception.Message) $false $unknown
    }
    $after.repairAttempted = $true
    $after.beforeState = [string]$before.diagnostic.state
    $after | Add-Member -NotePropertyName beforeCheckedAt -NotePropertyValue ([long]$before.diagnostic.checkedAt) -Force
    $after.repairSucceeded = ($repair.ok -and $after.ok)
    if ($after.repairSucceeded) { $after.message = $repair.message }
    elseif (-not $repair.ok -and -not $after.ok) { $after.message = $repair.message }
    return $after
}
function Invoke-AutoRecovery($health) {
    if (-not (Read-AutoRecoveryEnabled)) { return (New-Result $true (Tr 'Автопроверка отключена.' 'Automatic checks disabled.')) }
    $result = Invoke-CheckOnly
    # Never repair a healthy connection, missing upstream or stopped DNS service.
    if ($result.ok -or -not $result.repairEligible) { return $result }
    $now = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds()
    if ($health.nextRepairAt -gt $now) {
        $when = [DateTimeOffset]::FromUnixTimeSeconds($health.nextRepairAt).LocalDateTime.ToString('HH:mm')
        $result.message += (Tr ' Следующая попытка после ' ' Next repair after ') + $when + '.'
        return $result
    }
    if (-not (Read-AutoRecoveryEnabled)) { return $result }
    $health.autoRepairTimes = @(Get-AutoRepairBudget $health.autoRepairTimes $now)
    if ($health.autoRepairTimes.Count -ge 3) {
        $result.message += (Tr ' Лимит: три автовосстановления за час. Проверки продолжаются.' ' Limit: three automatic repairs per hour. Checks continue.')
        return $result
    }
    $health.autoRepairTimes += $now
    $health.nextRepairAt = $now + (Get-RepairDelaySeconds ($health.failedRepairCount + 1))
    $health.lastDiagnostic = $result.diagnostic
    try { Write-HealthState $health }
    catch {
        $result.message += (Tr ' Автовосстановление отложено: не удалось сохранить интервал повтора.' ' Auto repair postponed: could not save the retry interval.')
        return $result
    }
    return (Invoke-RepairAndVerify $result)
}
function New-HistorySample($result,[long]$now) {
    $initial = if ($result.beforeState) { [string]$result.beforeState } else { [string]$result.diagnostic.state }
    $final = [string]$result.diagnostic.state
    $ms = if ($result.diagnostic.googleOk -and $null -ne $result.diagnostic.googleMs) { [int]$result.diagnostic.googleMs } else { $null }
    return [pscustomobject]@{ at=$now; state=$initial; final=$final; ms=$ms; repaired=[bool]$result.repairSucceeded }
}
function Write-HistorySample($result,[long]$now) {
    if (-not $result.diagnostic) { return }
    [void][IO.Directory]::CreateDirectory($historyPath)
    $day = [DateTimeOffset]::FromUnixTimeSeconds($now).UtcDateTime
    $file = Join-Path $historyPath ($day.ToString('yyyy-MM-dd') + '.jsonl')
    if (-not (Test-Path -LiteralPath $file) -or (Get-Item -LiteralPath $file).Length -lt 2097152) {
        $line = (New-HistorySample $result $now | ConvertTo-Json -Compress) + [Environment]::NewLine
        [IO.File]::AppendAllText($file,$line,$utf8)
    }
    $oldest = $day.Date.AddDays(-7).ToString('yyyy-MM-dd')
    foreach ($old in @(Get-ChildItem -LiteralPath $historyPath -File -Filter '*.jsonl' -ErrorAction SilentlyContinue)) {
        if ($old.BaseName -match '^\d{4}-\d{2}-\d{2}$' -and [string]::CompareOrdinal($old.BaseName,$oldest) -lt 0) {
            Remove-Item -LiteralPath $old.FullName -ErrorAction SilentlyContinue
        }
    }
}
function Read-HistorySamples([long]$now,[int]$hours) {
    $cutoff = $now - $hours * 3600
    if (-not (Test-Path -LiteralPath $historyPath)) { return }
    $firstDay = [DateTimeOffset]::FromUnixTimeSeconds($cutoff).UtcDateTime.ToString('yyyy-MM-dd')
    $lastDay = [DateTimeOffset]::FromUnixTimeSeconds($now).UtcDateTime.ToString('yyyy-MM-dd')
    foreach ($file in @(Get-ChildItem -LiteralPath $historyPath -File -Filter '*.jsonl' -ErrorAction SilentlyContinue | Sort-Object Name)) {
        if ($file.BaseName -notmatch '^\d{4}-\d{2}-\d{2}$' -or [string]::CompareOrdinal($file.BaseName,$firstDay) -lt 0 -or [string]::CompareOrdinal($file.BaseName,$lastDay) -gt 0 -or $file.Length -gt 2100000) { continue }
        try {
            $stream = [IO.File]::Open($file.FullName,[IO.FileMode]::Open,[IO.FileAccess]::Read,[IO.FileShare]::ReadWrite)
            $reader = [IO.StreamReader]::new($stream,$utf8)
            try {
                while ($null -ne ($line = $reader.ReadLine())) {
                    try {
                        $sample = $line | ConvertFrom-Json
                        if ($sample.at -ge $cutoff -and $sample.at -le $now -and $sample.state -in @('healthy','upstream','service','api','mismatch','config','unknown','compatibility','conflict')) { $sample }
                    } catch {}
                }
            } finally { $reader.Dispose() }
        } catch {}
    }
}
function Get-HistoryBuckets($samples,[long]$now,[ValidateSet('24','168')][int]$hours) {
    $width = if ($hours -eq 24) { 3600 } else { 21600 }
    $count = $hours * 3600 / $width
    $start = $now - $hours * 3600
    $buckets = @()
    for ($i=0; $i -lt $count; $i++) {
        $buckets += [pscustomobject]@{at=($start+$i*$width); total=0; healthy=0; latencyCount=0; latencySum=[long]0; availability=$null; latency=$null}
    }
    foreach ($sample in $samples) {
        if ($sample.at -lt $start -or $sample.at -gt $now) { continue }
        $index = [int][Math]::Min($count-1,[Math]::Floor(($sample.at-$start)/$width))
        $b = $buckets[$index]
        if ($sample.state -eq 'unknown') { continue }
        $b.total++
        if ($sample.state -eq 'healthy') { $b.healthy++ }
        if ($null -ne $sample.ms -and $sample.ms -ge 0 -and $sample.ms -le 60000) { $b.latencySum += [long]$sample.ms; $b.latencyCount++ }
    }
    foreach ($b in $buckets) {
        if ($b.total) { $b.availability = [Math]::Round(100.0*$b.healthy/$b.total,1) }
        if ($b.latencyCount) { $b.latency = [Math]::Round($b.latencySum/$b.latencyCount) }
        $b
    }
}
function Invoke-HealthOperation([string]$action) {
    $health = Read-HealthState
    if ($health.lastDiagnostic -and $health.lastDiagnostic.upstreamAddress -ne $upstream) {
        $health.failedRepairCount = 0; $health.nextRepairAt = [long]0; $health.criticalNotified = $false
    }
    if ($action -eq 'Check') { $result = Invoke-CheckOnly }
    elseif ($action -eq 'Auto') { $result = Invoke-AutoRecovery $health }
    else {
        $beforeRepair = Invoke-CheckOnly
        if ($beforeRepair.diagnostic.state -in @('compatibility','conflict')) { $result = $beforeRepair }
        elseif ($script:mcpCall) {
            $now=[DateTimeOffset]::UtcNow.ToUnixTimeSeconds()
            $health.autoRepairTimes=@(Get-AutoRepairBudget $health.autoRepairTimes $now)
            if ($beforeRepair.ok -or -not $beforeRepair.repairEligible -or $health.autoRepairTimes.Count -ge 3 -or $health.nextRepairAt -gt $now -or -not (Test-McpAccess $true)) { $result=$beforeRepair }
            else { $health.autoRepairTimes += $now; Write-HealthState $health; $result=Invoke-RepairAndVerify $beforeRepair }
        }
        else { $result = Invoke-RepairAndVerify $beforeRepair }
    }
    if ($result.diagnostic) {
        $now = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds()
        Update-HealthState $health $result $now ($action -eq 'Auto')
        try { Write-HealthState $health }
        catch { try { Write-RecoveryLog ('Could not save health statistics: ' + $_.Exception.Message) } catch {} }
        try { Write-HistorySample $result $now }
        catch { try { Write-RecoveryLog ('Could not save history: ' + $_.Exception.GetType().Name) } catch {} }
    }
    return $result
}

function Invoke-Recovery {
    # The same guarded recovery procedure is used by manual and opted-in automatic repair.
    if ($script:mcpCall -and -not (Test-McpAccess $true)) { return (New-Result $false 'MCP denied') }
    if ($script:configError) { return (New-Result $false $script:configError) }
    $task = Get-ScheduledTask -TaskName $taskName
    if ($task.State -ne 'Running') {
        return (New-Result $false (Tr 'AG Unlocker DNS не запущен. Сначала запусти AI Unlocker.' 'AG Unlocker DNS is not running. Start AI Unlocker first.'))
    }
    if ((Get-CompatibilityStatus) -ne 'compatible') { return (New-Result $false (Tr 'Формат настроек AI Unlocker не поддерживается.' 'AI Unlocker settings format is unsupported.')) }
    if (@(Get-ConflictingOwners).Count -gt 0) { return (New-Result $false (Tr 'Обнаружен конфликт порта AI Unlocker.' 'AI Unlocker port conflict detected.')) }
    $settingsPath = Join-Path $root 'settings.json'
    $settings = Get-Content -LiteralPath $settingsPath -Raw -Encoding UTF8 | ConvertFrom-Json
    if (-not (Test-SettingsSchema $settings)) { return (New-Result $false (Tr 'Схема настроек изменилась.' 'Settings schema changed.')) }
    $sameProxy = $false
    if ($settings.own_proxy) {
        try { $sameProxy = ((Normalize-LocalProxy ([string]$settings.own_proxy)) -eq $upstream) } catch {}
    }
    if ($settings.own_proxy -and -not $sameProxy -and -not $script:explicitUpstream) {
        return (New-Result $false (Tr 'В AI Unlocker выбран другой прокси. Укажи его адрес в меню и сохрани.' 'AI Unlocker is configured for a different proxy. Enter its address in the menu and save it.'))
    }
    $upstreamPath = Join-Path $root 'upstream.txt'
    $hasUpstream = (Test-Path -LiteralPath $upstreamPath) -and ((Get-Content -LiteralPath $upstreamPath -Raw).Trim() -eq $upstream)
    $routeChanged = (-not $sameProxy) -or (-not $hasUpstream)
    $settingsHealthy = $settings.own_proxy_enabled -and $sameProxy -and $settings.custom_dns -and $hasUpstream
    $portHealthy = Test-Port 53129
    # Every repair rechecks the upstream; never mutate settings if it is unreachable.
    if (-not (Test-Proxy ('http://' + $upstream))) {
        return (New-Result $false (Tr "HTTP-прокси $upstream недоступен. Настройки AG Unlocker не изменены." "HTTP proxy $upstream is unreachable. AG Unlocker settings were not changed."))
    }
    if (-not $settingsHealthy) {
        # Add missing JSON properties for installations with older settings schemas.
        $values = @{
            own_proxy = $upstream
            own_proxy_enabled = $true
            own_proxy_at = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds()
        }
        if (-not $settings.custom_dns) { $values.custom_dns = '192.168.31.1 9.9.9.9' }
        foreach ($key in $values.Keys) {
            $settings | Add-Member -NotePropertyName $key -NotePropertyValue $values[$key] -Force
        }
        $tempPath = Join-Path $root 'settings.recovery.tmp'
        [IO.File]::WriteAllText($tempPath, ($settings | ConvertTo-Json -Depth 20 -Compress), $utf8)
        $backupPath = Join-Path $root 'settings.recovery.previous.json'
        [IO.File]::Replace($tempPath, $settingsPath, $backupPath)
        if (-not $hasUpstream) { [IO.File]::WriteAllText($upstreamPath, $upstream, $utf8) }
        Write-RecoveryLog 'Restored local upstream and DNS settings.'
    }
    if (-not $routeChanged -and $portHealthy -and (Test-Proxy $localProxy)) {
        return (New-Result $true (Tr 'Прокси 53129 доступен (HTTP 401 без авторизации).' 'Proxy 53129 is reachable (HTTP 401 without authentication).'))
    }
    if (-not $routeChanged -and $portHealthy) {
        Start-Sleep -Seconds 2
        if (Test-Proxy $localProxy) { return (New-Result $true (Tr 'Прокси 53129 доступен.' 'Proxy 53129 is reachable.')) }
    }
    Write-RecoveryLog 'Restarting DNS task after confirmed proxy failure or requested upstream change.'
    Stop-ScheduledTask -TaskName $taskName
    try {
        $deadline = (Get-Date).AddSeconds(12)
        while ((Get-Process -Name ag_dns -ErrorAction SilentlyContinue) -and (Get-Date) -lt $deadline) {
            Start-Sleep -Milliseconds 500
        }
        if (-not (Get-Process -Name ag_dns -ErrorAction SilentlyContinue)) {
            Start-Sleep -Seconds 2
            [IO.File]::WriteAllText((Join-Path $root 'proxy_port'), '53129', $utf8)
            [IO.File]::WriteAllText((Join-Path $root 'paid_proxy_port'), '53130', $utf8)
        }
    } finally { Start-ScheduledTask -TaskName $taskName }
    Start-Sleep -Seconds 4
    if ((Test-Port 53129) -and (Test-Proxy $localProxy)) {
        return (New-Result $true (Tr 'Прокси восстановлен. Google отвечает HTTP 401 без авторизации.' 'Proxy restored. Google responds with HTTP 401 without authentication.'))
    }
    return (New-Result $false (Tr 'Прокси ещё недоступен. Проверь AI Unlocker и при необходимости повтори восстановление.' 'The proxy is still unreachable. Check AI Unlocker and retry if necessary.'))
}
function Test-CurrentTaskOwner([string]$owner) {
    if ([string]::IsNullOrWhiteSpace($owner)) { return $false }
    if ($owner -eq $ownerSid) { return $true }
    # Scheduler can return a short local username instead of the SID originally registered.
    # Qualify it with the local computer when our own identity is local.
    $accountName = $owner
    if ($owner -notmatch '[\\@]' -and $identity.Name.StartsWith(($env:COMPUTERNAME + '\'), [StringComparison]::OrdinalIgnoreCase)) {
        $accountName = $env:COMPUTERNAME + '\' + $owner
    }
    try {
        $account = [Security.Principal.NTAccount]::new($accountName)
        $sid = $account.Translate([Security.Principal.SecurityIdentifier]).Value
        return ($sid -eq $ownerSid)
    } catch { return $false }
}

function Get-OwnedTrayTask {
    $existing = Get-ScheduledTask -TaskPath $taskPath -TaskName $trayTaskName -ErrorAction SilentlyContinue
    if ($null -eq $existing) { return $null }
    $sameOwner = Test-CurrentTaskOwner $existing.Principal.UserId
    $actions = @($existing.Actions)
    $legacyAction = $false
    $guiAction = $false
    if ($actions.Count -eq 1) {
        $argumentString = [string]$actions[0].Arguments
        $legacyAction = ($actions[0].Execute -eq $windowsPS -and
            $argumentString.IndexOf(('"'+$installedScript+'"'), [StringComparison]::OrdinalIgnoreCase) -ge 0 -and $argumentString -like '*-Mode Tray*')
        $guiAction = ($actions[0].Execute -eq $launcherPath -and [string]::IsNullOrWhiteSpace($argumentString))
    }
    $sameAction = $legacyAction -or $guiAction
    if (-not ($sameOwner -and $sameAction)) {
        throw 'A task with the same name already exists but belongs to a different configuration. It was not changed.'
    }
    return $existing
}
function Disable-LegacyRecoveryTasks {
    # Never touch the AI Unlocker DNS task. Disable only a single-action task
    # owned by this user that explicitly calls the original recovery script.
    $legacy = Join-Path $root 'proxy-recovery.ps1'
    $disabled = @()
    foreach ($candidate in @(Get-ScheduledTask -ErrorAction SilentlyContinue)) {
        if ($candidate.TaskName -eq $taskName -or $candidate.TaskName -eq $trayTaskName -or $candidate.State -eq 'Disabled') { continue }
        $actions = @($candidate.Actions)
        if ($actions.Count -ne 1) { continue }
        $arguments = [string]$actions[0].Arguments
        # The path must be exact, after -File, quoted or followed by whitespace/end.
        $pathPattern = '(?i)(?:^|\s)-File\s+(?:"' + [regex]::Escape($legacy) + '"|' + [regex]::Escape($legacy) + ')(?=\s|$)'
        if ($arguments -notmatch $pathPattern) { continue }
        # Execute is not necessarily a filesystem path (COM handlers and custom
        # launchers can have null, quotes or invalid path characters).
        $exe = ([string]$actions[0].Execute).Trim().Trim('"')
        if ($exe -notmatch '(?i)(?:^|[\\/])(?:powershell|pwsh)(?:\.exe)?$') { continue }
        if (-not (Test-CurrentTaskOwner $candidate.Principal.UserId)) { continue }
        if (-not (@($candidate.Triggers | Where-Object { $_.Repetition.Interval }).Count)) { continue }
        Disable-ScheduledTask -InputObject $candidate | Out-Null
        $disabled += $candidate.TaskPath + $candidate.TaskName
    }
    return $disabled
}

function Install-GuiLauncher {
    $launcherSource = @'
using System;
using System.Diagnostics;
using System.IO;
using System.Windows.Forms;
[assembly: System.Reflection.AssemblyVersion("2.0.1.0")]
internal static class GeminiProxyFixLauncher {

    static string ClassifyPolicy(string effective, bool allUndefined) {
        if (effective == "Restricted" && allUndefined) return "default";
        if (effective == "Restricted" || effective == "AllSigned") return "explicit-block";
        if (effective == "RemoteSigned" || effective == "Unrestricted" || effective == "Bypass") return "allowed";
        return "unknown";
    }
    static string QueryPolicy(string powershell) {
        // A read-only inline command works even when script execution is disabled.
        var start=new ProcessStartInfo {
            FileName=powershell,
            Arguments="-NoProfile -NonInteractive -Command \"$p=Get-ExecutionPolicy -List; $effective=Get-ExecutionPolicy; $persistent=@($p|Where-Object {$_.Scope -ne 'Process' -and $_.ExecutionPolicy -ne 'Undefined'}|Select-Object -First 1); if($persistent.Count -and $persistent[0].ExecutionPolicy -in @('Restricted','AllSigned')){$effective=$persistent[0].ExecutionPolicy}; $all=(@($p|Where-Object {$_.ExecutionPolicy -ne 'Undefined'}).Count -eq 0); Write-Output ($effective.ToString()+'|'+$all.ToString())\"",
            UseShellExecute=false,CreateNoWindow=true,RedirectStandardOutput=true,RedirectStandardError=true
        };
        using (Process proc=Process.Start(start)) {
            if(proc==null) throw new InvalidOperationException("Cannot inspect PowerShell policy.");
            var output=proc.StandardOutput.ReadToEndAsync(); var errors=proc.StandardError.ReadToEndAsync();
            if(!proc.WaitForExit(15000)) { try {proc.Kill();} catch {} throw new InvalidOperationException("PowerShell policy check timed out."); }
            if(proc.ExitCode!=0) throw new InvalidOperationException("Could not read PowerShell policy.");
            string line=output.Result.Trim();
            string[] fields=line.Split('|');
            bool all;
            if(fields.Length!=2 || !Boolean.TryParse(fields[1],out all)) throw new InvalidOperationException("PowerShell policy check returned an unexpected result.");
            return ClassifyPolicy(fields[0],all);
        }
    }
    static bool HasDefaultConsent(string dir) {
        try { return File.ReadAllText(Path.Combine(dir,"gemini-default-policy-consent.txt")).Trim()=="RemoteSigned"; }
        catch {return false;}
    }
    [STAThread]
    private static int Main() {
        string dir = AppDomain.CurrentDomain.BaseDirectory;
        try {
            string script = Path.Combine(dir, "proxy-recovery-tray.ps1");
            if (!File.Exists(script)) throw new FileNotFoundException("Proxy Recovery script is missing.", script);
            string powershell = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.Windows), @"System32\WindowsPowerShell\v1.0\powershell.exe");
            string policy=QueryPolicy(powershell);
            bool scoped=policy=="default" && HasDefaultConsent(dir);
            if(policy=="explicit-block" || policy=="unknown" || (policy=="default" && !scoped)) throw new InvalidOperationException("PowerShell policy blocks this installation. Run verified Setup and approve the process-only option, or contact your administrator if an explicit policy is configured.");
            var start = new ProcessStartInfo {
                FileName = powershell,
                Arguments = "-NoProfile -STA " + (scoped ? "-ExecutionPolicy RemoteSigned " : "") + "-File \"" + script + "\" -Mode Tray",
                WorkingDirectory = dir,
                UseShellExecute = false,
                CreateNoWindow = true
            };
            using (Process child = Process.Start(start)) {
                if (child == null) throw new InvalidOperationException("Failed to start PowerShell.");
                child.WaitForExit();
                return child.ExitCode;
            }
        } catch (Exception ex) {
            MessageBox.Show(ex.Message, "Gemini Proxy Fix", MessageBoxButtons.OK, MessageBoxIcon.Error);
            return 1;
        }
    }
}
'@
    $tempExe = Join-Path $root ('gemini-launcher-' + [Guid]::NewGuid().ToString('N') + '.exe')
    try {
        Add-Type -TypeDefinition $launcherSource -Language CSharp -ReferencedAssemblies 'System.dll','System.Windows.Forms.dll' -OutputAssembly $tempExe -OutputType WindowsApplication -ErrorAction Stop | Out-Null
        if (-not (Test-Path -LiteralPath $tempExe -PathType Leaf)) { throw (Tr 'Не удалось собрать GUI-лаунчер.' 'Could not build the GUI launcher.') }
        if (Test-Path -LiteralPath $launcherPath) {
            Copy-Item -LiteralPath $launcherPath -Destination ($launcherPath + '.previous') -Force
        }
        Copy-Item -LiteralPath $tempExe -Destination $launcherPath -Force
    } finally { Remove-Item -LiteralPath $tempExe -ErrorAction SilentlyContinue }
}

function Read-McpSettings {
    try {
        $state=Get-Content -LiteralPath $mcpSettingsPath -Raw -Encoding UTF8 | ConvertFrom-Json
        if ($state.enabled -is [bool] -and $state.allowRepair -is [bool]) {return $state}
    } catch {}
    return [pscustomobject]@{enabled=$false;allowRepair=$false}
}
function Write-McpSettings([bool]$enabled,[bool]$repair) {
    [IO.File]::WriteAllText($mcpSettingsPath,(@{enabled=$enabled;allowRepair=($enabled -and $repair)}|ConvertTo-Json -Compress),$utf8)
}
function New-McpKey {
    Add-Type -AssemblyName System.Security
    $raw=New-Object byte[] 32
    $rng=[Security.Cryptography.RandomNumberGenerator]::Create()
    try {
        $rng.GetBytes($raw)
        $sealed=[Security.Cryptography.ProtectedData]::Protect($raw,$null,[Security.Cryptography.DataProtectionScope]::CurrentUser)
        [IO.File]::WriteAllText($mcpKeyPath,[Convert]::ToBase64String($sealed),$utf8)
        return ([BitConverter]::ToString($raw).Replace('-','').ToLowerInvariant())
    } finally {$rng.Dispose();[Array]::Clear($raw,0,$raw.Length)}
}
function Read-McpKey {
    Add-Type -AssemblyName System.Security
    $raw=[Security.Cryptography.ProtectedData]::Unprotect([Convert]::FromBase64String([IO.File]::ReadAllText($mcpKeyPath)),$null,[Security.Cryptography.DataProtectionScope]::CurrentUser)
    try {if($raw.Length -ne 32){throw 'Invalid local key'};return ([BitConverter]::ToString($raw).Replace('-','').ToLowerInvariant())}
    finally {[Array]::Clear($raw,0,$raw.Length)}
}
function Test-McpAccess([bool]$repair=$false) {
    $policy=@(Get-ExecutionPolicy -List | Where-Object {$_.Scope -ne 'Process' -and $_.ExecutionPolicy -ne 'Undefined'} | Select-Object -First 1)
    if ($policy.Count -and $policy[0].ExecutionPolicy -in @('Restricted','AllSigned')) {return $false}
    $state=Read-McpSettings
    if (-not $state.enabled -or ($repair -and -not $state.allowRepair) -or $env:GEMINI_PROXY_FIX_MCP_KEY -cnotmatch '^[a-f0-9]{64}$') {return $false}
    try {
        $expected=Read-McpKey
        $difference=0
        for($i=0;$i -lt 64;$i++){ $difference=$difference -bor ([int][char]$expected[$i] -bxor [int][char]$env:GEMINI_PROXY_FIX_MCP_KEY[$i]) }
        return ($difference -eq 0)
    }catch{return $false}
}
function Install-McpAdapter {
    $mcpSource = @'
# Gemini Proxy Fix local stdio MCP adapter. No listening socket, no external installation.
$ErrorActionPreference='Stop'
$reader=[IO.StreamReader]::new([Console]::OpenStandardInput(),[Text.UTF8Encoding]::new($false))
$writer=[IO.StreamWriter]::new([Console]::OpenStandardOutput(),[Text.UTF8Encoding]::new($false))
$writer.AutoFlush=$true
$root=Join-Path $env:LOCALAPPDATA 'AGUnlocker'
$scriptPath=Join-Path $root 'proxy-recovery-tray.ps1'
$mcpPath=Join-Path $root 'gemini-mcp.json'
$keyPath=Join-Path $root 'gemini-mcp.key'
$windowsPS=Join-Path $env:WINDIR 'System32\WindowsPowerShell\v1.0\powershell.exe'
$protocols=@('2026-07-28','2025-11-25','2025-06-18','2025-03-26')
$serverInfo=@{name='gemini-proxy-fix';version='2.0.1'}
$instructions='Local diagnostics only. Ask the user before calling proxy_recover. Never request or expose the MCP key, raw settings, IP or credentials.'
function Get-McpPermission {
    try {
        $policy=@(Get-ExecutionPolicy -List | Where-Object {$_.Scope -ne 'Process' -and $_.ExecutionPolicy -ne 'Undefined'} | Select-Object -First 1)
        if ($policy.Count -and $policy[0].ExecutionPolicy -in @('Restricted','AllSigned')) {return @{ok=$false;repair=$false}}
        $state=Get-Content -LiteralPath $mcpPath -Raw -Encoding UTF8 | ConvertFrom-Json
        if ($state.enabled -isnot [bool] -or -not $state.enabled) { return @{ok=$false;repair=$false} }
        $token=$env:GEMINI_PROXY_FIX_MCP_KEY
        if ($token -cnotmatch '^[a-f0-9]{64}$') { return @{ok=$false;repair=$false} }
        Add-Type -AssemblyName System.Security
        $raw=[Security.Cryptography.ProtectedData]::Unprotect([Convert]::FromBase64String([IO.File]::ReadAllText($keyPath)), $null, [Security.Cryptography.DataProtectionScope]::CurrentUser)
        if ($raw.Length -ne 32) { return @{ok=$false;repair=$false} }
        $difference=0
        for ($i=0;$i -lt 32;$i++) { $difference=$difference -bor ($raw[$i] -bxor [Convert]::ToByte($token.Substring($i*2,2),16)) }
        [Array]::Clear($raw,0,$raw.Length)
        return @{ok=($difference -eq 0);repair=($difference -eq 0 -and $state.allowRepair -is [bool] -and $state.allowRepair)}
    } catch {return @{ok=$false;repair=$false}}
}
function Get-McpTools($permission) {
    if (-not $permission.ok) { return }
    $empty=@{type='object';properties=@{};additionalProperties=$false}
    @{name='proxy_status';description='Read local redacted status and counters without network calls.';inputSchema=$empty;annotations=@{readOnlyHint=$true}}
    @{name='proxy_check';description='Run a connection check through configured proxies. Does not change proxy settings.';inputSchema=$empty;annotations=@{readOnlyHint=$true}}
    if ($permission.repair) {
        @{name='proxy_recover';description='Request guarded repair of AI Unlocker. Requires explicit user authorization and confirmed=true. No arbitrary commands.';inputSchema=@{type='object';properties=@{confirmed=@{type='boolean';const=$true}};required=@('confirmed');additionalProperties=$false};annotations=@{readOnlyHint=$false;destructiveHint=$true}}
    }
}
function Invoke-McpTool([string]$mode) {
    $path=Join-Path $env:TEMP ('gemini-mcp-'+[Guid]::NewGuid().ToString('N')+'.json')
    $proc=$null;$timeout=$false
    try {
        if (-not (Test-Path -LiteralPath $scriptPath -PathType Leaf)) { throw 'Not installed' }
        $start=[Diagnostics.ProcessStartInfo]::new()
        $start.FileName=$windowsPS;$start.Arguments='-NoProfile -NonInteractive -File "'+$scriptPath+'" -Mode '+$mode+' -ResultFile "'+$path+'"'
        $start.WorkingDirectory=$root;$start.UseShellExecute=$false;$start.CreateNoWindow=$true;$start.RedirectStandardOutput=$true;$start.RedirectStandardError=$true
        $proc=[Diagnostics.Process]::Start($start)
        $out=$proc.StandardOutput.ReadToEndAsync();$err=$proc.StandardError.ReadToEndAsync()
        $limit=if($mode -eq 'McpRecover'){180000}else{55000}
        if (-not $proc.WaitForExit($limit)) {
            $timeout=$true
            if ($mode -ne 'McpRecover') {try{$proc.Kill()}catch{}}
            return @{ok=$false;code='timeout';message='Operation timed out. Do not retry an unfinished repair.'}
        }
        if (-not (Test-Path -LiteralPath $path)) {return @{ok=$false;code='failed';message='Operation failed or permission was revoked.'}}
        return (Get-Content -LiteralPath $path -Raw -Encoding UTF8 | ConvertFrom-Json)
    } catch {return @{ok=$false;code='failed';message='Could not run the local operation.'}}
    finally {if($proc){$proc.Dispose()};if(-not $timeout){Remove-Item -LiteralPath $path -ErrorAction SilentlyContinue}}
}
function Send-Rpc($id,$result,$errorValue=$null) {
    $response=@{jsonrpc='2.0';id=$id}
    if($null -ne $errorValue){$response.error=$errorValue}else{$response.result=$result}
    $writer.WriteLine(($response | ConvertTo-Json -Depth 12 -Compress))
}
while ($null -ne ($line=$reader.ReadLine())) {
    $requestId=$null
    try {
        if ($line.Length -gt 1048576) {Send-Rpc $null $null @{code=-32600;message='Request too large'};continue}
        $request=$line | ConvertFrom-Json
        if ($request.jsonrpc -ne '2.0' -or $null -eq $request.method) {Send-Rpc $null $null @{code=-32600;message='Invalid Request'};continue}
        if ('id' -notin @($request.PSObject.Properties.Name)) {continue}
        $requestId=$request.id
        $modern=($request.params._meta.'io.modelcontextprotocol/protocolVersion' -eq '2026-07-28')
        switch ($request.method) {
            'server/discover' {Send-Rpc $requestId @{supportedVersions=$protocols;capabilities=@{tools=@{listChanged=$false}};instructions=$instructions;ttlMs=0;cacheScope='private';resultType='complete';_meta=@{'io.modelcontextprotocol/serverInfo'=$serverInfo}}}
            'initialize' {$version=if($request.params.protocolVersion -in $protocols[1..3]){$request.params.protocolVersion}else{'2025-11-25'};Send-Rpc $requestId @{protocolVersion=$version;capabilities=@{tools=@{listChanged=$false}};serverInfo=$serverInfo;instructions=$instructions}}
            'ping' {Send-Rpc $requestId @{}}
            'tools/list' {
                $permission=Get-McpPermission
                $result=@{tools=@(Get-McpTools $permission)}
                if($modern){$result.ttlMs=0;$result.cacheScope='private';$result.resultType='complete';$result._meta=@{'io.modelcontextprotocol/serverInfo'=$serverInfo}}
                Send-Rpc $requestId $result
            }
            'tools/call' {
                $permission=Get-McpPermission
                $arguments=$request.params.arguments
                $count=if($null -eq $arguments){0}else{@($arguments.PSObject.Properties).Count}
                $mode=switch($request.params.name){'proxy_status'{'McpStatus'} 'proxy_check'{'McpCheck'} 'proxy_recover'{'McpRecover'} default{''}}
                if (-not $permission.ok -or -not $mode) { $value=@{ok=$false;code='denied';message='MCP is disabled, key is invalid, or tool is unknown.'} }
                elseif ($mode -eq 'McpRecover' -and (-not $permission.repair -or $count -ne 1 -or $arguments.confirmed -isnot [bool] -or -not $arguments.confirmed)) { $value=@{ok=$false;code='denied';message='Repair permission and explicit confirmed=true are required.'} }
                elseif ($mode -ne 'McpRecover' -and $count -ne 0) {$value=@{ok=$false;code='invalid_arguments';message='This tool accepts no arguments.'}}
                else {$value=Invoke-McpTool $mode}
                $result=@{content=@(@{type='text';text=($value | ConvertTo-Json -Depth 8 -Compress)});isError=(-not $value.ok)}
                if($modern){$result.resultType='complete';$result._meta=@{'io.modelcontextprotocol/serverInfo'=$serverInfo}}
                Send-Rpc $requestId $result
            }
            default {Send-Rpc $requestId $null @{code=-32601;message='Method not found'}}
        }
    } catch {Send-Rpc $requestId $null @{code=-32603;message='Request could not be processed'}}
}
'@
    [IO.File]::WriteAllText($mcpAdapterPath,$mcpSource,[Text.UTF8Encoding]::new($true))
}

function Get-ComponentHashes([string]$directory) {
    $hashes=[ordered]@{}
    foreach ($name in @('proxy-recovery-tray.ps1','github-update.ps1','gemini-proxy-fix-launcher.exe','gemini-proxy-mcp.ps1')) {
        $path=Join-Path $directory $name
        if (Test-Path -LiteralPath $path -PathType Leaf) { $hashes[$name]=(Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash.ToLowerInvariant() }
    }
    return $hashes
}
function Write-InstallManifest {
    $hashes=Get-ComponentHashes $root
    if ($hashes.Count -ne 4) { throw 'Installed components are missing.' }
    $record=[ordered]@{version=$appVersion;hashes=$hashes}
    [IO.File]::WriteAllText($installManifestPath,($record | ConvertTo-Json -Depth 4),$utf8)
}
function Get-InstallIntegrity {
    $checks=@()
    try {
        $manifest=Get-Content -LiteralPath $installManifestPath -Raw -Encoding UTF8 | ConvertFrom-Json
        $actual=Get-ComponentHashes $root
        $matched=($manifest.version -eq $appVersion -and $actual.Count -eq 4)
        foreach ($name in @('proxy-recovery-tray.ps1','github-update.ps1','gemini-proxy-fix-launcher.exe','gemini-proxy-mcp.ps1')) {
            if (-not $actual[$name] -or $manifest.hashes.$name -ne $actual[$name]) {$matched=$false}
        }
    } catch { $matched=$false }
    $checks += [pscustomobject]@{name='files';ok=$matched}
    $versions=$false
    try {
        $updater=Get-Content -LiteralPath (Join-Path $root 'github-update.ps1') -Raw -Encoding UTF8
        $launcherVersion=[Reflection.AssemblyName]::GetAssemblyName($launcherPath).Version.ToString(3)
        $versions=($updater -match ('(?m)^\$componentVersion = '''+[regex]::Escape($appVersion)+'''') -and $launcherVersion -eq $appVersion)
    } catch {}
    $checks += [pscustomobject]@{name='versions';ok=$versions}
    $owned=$false;$running=$false
    try { $task=Get-OwnedTrayTask; $owned=($null -ne $task); $running=($owned -and $task.State -eq 'Running') } catch {}
    $checks += [pscustomobject]@{name='startup';ok=$owned}
    $checks += [pscustomobject]@{name='running';ok=$running}
    return $checks
}
function Wait-TrayReady([long]$after,[int]$seconds=35) {
    $deadline=[DateTimeOffset]::UtcNow.AddSeconds($seconds)
    while ([DateTimeOffset]::UtcNow -lt $deadline) {
        try {
            $record=Get-Content -LiteralPath $readyPath -Raw -Encoding UTF8 | ConvertFrom-Json
            if ($record.version -eq $appVersion -and [long]$record.at -ge $after -and (Get-Process -Id $record.pid -ErrorAction SilentlyContinue)) {
                Start-Sleep -Milliseconds 750
                if (Get-Process -Id $record.pid -ErrorAction SilentlyContinue) { return $true }
            }
        } catch {}
        Start-Sleep -Milliseconds 350
    }
    return $false
}

function Test-DefaultScopeConsent {
    try {
        $persistent=@(Get-ExecutionPolicy -List | Where-Object { $_.Scope -ne 'Process' -and $_.ExecutionPolicy -ne 'Undefined' })
        return ($persistent.Count -eq 0 -and (Test-Path -LiteralPath $policyConsentPath -PathType Leaf) -and ([IO.File]::ReadAllText($policyConsentPath).Trim() -eq 'RemoteSigned'))
    } catch {return $false}
}
function Save-DefaultScopeConsent {
    if (-not $AllowDefaultPolicy) {return}
    $persistent=@(Get-ExecutionPolicy -List | Where-Object {$_.Scope -ne 'Process' -and $_.ExecutionPolicy -ne 'Undefined'})
    if ($persistent.Count -ne 0 -or (Get-ExecutionPolicy -Scope Process) -ne 'RemoteSigned') {
        throw (Tr 'Явная политика PowerShell не будет переопределена.' 'An explicitly configured PowerShell policy will not be overridden.')
    }
    [IO.File]::WriteAllText($policyConsentPath,'RemoteSigned',$utf8)
}
function Install-Tray {
    if (-not (Test-Path -LiteralPath (Join-Path $root 'settings.json') -PathType Leaf)) {
        throw (Tr 'AI Unlocker не установлен или отсутствует settings.json. Сначала запусти AI Unlocker.' 'AI Unlocker is not installed or settings.json is missing. Start AI Unlocker first.')
    }
    $existing = Get-OwnedTrayTask
    if ($null -ne $existing -and $existing.State -eq 'Running') {
        throw (Tr 'Перед обновлением закрой старую иконку через ПКМ → Выход, затем снова запусти Install.cmd.' 'Before updating, close the old tray app using Exit, then run Install.cmd again.')
    }
    $sourceDirectory = Split-Path -Parent $PSCommandPath
    $updaterSource = Join-Path $sourceDirectory 'github-update.ps1'
    $updaterTarget = Join-Path $root 'github-update.ps1'
    if (-not (Test-Path -LiteralPath $updaterSource -PathType Leaf)) { throw (Tr 'Не найден github-update.ps1 рядом с установщиком.' 'github-update.ps1 was not found next to the installer.') }
    Install-GuiLauncher
    Install-McpAdapter
    if ($updaterSource -ne $updaterTarget) {
        if (Test-Path -LiteralPath $updaterTarget) { Copy-Item -LiteralPath $updaterTarget -Destination ($updaterTarget + '.previous') -Force }
        Copy-Item -LiteralPath $updaterSource -Destination $updaterTarget -Force
    }
    $packagedSource = Join-Path $sourceDirectory 'update-source.json'
    if (-not (Test-Path -LiteralPath $githubConfigPath) -and (Test-Path -LiteralPath $packagedSource)) {
        $packageConfig = Get-Content -LiteralPath $packagedSource -Raw -Encoding UTF8 | ConvertFrom-Json
        if ($packageConfig.repository) {
            $repo = Normalize-GitHubRepository ([string]$packageConfig.repository)
            [IO.File]::WriteAllText($githubConfigPath, (@{repository=$repo} | ConvertTo-Json -Compress), $utf8)
        }
    }
    if (-not [string]::Equals($PSCommandPath, $installedScript, [StringComparison]::OrdinalIgnoreCase)) {
        if (Test-Path -LiteralPath $installedScript) {
            Copy-Item -LiteralPath $installedScript -Destination ($installedScript + '.previous') -Force
        }
        Copy-Item -LiteralPath $PSCommandPath -Destination $installedScript -Force
    }
    $action = New-ScheduledTaskAction -Execute $launcherPath -WorkingDirectory $root
    $trigger = New-ScheduledTaskTrigger -AtLogOn -User $identity.Name
    $principal = New-ScheduledTaskPrincipal -UserId $ownerSid -LogonType Interactive -RunLevel Limited
    $settings = New-ScheduledTaskSettingsSet -MultipleInstances IgnoreNew -ExecutionTimeLimit ([TimeSpan]::Zero) -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries
    Register-ScheduledTask -TaskPath $taskPath -TaskName $trayTaskName -Action $action -Trigger $trigger -Principal $principal -Settings $settings -Description 'Gemini Proxy Fix: local HTTP proxy / AI Unlocker connection repair. Runs at logon; optional in-tray self-repair.' -Force | Out-Null
    $registered = Get-OwnedTrayTask
    if ($null -eq $registered) { throw 'Task registration could not be verified.' }
    $legacyDisabled = @(Disable-LegacyRecoveryTasks)
    Save-DefaultScopeConsent
    Write-InstallManifest
    if (@(Get-InstallIntegrity | Where-Object { $_.name -ne 'running' -and -not $_.ok }).Count) { throw (Tr 'Самопроверка установленных компонентов не прошла.' 'Installed component self-check failed.') }
    $started=[DateTimeOffset]::UtcNow.ToUnixTimeSeconds()
    Remove-Item -LiteralPath $readyPath -ErrorAction SilentlyContinue
    if ($registered.State -ne 'Running') { Start-ScheduledTask -TaskPath $taskPath -TaskName $trayTaskName }
    if (-not (Wait-TrayReady $started)) { throw (Tr 'Трей не подтвердил запуск. Установка не прошла самопроверку.' 'Tray did not confirm startup. Installation self-check failed.') }
    return $legacyDisabled
}
function Request-TrayExit {
    $task=Get-OwnedTrayTask
    if (-not $task -or $task.State -ne 'Running') { return }
    try { $event=[Threading.EventWaitHandle]::OpenExisting('Local\GeminiProxyFixExit-'+$ownerSid); try {[void]$event.Set()} finally {$event.Dispose()} } catch { throw (Tr 'Закрой предыдущую версию через меню «Выход».' 'Close the previous version using its Exit menu.') }
    $deadline=[DateTimeOffset]::UtcNow.AddSeconds(60)
    do { Start-Sleep -Milliseconds 400; $task=Get-OwnedTrayTask; if (-not $task -or $task.State -ne 'Running') { return } } while ([DateTimeOffset]::UtcNow -lt $deadline)
    throw (Tr 'Операция ещё выполняется. Повтори позже.' 'An operation is still running. Try again later.')
}
function Remove-TrayAutorun {
    if ($null -ne (Get-OwnedTrayTask)) {
        Unregister-ScheduledTask -TaskPath $taskPath -TaskName $trayTaskName -Confirm:$false
    }
}
function Show-Message([string]$message, [bool]$isError = $false) {
    Add-Type -AssemblyName System.Windows.Forms
    $icon = if ($isError) { [Windows.Forms.MessageBoxIcon]::Error } else { [Windows.Forms.MessageBoxIcon]::Information }
    [void][Windows.Forms.MessageBox]::Show($message, $appName, [Windows.Forms.MessageBoxButtons]::OK, $icon)
}
function Convert-TraceResponse($lines) {
    $ip = ''; $country = ''
    foreach ($line in $lines) {
        if ($line -match '^ip=([0-9a-fA-F:.]{1,45})$') {
            $candidate = $Matches[1]; $parsed = $null
            if ([Net.IPAddress]::TryParse($candidate,[ref]$parsed)) { $ip = $parsed.ToString() }
        } elseif ($line -cmatch '^loc=([A-Z]{2})$') { $country = $Matches[1] }
    }
    if (-not $ip) { $country = '' }
    return [pscustomobject]@{ip=$ip;country=$country}
}
function Get-CountryName([string]$code) {
    if ($code -notmatch '^[A-Z]{2}$') { return (Tr 'Не определена' 'Unknown') }
    if ($script:uiLanguage -eq 'ru') {
        switch ($code) {
            'US' { return 'США' } 'FI' { return 'Финляндия' } 'RU' { return 'Россия' }
            'DE' { return 'Германия' } 'NL' { return 'Нидерланды' } 'GB' { return 'Великобритания' }
            'FR' { return 'Франция' } 'SE' { return 'Швеция' }
        }
    }
    try {
        $region = [Globalization.RegionInfo]::new($code)
        if ($script:uiLanguage -eq 'ru') { return $region.DisplayName }
        return $region.EnglishName
    } catch { return $code }
}
function Get-CountryFlag([string]$code) {
    if ($code -cnotmatch '^[A-Z]{2}$') { return '🌐' }
    return ([char]::ConvertFromUtf32(0x1F1E6 + [int][char]$code[0] - 65) + [char]::ConvertFromUtf32(0x1F1E6 + [int][char]$code[1] - 65))
}
function Invoke-RouteProbe {
    if ($script:configError) { return (New-Result $false $script:configError) }
    $rows = @()
    foreach ($route in @(@{name='upstream';proxy=('http://'+$upstream)},@{name='unlocker';proxy=$localProxy})) {
        $trace = & curl.exe -q --silent --fail --proxy $route.proxy --noproxy 'no-proxy.invalid' --connect-timeout 3 --max-time 6 --max-filesize 16384 'https://www.cloudflare.com/cdn-cgi/trace'
        if ($LASTEXITCODE -eq 0) { $info = Convert-TraceResponse $trace } else { $info = Convert-TraceResponse @() }
        $probe = Get-ProxyProbe $route.proxy
        $rows += [pscustomobject]@{name=$route.name;ip=$info.ip;country=$info.country;googleMs=$probe.ms;googleCode=$probe.code;googleOk=$probe.ok}
    }
    return [pscustomobject]@{ok=$true;message=(Tr 'Проверка маршрута завершена.' 'Route check complete.');routes=$rows;notify=$false}
}
function Get-ReportNumber($value,[int]$max=60000) {
    if ($value -is [int] -or $value -is [long] -or $value -is [double]) {
        if ($value -ge 0 -and $value -le $max) { return [int]$value }
    }
    return $null
}

function New-RedactedReport($health,[string]$version) {
    $d = $health.lastDiagnostic
    $states = @('unknown','healthy','config','upstream','service','api','mismatch','compatibility','conflict')
    $state = if ($d.state -in $states) { $d.state } else { 'unknown' }
    $service = if ($d.serviceState -in @('Running','Ready','Missing','Disabled','Queued','Unknown')) { $d.serviceState } else {'Unknown'}
    $compatibility = if ($d.compatibility -in @('compatible','unknown_schema','unreadable')) {$d.compatibility} else {'unknown'}
    return [pscustomobject]@{
        app='Gemini Proxy Fix';version=$version;schema=1
        summary=[pscustomobject]@{checks=[long]$health.checks;outages=[long]$health.outages;repairAttempts=[long]$health.repairAttempts;recoveries=[long]$health.successfulRecoveries}
        diagnostic=[pscustomobject]@{state=$state;service=$service;compatibility=$compatibility;upstreamOk=[bool]$d.upstreamOk;upstreamCode=(Get-ReportNumber $d.upstreamCode 999);upstreamMs=(Get-ReportNumber $d.upstreamMs);unlockerListener=[bool]$d.agListener;googleOk=[bool]$d.googleOk;googleCode=(Get-ReportNumber $d.googleCode 999);googleMs=(Get-ReportNumber $d.googleMs);conflictCount=@($d.conflicts | Where-Object {$_}).Count}
    }
}

function Invoke-Worker([string]$action) {
    $mutex = [Threading.Mutex]::new($false, ('Local\AGUnlockerProxyRecoveryAction-' + $ownerSid))
    $acquired = $false
    try {
        try { $acquired = $mutex.WaitOne(0) } catch [Threading.AbandonedMutexException] { $acquired = $true }
        if (-not $acquired) {
            $result = New-Result $false (Tr 'Уже выполняется другая операция.' 'Another operation is already running.')
        } else {
            if ($script:mcpCall -and -not (Test-McpAccess ($action -eq 'Recover'))) { $result=New-Result $false 'MCP denied' }
            elseif ($action -eq 'Route') { $result = Invoke-RouteProbe }
            else {
                $result = Invoke-HealthOperation $action
                $category = if (-not $result.ok) {'error'} elseif ($result.repairAttempted) {'repair'} else {'check'}
                Write-RecoveryLog ('['+$category+'] '+$action+': '+$result.message)
            }
        }
    } catch {
        $result = New-Result $false ((Tr 'Ошибка: ' 'Error: ') + $_.Exception.Message)
        try { Write-RecoveryLog ('Recovery error: ' + $_.Exception.GetType().Name) } catch {}
    } finally {
        if ($acquired) { $mutex.ReleaseMutex() }
        $mutex.Dispose()
    }
    if ($script:mcpCall) {
        if (-not (Test-McpAccess ($action -eq 'Recover'))) { exit 1 }
        $safe=[pscustomobject]@{ok=[bool]$result.ok;code=$(if($result.ok){'ok'}else{'not_healthy'});report=(New-RedactedReport (Read-HealthState) $appVersion)}
        if ($ResultFile) { [IO.File]::WriteAllText($ResultFile,($safe|ConvertTo-Json -Depth 8 -Compress),$utf8) }
    } elseif ($ResultFile) { [IO.File]::WriteAllText($ResultFile, ($result | ConvertTo-Json -Depth 8 -Compress), $utf8) }
    else { Write-Output $result.message }
    if (-not $result.ok) { exit 1 }
    exit 0
}


# ICO variants rendered from SVG artwork; embedded for a self-contained install.
$iconIdleData = @'
AAABAAUAEBAAAAAAIAAoBAAAVgAAABgYAAAAACAAKAkAAH4EAAAgIAAAAAAgACgQAACmDQAAMDAAAAAAIAAoJAAAzh0AAEBAAAAA
ACAAKEAAAPZBAAAoAAAAEAAAACAAAAABACAAAAAAAAAEAADEDgAAxA4AAAAAAAAAAAAAfwAAAgAAAAAZBwBGXzkfmGpAJapqPyWq
aT4lq2Y9JatmPSWraT4lq2k/JapnPyWqXzcfmBkHAEYAAAAAfwAAAgAAAABIKBR/unJA//aVUf/9lU//+5RP//+WUP//mlH//5pS
//+WUP/9lU///5tS//iWUf+6cUD/SCYUfwAAAAAhDgdFvXJA//+hUv7/jD78/4w//P+VQvz/jD/83Xk2/Nh2Nfz4iT78/Ys+/INH
Ifzxgzr8/6NT/rxxQP8hDgdFXDUenfqUUf7/jT77/IxB//+SQ/+mXS3/QyUV/z0iE/8/IxT/VC8Z/4FHI/81HhH/3Ho5//+RQfv5
k1D+XDUenWo/Jaz+lU///4w//P+URP+MTiX/LBgO/6FcLP/NcTX/xm40/0QlFP8iEwz/MhwQ/997Ov//kUH8/ZRP/2o/JaxpPiWr
/JRP//+TQvzFbTT/KhcO/85xNf//n0j/v2oy/35GIv92QiH/azsd/3hCIf/xhj7//49A/P2VT/9pPiWraT4lq/uUT///lkP8hUok
/3ZBIP//l0X//5dF/+Z/O/9BJBT/6oI8//+XRf//kUP//45B//+NP/z+lVD/aT4lq2k+Jav+lVD//44//POGPv/2ij//8oc//5tX
Kv+WUyj/KxgP/1AsF//wiD7//o5B//+OQv//jT/8/pVQ/2k+JatpPiWr/pVQ//+NP/z/jkL//YxA//uQQv+DSCP/IBEM/3A+H/9g
NRv/uGcw//aOQf/xhT7//44//P6VUP9pPiWraT4lq/6VUP//jT/8/45B//+SQ///k0P//5ZF/2M3HP/TdTb//5ZF//+XRf92QSD/
hUok//+WQ/z7lE//aT4lq2k+Jav9lU///49A/PGGPv94QiH/bDse/25AIP+qXi3/tmUw//+eSf/OcjX/KhcO/8ZtNP//k0L8/JRP
/2k+JatqPyWs/ZRP//+RQfzfezr/MhwQ/yITDP9DJRT/zHM1/9F0Nv+fWSv/LRkP/4xNJf//lET//4w//P6VT/9qPyWsXDUenfmU
UP7/kUH73Ho5/zUeEf+ARyP/VC8Z/z4jE/89IhP/QyUV/6ZdLP//kkP//IxB//+NPvv6lFH+XDUenSEOB0W9cUD//6NT/vGDOvyD
RyH8/Ys+/PeJPfzYdjX83Xk2/P+MP/z/lUL8/4w//P+MPvz/oVL+vXJA/yEOB0UAAAAASCgUf7pyQP/4llH//5tS//2VUP//l1D/
/5pS//+aUv//llD/+5RP//2VT//2lVH/unJA/0goFH8AAAAAfwAAAgAAAAAZBwBHXzcfmGc/JappPyWqaT4lq2Y9I6tmPSOraT4l
q2o/JapqQCWqXzkfmBkHAEcAAAAAfwAAAigAAAAYAAAAMAAAAAEAIAAAAAAAAAkAAMQOAADEDgAAAAAAAAAAAAAAAAAAAAAAAgAA
AAAAAAAAAAAANBoJAmggDwR3IAwEdyAMBHcgDAR3IAwEdyAMBHcgDAR3IAwEdyAMBHcgDAR3IAwEdyAPBHcaCQJoAAAANAAAAAAA
AAAAAAAAAgAAAAAAAAACAQAAAA4HByQ/IA+1hU4q+7VwQf/Bd0X/wnZF/8J2Rf/CdkX/wnZF/8J2Rf/CdkX/wnZF/8J2Rf/CdkX/
wHVF/751RP+1b0D/hU4q+z8gD7QHBwckAQAAAAAAAAIAAAABBwAHI1UuF+feik///6Ve//+dUv3/m0/8/5xP/P+bT/z/mk78/5pO
/P+bT/z/m0/8/5pO/P+aTvz/m0/8/6BR/P+jUvz/nlL9/6Ve/96JTv9VLRfnBwAHIgAAAAEAAAABPB8PuOKKT///o1r5+4g8//yJ
Pf/8ij7/+4k9//yKPv//kEH//5JB//+OQP//jkD//5FB//+QQf/+kED/xWsw/5BOJP/2hzz/+4k9//+jWvniik//PB8PuAAAAAAA
AAA0hU0q/v+mXv37iDz//41C//+OQv/9jEH//5FD//+PQv/FbjT/i00m/2s7Hv9pOh7/gEcj/7FiL//4kEP/eUMi/xsPC//beTn/
/5JE//mHPP//pl79hE0q/gAAADMZCQJsuHBB//+eUvz8ij3//41C//2LQP//kkT/23s5/2Q4HP8mFQ3/IRIM/zQdEf8xGxD/KxgP
/ygWDv9ZMRn/WDAZ/zMcEP/Ydzj//5JE//qJPf//nlL8uG9B/xcJAmsfDAR4wnZF//+cT/z8ij7//YxB//+SQ//Sdjf/PyIT/yQU
Df9sPB7/u2gx/8xxNf/ogzz/q2At/1QuGP80HRH/OiAS/zkfEv/Xdzf//5JE//qJPf//nE/8wnZF/x8MBHggDAR3wnZF//+cT/z7
iT7//o9C//CHPv9OKxf/KRcO/6BYKv//kUP//5lG/6BZKv/UdTf/Ui4Y/ykWDv8vGg//LhkP/ykXDv/Ydzf//5JE//qJPf//nE/8
wnZF/yAMBHcgDAR3wnZF//+cT/z5iD3//5VF/5xWKf8gEgz/iUwl//+WRf/6ikD//JRE/59YKv9YMRn/p1ws/3xFIv+FSiT/gEcj
/5hUKP/3ikD//45C//yKPv//nE/8wnZF/yAMBHcgDAR3wnZF//+bT/z9ij7//Y5B/0spFv8vGg//6oI8//6QQv/5ikD//ZJD/8pw
Nf8jEw3/qV0t//+dSP//kkP//5VE//+URP//jkH//41B//yKPv//nE/8wnZF/yAMBHcgDAR3wnZF//+cT/z8ij7//pBD/55YKv+h
WSv//5FD//2MQP//kEP//5ZF/+uCPP8+IhP/MRsP/8xxNf//kkP/+opA//yLQP//jUH//41B//yKPv//nE/8wnZF/yAMBHcgDAR3
wnZF//+cT/z8ij7//41B//+TRP//kkP//o9C/+mBPP9sPB7/bDwe/2k6Hf8+IxP/MxwQ/08rF//xiD7//5BC//uLQP/9jED//41B
//yKPv//nE/8wnZF/yAMBHcgDAR3wnZF//+cT/z8ij7//41B//2MQP/8jED//YxA//+TQ/+UUSf/IBIM/zUdEf86IBL/PiIT/y0Z
D/98RCL//JBC//+SQ///k0T//41B//yKPv//nE/8wnZF/yAMBHcgDAR3wnZF//+cT/z8ij7//41B//+NQf/8i0D/+4tA//uMQP/9
kEL/Zzkd/zQdEf/McTX/4X87/+F8Ov/ceTj//Y9C/6JaK/+eVyr//pBD//yKPv//nE/8wnZF/yAMBHcgDAR3wnZF//+cT/z8ij7/
/41B//+OQf//lET//5RE//+TRP//mEb/8og//zUdEf+/aTL//5lG//+OQf//lET/64I8/y8aD/9LKRb//Y5B//2KPv//m0/8wnZF
/yAMBHcgDAR3wnZF//+cT/z8ij7//45C//eKQP+YVCj/gEcj/4ZKJP98RCH/q2Iu/6ZbK/97RCH//JND//iKQP//lUT/iEsk/yAS
DP+dVin//5VF//mIPf//nE/8wnZF/yAMBHcgDAR3wnZF//+cT/z6iT3//5JE/9h3N/8pFw7/LhkP/y8aD/8qFw7/SSgV//qMQP+q
Xi3//45B//+URP+gWCr/KRcO/04rF//whz7//o9C//uJPv//nE/8wnZF/yAMBHcfDAR4wnZF//+cT/z6iT3//5JE/9d3N/85HxL/
OiAS/zQdEf9ULhj/rGEu/+WCPP/Xdzj/tWQv/249H/8kFA3/PyIT/9N2N///kkP//YxB//yKPv//nE/8wnZF/x8MBHgZCQJsuHBB
//+eUvz6iT3//5JE/9h3OP8zHBD/WDAZ/1kxGf8oFg7/LBgP/zIcEP8yHBD/IhMN/yUVDf9jNxz/23s5//+TRP/9i0D//41C//yK
Pf//nlL8uG9B/xcJAmwAAAA0hU0q/v+mXv35hzz//5JE/9t5Of8bDwv/eUMi//iQQ/+xYi//f0Yj/2g6Hf9rOx7/i00m/8VuNP//
j0L//5JD//2MQf//jkL//41C//uIPP//pl79hE0q/gAAADQAAAABPB8PueOKT///o1r5+4k9//aHPP+QTiT/xWsw//6QQP//kEH/
/5FB//+OP///jkD//5FB//+QQf/8ij7/+4k9//yKPv/8iT3/+4g8//+jWvniik//PB8PuAAAAAEAAAABBwAHI1UuF+jfik///6Ve
//+eU/3/o1P8/6BR/P+bT/z/mk/8/5pP/P+bT/z/m0/8/5pP/P+aT/z/nE/8/5xP/P+cT/z/nVL9/6Ve/96KT/9VLhfnBwAHIwAA
AAEAAAACAQAAAAYGBiVAIA+1hU4q+7VvQf++dUT/wHVE/8J2Rf/CdkX/wnZF/8J2Rf/CdkX/wnZF/8J2Rf/CdkX/wnZF/8F3Rf+1
cEH/hU4q+0AgD7UGBgYlAQAAAAAAAAIAAAAAAAAAAgAAAAAAAAAAAAAANRoJAmkgDwR3IAwEdyAMBHcgDAR3IAwEdyAMBHcgDAR3
IAwEdyAMBHcgDAR3IAwEdyAPBHcaCQJpAAAANQAAAAAAAAAAAAAAAgAAAAAoAAAAIAAAAEAAAAABACAAAAAAAAAQAADEDgAAxA4A
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAwAAAAAAAAAAExMTGhEICDwSBwdGEgcHRhIHB0YSBwdGEgcHRhIHB0YSBwdGEgcHRhIH
B0YSBwdGEgcHRhIHB0YSBwdGEgcHRhIHB0YSBwdGEQgIPBMTExoAAAAAAAAAAAAAAAMAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAEA
AAAAIxcPQSsVC7BKJhLsZDgc/20+IP9tPiH/bT4h/20+If9tPiH/bT4h/20+If9tPiH/bT4h/20+If9tPiH/bT4h/20+If9tPiH/
bT4h/20+IP9kOBz/SiYS7CsVC7AjFw9BAAAAAAAAAAEAAAAAAAAAAAAAAAEAAAADAgEBACcWDYlULBX/uG06//CXWf//o2H//6Vi
/v+lYv7/pWL+/6Vi/v+lYv7/pWL+/6Vi/v+lYv7/pWL+/6Vi/v+lYv7/pWL+/6Vi/v+lYv7/o2H+/6Nh/v+jYf/wl1n/t206/1Qr
Ff8nFg2JAgEBAAAAAAMAAAABfwAAAgEAAAAnFg6JbToc//GWVvz/q2f8/5dQ/v6PRf/9jUP//Y1C//2NQv/9jUL//Y1C//yNQv/7
jEL/+oxC//qMQv/7jEL//IxC//2NQv/9jUL//Y1C//+URf//lEX//o9F//+XUP7/q2f88ZZW/G06HP8nFg6JAQAAAH8AAAIAAAAA
JRQQPlMsFf/1mFb7/6Jg/vuJPv/+ij3//4xA//+NQP//jUD//41B//2MQP/9i0D//49B//+SQ///k0P//5RE//+TQ///kEL//oxA
//yLQP/+jkH/t2Uw/7dlL///jkH//Yo9//uJPv//o2D+9ZdW+1MsFf8lFBA+AAAAAAAAAAAoFQu1u206/v+rZ/z7iT7//41B//+N
Qv//jUH//41B//+NQf/9jED//5JD//+URP/whT7/z3M2/7lnMf+2ZTD/x240/+V/O///j0L//5lG/9h4OP8tGQ//LRkP/9h4OP//
kkT//YxA//uJPv//q2f8u206/ikVC7QAAAAAExMTGkkmEu/0l1n//5dQ/v6LPf//jUL//41B//+NQf/+jEH//o1B//+URP/Udzj/
fkYi/0opFv82HRH/LhkP/y4ZD/8yHBD/QSQU/2U4HP/AbTP/y3A0/zUdEf80HRD/y3A1//+TRP/9jEH//os+//+XUP70l1n/SSYS
7xQUFBkQCAg9ZTgc//+jYv/+j0X//4xA//+NQf//jUH//oxB//+OQv/9j0L/klEn/zgfEv8sGA//KhcO/zIbEP89IhP/PSIT/zMc
EP8uGQ//LRkP/zMbEP9ULxj/PSIS/zEbEP/NcTX//5NE//2MQf//jED//o9F//+jYv9lOBz/EAgIPRIHB0ZtPiD//6Vi/v2NQ///
jUD//41B//6NQf/9jkH/+45C/3ZBIP8sGA7/MhwQ/0AjE/+DSiT/uGYw/9F0Nv/efTr/z3Q2/41PJv9JKBX/OiAS/zUdEf88IRL/
MRsQ/8xxNf//k0T//YxB//+NQP/9jUP//6Vi/m0+IP8SBwdGEgcHRm0+IP//pWL+/Y1D//+NQP//jUH//YxA//+TRP+KTCX/KxgP
/zQdEP9jNhv/23s6//+VRf//jkH/nVcq//+WRf+zYy//US0Y/0cnFf88IRP/PyMT/0AjE/8yHBD/ynA1//+TRP/9jEH//41A//2N
Q///pWL+bT4g/xIHB0YSBwdGbT4g//+lYv79jUP//41A//2MQP//k0P/yG4z/zIcEP8zHBD/Zzkd//iNQf//kkP/+oo///6TQ/9l
OB3/plss/4BHI/8VCwn/LBgP/ysYD/8sGA7/KxcO/y4ZD//Xdzf//5JD//2MQf//jUD//Y1D//+lYv5tPiD/EgcHRhIHB0ZtPiD/
/6Vi/v2NQ///jUD//oxB//+RQv9pOh3/LhkP/0cnFf/qgjz//5FD//yLQP/8i0D//5VE/5NRJ/8uGg//xGwz/6JdLP+bVSn/nVcq
/51XKv+YVCj/vGgx//+OQf/+jUH//41B//+NQP/9jUP//6Vi/m0+IP8SBwdGEgcHRm0+IP//pWL+/Y1D//2MQP//kkP/2ng4/zog
Ev8rGA//mVQp//+WRf/7ikD//o1B//uLQP/+lET/tGQv/yUUDf9fNRv//5RE//+WRf//lUT//5VF//+WRf//k0T//41B//+NQf//
jUH//41A//2NQ///pWL+bT4g/xIHB0YSBwdGbT4g//+lYv79jUP//oxA//+RQ//hfTr/PiIT/z4iE//kfzv//pBC//+OQf//j0L/
/45B//+URP/SdDb/Nx8R/ywYD/+FSSP//5JD//mJP//8i0D/+4tA//yMQP//jUH//41B//+NQf//jUD//Y1D//+lYv5tPiD/EgcH
RhIHB0ZtPiD//6Vi/v2NQ///jUD//o1B//+QQv/hfDr/4Hw6//+QQv/+jUH/9Yg///CFPf/yhj7/8ok//9t5Of9AIxP/OyAS/zAa
D/+8aDH//5RE//2LQP//jUH//41B//+NQf//jUH//41B//+NQP/9jUP//6Vi/m0+IP8SBwdGEgcHRm0+IP//pWL+/Y1D//+NQP//
jUH//oxB//+RQ///kUP//YtA//+RQv/eezn/SCgV/0UmFf9IJxX/RycV/z4iE/8+IhP/OiAS/0YnFf/qgz3//5JD//2MQf/+jEH/
/YxB//+NQf//jUH//41A//2NQ///pWL+bT4g/xIHB0YSBwdGbT4g//+lYv79jUP//41A//+NQf//jUH//YxB//2MQf//jUH//YtA
//+VRP+lWyv/KRcO/zogEv82HhH/LBgP/ysYDv8uGQ//IBIM/1oxGv/zikD//Y1B//+QQv//kUP//oxB//+NQf//jUD//Y1D//+l
Yv5tPiD/EgcHRhIHB0ZtPiD//6Vi/v2NQ///jUD//41B//+NQf//jUH//41B//+NQf//jUH//Y1B//+SQ/9zPx//LhkP/0IkFP+S
USf/nVgq/5xWKf+fWCr/lFIo/996Of//k0P/33s5/+F8Ov//kEL//o1B//+NQP/9jUP//6Vi/m0+IP8SBwdGEgcHRm0+IP//pWL+
/Y1D//+NQP//jUH//41B//+NQf/8jED//ItA//yLQP/6ikD/+45C/+aBPP9GJxX/MBsP/9x5OP//m0f//5RE//+VRP//lUX//5JD
/+N+Ov8+IhP/PiIT/+F9Ov//kUP//oxA//2NQ///pWL+bT4g/xIHB0YSBwdGbT4g//+lYv79jUP//41A//+NQf//jUH//41B//+T
RP//lkX//5VF//+VRf//k0T//51I/8ZuM/8gEgz/nFYp//uTQ//5iT///ItA//iJP///lUT/mVQp/ysYD/86IBL/23g4//+SQ//9
jED//Y1D//+lYv5tPiD/EgcHRhIHB0ZtPiD//6Vi/v2NQ///jUD//41B//6NQf//jkH/vGgx/5hUKP+dVyr/nVcp/51XKv+cVin/
9Ik//4JHI/9eNBv//5NE//6MQf/7i0D//5FD/+qCPP9HJxX/LhkP/2k6Hf//kUL//oxB//+NQP/9jUP//6Vi/m0+IP8SBwdGEgcH
Rm0+IP//pWL+/Y1D//+NQP/9jEH//5JD/9d3N/8uGQ//KxcO/ywYDv8rGA//LBgP/xcMCf9zPx//+I5B/180G//nfzv//Y5B//+R
Q//4jUH/Zzkd/zMcEP8yGxD/yG8z//+TQ//9jED//41A//2NQ///pWL+bT4g/xIHB0YSBwdGbT4g//+lYv79jUP//41A//2MQf//
k0T/ynA1/zIcEP9AIxP/PyMT/zwhE/9HJxX/Ui4Y/7BiLv//nUj/0HM2/9V2N///mkf/2ns5/2M2G/80HRD/KxgP/4pMJf//k0T/
/YxA//+NQf//jUD//Y1D//+lYv5tPiD/EgcHRhIHB0ZtPiD//6Vi/v2NQ///jUD//YxB//+TRP/McTX/MRsQ/zwhEv81HRH/OiAS
/0ooFv+OUCf/0XU3/957Of/bejn/tWQv/4NJJP9AIxP/MhwQ/ywYDv92QSD/+45C//2NQf/+jUH//41B//+NQP/9jUP//6Vi/m0+
IP8SBwdGEAgIPWU4HP//o2L//o9F//+MQP/9jEH//5NE/81xNf8xGxD/PSIS/1QuGP8zHBD/LRkP/y4ZD/8zHBD/PiIT/zshEv8z
HBD/KxcO/y0YD/83HhL/kVEn//2PQv//jkL//oxB//+NQf//jUH//4xA//6PRf//o2H/ZTgc/xAICD0TExMaSSYS8PWXWf//l1D+
/os9//2MQf//k0T/y3A1/zQdEP81HRH/y3A0/8BtM/9kOBz/QCMU/zIcEP8uGQ//LhoP/zUdEf9KKRb/fUYi/9N2N///lET//41B
//6MQf//jUH//41B//+NQv/+iz7//5dQ/vSXWf9JJhLvFBQUGQAAAAAoFQu1vG46/v+rZ/z7iT7//YxA//+SRP/YeDj/LRkP/y0Z
D//YeDj//5lG//+PQv/kfjv/xW0z/7ZkMP+5ZjD/z3I2//CFPf//lET//5JD//2MQP//jUH//41B//+NQf//jUL//41B//uJPv//
q2f8u206/ikVC7QAAAAAAAAAACQUED9ULBX/9phW+/+iYP77iT7//Yo9//+OQf+3ZS//t2Uv//6OQf/8iz///oxA//+QQv//k0P/
/5RD//+TQ///kkP//49B//2LQP/9i0D//41A//+NQP//jUD//4xA//6KPf/7iT7//6Jg/vaYVvtTLBX/JRQQPgAAAAB/AAACAQAA
ACYWDoptOxz/8pZW/P+rZ/z/l1D+/o9F//+URv//lEb//Y1D//2NQ//9jUP//I1D//uMQv/6jEL/+oxC//uMQv/8jUP//Y1D//2N
Q//9jUP//Y1D//2NQ//+j0X//5dQ/v+rZ/zxllb8bTsc/ycWDokBAAAAfwAAAgAAAAEAAAADAgEBACYWDopULBX/uG07//CXWf//
o2H//6Nh/v+jYf7/pWL+/6Vi/v+lYv7/pWL+/6Vi/v+lYv7/pWL+/6Vi/v+lYv7/pWL+/6Vi/v+lYv7/pWL+/6Vi/v+jYf/wl1n/
uG06/1QsFf8nFg6JAgEBAAAAAAMAAAABAAAAAAAAAAAAAAABAAAAACYXD0IrFQuxSiYS7GU4HP9tPiD/bT0g/209IP9tPSD/bT0g
/209IP9tPSD/bT0g/209IP9tPSD/bT0g/209IP9tPSD/bT0g/209IP9tPiD/ZTgc/0omEuwsFQuxIhcPQgAAAAAAAAABAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAACAAAAAAAAAAASEhIbEAgIPRIHB0YSBwdGEgcHRhIHB0YSBwdGEgcHRhIHB0YSBwdGEgcHRhIHB0YS
BwdGEgcHRhIHB0YSBwdGEgcHRhIHB0YQCAg9ExMTGgAAAAAAAAAAAAAAAwAAAAAAAAAAAAAAACgAAAAwAAAAYAAAAAEAIAAAAAAA
ACQAAMQOAADEDgAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAABVAAADAAAAAQAAAAAAAAAAAAAAAAIBAQADAgEAAwIB
AAMCAQADAgEAAwIBAAMCAQADAgEAAwIBAAMCAQADAgEAAwIBAAMCAQADAgEAAwIBAAMCAQADAgEAAwIBAAMCAQADAgEAAwIBAAMC
AQADAgEAAwIBAAMCAQACAQEAAAAAAAAAAAAAAAAAAAAAAVUAAAMAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAFUAAAMAAAAAAAAAAEgmGDU1HhJ8LhoQrioXD8spFg7VKRYO1ikWDtYpFg7WKRYO1ikWDtYpFg7WKRYO1ikWDtYpFg7W
KRYO1ikWDtYpFg7WKRYO1ikWDtYpFg7WKRYO1ikWDtYpFg7WKRYO1ikWDtYpFg7WKRYO1ikWDtUqFw/LLhoQrjUeEnxEJxg0AAAA
AAAAAABVAAADAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAABAAAAAQAAAABFJRQ+Mx4Ruy8ZEP9GJRP/ZzcZ/39F
IP+GSiP/hkok/4ZKJP+GSiT/hkok/4ZKJP+GSiT/hkok/4ZKJP+GSiT/hkok/4ZKJP+GSiT/hkok/4ZKJP+GSiT/hkok/4ZKJP+G
SiT/hkok/4ZKJP+GSiT/hkok/4ZKI/9+RSD/ZzcZ/0YlE/8vGRD/NBwRukUlFD4AAAAAAAAAAQAAAAEAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAEAAAACAAAAAD0iE4UvGxD/VS4W/6ZdK/7oikn7/59d/P+pZv3/rGn9/6xq/f+sav3/rGr9/6xq/f+sav3/rGr9/6xq
/f+sav3/rGr9/6xq/f+sav3/rGr9/6xq/f+sav3/rGr9/6xq/f+sav3/rGr9/6xq/f+sav3/rGr9/6xq/f+saf3/qWb9/59d/OiK
SfumXSv+VS0W/y8bEP89IhOEAAAAAAAAAAIAAAABAAAAAAAAAAAAAAAAAAAAAVUAAAMAAAAAOyATnzUdEv+KSiH99ZFL/P+sa///
qW3//59g//2YVv/8lVH//JVQ//yVUP/8lVD//JVQ//yVUP/8lVD//JVQ//yVUP/8lVD//JVQ//yVUP/8lVD//JVQ//yVUP/8lVD/
/JVQ//yVUP/8lVD//JVQ//yVUP/7lFD/+ZRQ//uVUf/9mVb//59g//+pbf//rGv/9JFL/IlKIf01HRL/OyARngAAAABVAAADAAAA
AAAAAAAAAAAAVQAAAwAAAAA9IBGENR0S/6NXJ/r/olv+/6pw//yZV//+jkP//4s+//+LPf//iz7//4s+//+LPv//iz7//4s+//+L
Pv//iz7//4s+//+LPv//iz7//4s+//+LPv//iz7//4s+//+LPv//iz7//4s+//+LPv//iz7//4s+//6LPv//jT///5FB//+NP//+
ij3//4s+//6OQ//8mVf//6pw//+iW/6iVyj6NR0S/z4hE4MAAAAAVQAAAwAAAABVAAADAAAAAEQmFTwwGxD/i0oi+/+iW/78p27/
/pFK//+KPf//jUD//41C//+NQv//jUL//41C//+NQv//jUL//41C//+NQv//jUL//41B//6NQf/8jEH//IxB//yMQf/8jEH//IxB
//yMQf/9jEH//o1B//+NQv//jUL//o1B//+QQ//0hz//zXI2//SHP///kEP//o1B//+NQP//ij3//pFK//ynbv//olv+i0sh+zAb
EP9FJhU7AAAAAFUAAAN/AAAC//8AATIbEcBVLRf/95FL/P6qcP/+kkr//4s9//+NQv//jUH//41B//+NQf//jUH//41B//+NQf//
jUH//41B//6NQf/8i0D//oxB//+QQv//lET//5RE//+URP//lET//5RE//+URP//kkP//45B//yLQP/8jED//o9C/+2EPf9cMxr/
KhgO/1wzGv/thD3//49C//6NQf//jUL//4s9//6SSv/9qnD/95FL/FQtFv8yGxHAAQEAAH8AAAIAAAAARigUMy4aD/6qXSz+/6xq
//yZWP//iz3//41C//+NQf//jUH//41B//+NQf//jUH//41B//+NQf//jUH//YtA//+OQf//lET//5BC/+eAO//BazL/plws/5VS
KP+SUSf/nFYp/7NjL//Udjf/+IlA//+URP//kEL//ZNE/7dlL/8pFg7/QiQU/ygWDv+4ZTD//5RE//yLQP//jUH//41C//+LPf/8
mVj//6tq/6ldK/4uGg/+RygUMgAAAAAAAAAANh4SfkYlE//sikn7/qlt//6NQ///jUD//41B//+NQf//jUH//41B//+NQf//jUH/
/41B//6MQf/9jEH//5RE//aKQP+wYy//ajse/0EkFP8xGxD/LBgP/y4ZD/8uGQ//LRkP/y0ZD/84HxH/Ui0Y/41OJv/YeDj//5tH
/7pnMP8sGA//QCQU/y0ZD/+2ZC///5VE//yLQP//jUH//41B//+NQP/+jkP//qlt/+uKSPtGJRP/NR4SfAAAAAAAAAAALhoPsGg3
Gf//n178/p9g//+LPf//jUL//41B//+NQf//jUH//41B//+NQf//jUH//oxB//+PQv//kkP/u2gx/1UvGP8uGQ//MRsQ/zogEv8/
IxP/PyMT/z0iE/89IhP/PiIT/0AjE/89IhP/NR0R/y0ZD/82HhH/jlAn/6NaK/8uGg//PyMT/ywYD/+2ZC///5VE//yLQP//jUH/
/41B//+NQv//iz3//p9g//+fXfxoNxn/LRoQrgAAAAACAQEAKhcPzH9EIP//qWb9/ZhV//+LPf//jUL//41B//+NQf//jUH//41B
//+NQf/+jEH//5BC//aLQP+BRyP/LhoP/zQcEf8/IxP/PiIT/zMcEP8tGQ//MBoQ/zYeEf85HxL/MxwQ/ysYDv8sGA//NR0R/z0i
E/85IBL/MBoP/zshEv86IBL/PSIT/ywYD/+2ZC///5VE//yLQP//jUH//41B//+NQv//iz3//ZhW//+oZv1/RSD/KhcPywIBAAAD
AgEAKRYO1YZKJP//rGn9/JVR//+LPv//jUL//41B//+NQf//jUH//41B//6MQf//j0L/8Yg//2U4HP8rGA7/PSIT/z8iE/8yGxD/
MxwQ/1wzGv+TUij/uWcx/9J0Nv/TdTb/xm40/69hLv+HSyX/Ui0Y/zogEv87IBL/PCET/zogEv86IBL/PSIT/ywYD/+2ZC///5VE
//yLQP//jUH//41B//+NQv//iz7//JVR//+saf2GSiP/KRYO1QMCAQADAgEAKRYO1oZKJP//rGr9/JVR//+LPv//jUL//41B//+N
Qf//jUH//oxB//2OQv/4jEH/aDkd/ywYD/8/IxP/OyES/y4ZD/9hNRv/xG40//uMQf//mkb/zXE1/+eAO///lkX//5VF//eJP/+s
YC3/g0kj/0IlFP85HxL/OiAS/zogEv86IBL/PSIT/ywYD/+2ZC///5VE//yLQP//jUH//41B//+NQv//iz7//JVR//+sav2GSiT/
KRYO1gMCAQADAgEAKRYO1oZKJP//rGr9/JVR//+LPv//jUL//41B//+NQf//jUH//YxA//+TRP+KTCb/KhgO/z8jE/87IBL/MRsQ
/5NSJ//7jkH//5NE//2MQP/8kkP/wGoy/2U4HP/9kEL/9Yg//1syGv8kFAz/MRsQ/zkgEv86IBL/OiAS/zogEv86IBL/PSIT/y0Z
D/+2ZC///5VE//yLQP//jUH//41B//+NQv//iz7//JVR//+sav2GSiT/KRYO1gMCAQADAgEAKRYO1oZKJP//rGr9/JVR//+LPv//
jUL//41B//+NQf/9jED//5NE/8huNP8xGxD/PCES/zwhE/8xGxD/pVsr//+WRP/+jUH//ItA//2MQf//kEL/6oI8/zAbEP+lWiv/
8oU9/zAaEP89IhP/PyIT/zwhE/88IRL/PCES/zwhEv88IRL/PyMT/ygWDv+4ZTD//5RE//yLQP//jUH//41B//+NQv//iz7//JVR
//+sav2GSiT/KRYO1gMCAQADAgEAKRYO1oZKJP//rGr9/JVR//+LPv//jUL//41B//+NQf/+jUH//I5B/2I2HP8xGxD/PyMT/y4Z
D/+OTib//5VE//uLQP/+jEH//41B//6NQf//jkL/+Ik//1QuGP8wGxD/1HU3/4pNJf8rFw7/MhsQ/zAbEP8wGxD/MBsQ/zAbEP8x
GxD/LhkP/1syGv/thD3//49C//6NQf//jUH//41B//+NQv//iz7//JVR//+sav2GSiT/KRYO1gMCAQADAgEAKRYO1oZKJP//rGr9
/JVR//+LPv//jUL//41B//2LQP//k0T/x24z/zEbEP8+IhP/NBwQ/1YvGf/3ikD//Y5C//6MQf//jUH//41B//+NQf/+jEH//5FD
/2w7Hv8pFw7/WDAZ//WIPv/Rdzf/y3A1/81yNf/NcTX/zXE1/81xNf/NcTX/zXE1//SHPv//kEL//oxB//+NQf//jUH//41B//+N
Qv//iz7//JVR//+sav2GSiT/KRYO1gMCAQADAgEAKRYO1oZKJP//rGr9/JVR//+LPv//jUL//41B//2MQf//kkP/gEcj/y4aD/8/
IxP/LxoP/7VjL///lET//ItA//+NQf//jUH//41B//+NQf/9jED//5NE/4ZKJP8xHBD/LxoQ/4BGIv//mEb//5JD//+TRP//k0T/
/5NE//+TRP//k0T//5NE//+OQv/+jEH//41B//+NQf//jUH//41B//+NQv//iz7//JVR//+sav2GSiT/KRYO1gMCAQADAgEAKRYO
1oZKJP//rGr9/JVR//+LPv//jUL//41B//+NQf//jkH/Vi8Z/zUdEf85HxL/SCgV//SHPv/+j0H//o1B//+NQf//jUH//41B//+N
Qf/8i0D//5RE/6VbK/8sGA//QCMT/y4ZD/+yYi7//5NE//qKP//9jEH//YxA//2MQP/9jED//YxA//6NQf//jUH//41B//+NQf//
jUH//41B//+NQv//iz7//JVR//+sav2GSiT/KRYO1gMCAQADAgEAKRYO1oZKJP//rGr9/JVR//+LPv//jUL//41B//2MQP//kkP/
mFQo/ysXDv8qFw7/mlUp//+TRP/9jED//41B//2MQf/7i0D//ItA//yLQP/5iT///JJD/71pMf8wGhD/PSIT/zgfEv8/IxP/4H06
//+RQ//9jED//41B//+NQf//jUH//41B//+NQf//jUH//41B//+NQf//jUH//41B//+NQv//iz7//JVR//+sav2GSiT/KRYO1gMC
AQADAgEAKRYO1oZKJP//rGr9/JVR//+LPv//jUL//41B//+NQf//jkH//45B/8RtM//FbTP//45B//+NQf//jUH//4xB//+SQ///
l0X//5VF//+WRf//lEX//5pH/+iAPP89IRL/OR8S/z0iE/8wGxD/ZDcc//uNQv/9jUH//o1B//+NQf//jUH//41B//+NQf//jUH/
/41B//+NQf//jUH//41B//+NQv//iz7//JVR//+sav2GSiT/KRYO1gMCAQADAgEAKRYO1oZKJP//rGr9/JVR//+LPv//jUL//41B
//+NQf//jUH//41B//+TRP//k0T//41B//+NQf/+jED//5FD/8ZtM/+UUif/n1gq/5xWKf+cVir/nFgq/5RSJ/8/IhP/OR8S/zog
Ev8+IhP/LBgO/5RSJ///lET//ItA//+NQf//jUH//41B//+NQf//jUH//41B//+NQf//jUH//41B//+NQv//iz7//JVR//+sav2G
SiT/KRYO1gMCAQADAgEAKRYO1oZKJP//rGr9/JVR//+LPv//jUL//41B//+NQf//jUH//41B//yMQP/8jED//41B//+NQf/+jEH/
/5BC/9p5Of82HhH/JxUO/ywYD/8rGA7/KxcO/ywYD/85IBL/OiAS/zogEv86IBL/OyAS/zMdEP/HbzP//5NE//2LQP//jUH//41B
//+NQf//jUH//41B//+NQf//jUH//41B//+NQv//iz7//JVR//+sav2GSiT/KRYO1gMCAQADAgEAKRYO1oZKJP//rGr9/JVR//+L
Pv//jUL//41B//+NQf//jUH//41B//+NQf//jUH//41B//+NQf//jUH//YtA//+WRf+/ajL/MxwQ/0AjE/8+IhP/PiIT/z0iE/88
IRL/PCET/zwhEv88IRL/PiIT/zcfEf9NKxf/74Y+//+QQ//+jEH//41B//yMQP/8jED//41B//+NQf//jUH//41B//+NQv//iz7/
/JVR//+sav2GSiT/KRYO1gMCAQADAgEAKRYO1oZKJP//rGr9/JVR//+LPv//jUL//41B//+NQf//jUH//41B//+NQf//jUH//41B
//+NQf//jUH//41B//yMQP//k0P/hUkj/y0ZD/89IhP/OiAS/zogEv8yHBD/MBoQ/zAbEP8wGxD/MBoQ/zQdEP8kFA3/bDse//mN
Qf/+jUH//o1B//+TRP//k0T//41B//+NQf//jUH//41B//+NQv//iz7//JVR//+sav2GSiT/KRYO1gMCAQADAgEAKRYO1oZKJP//
rGr9/JVR//+LPv//jUL//41B//+NQf//jUH//41B//+NQf//jUH//41B//+NQf//jUH//41B//6MQf/9jkL/84k//1QuGP80HBH/
OyAS/z4iE/+5ZzD/zXQ2/8xxNf/NcTX/zXE1/81xNf/OcjX/yW80//aIP///jkL//41B/8VtM//EbTP//45B//+OQf//jUH//41B
//+NQv//iz7//JVR//+sav2GSiT/KRYO1gMCAQADAgEAKRYO1oZKJP//rGr9/JVR//+LPv//jUL//41B//+NQf//jUH//41B//+N
Qf//jUH//41B//+NQf//jUH//41B//+NQf/9i0D//5ND/89yNf82HhH/PCET/zIbEP/KcDT//5lG//+RQ///k0T//5NE//+TRP//
k0T//5RE//+NQf//kkP/mlUp/yoXDv8rFw7/mVQo//+SQ//9jED//41B//+NQv//iz7//JVR//+sav2GSiT/KRYO1gMCAQADAgEA
KRYO1oZKJP//rGr9/JVR//+LPv//jUL//41B//+NQf//jUH//41B//+NQf/+jUH//YxA//2MQP/9jED//YxA//2MQP/9jEH/+oo/
//+TRP+aVSn/LxoQ/zAaEP+OTib//ZND//qKP//9jED//YxA//2MQP/9jED//ItB//6PQf/0hz7/SCgV/zkfEv81HRH/Vi8Z//+O
Qf//jUH//41B//+NQv//iz7//JVR//+sav2GSiT/KRYO1gMCAQADAgEAKRYO1oZKJP//rGr9/JVR//+LPv//jUL//41B//+NQf//
jUH//41B//6MQf//jkL//5NE//+TRP//k0T//5NE//+TRP//k0T//5NE//+TQ//8jkL/aDkd/ygWDv9mOR3//Y9B//6NQf//jUH/
/41B//+NQf//jUH//ItA//+URP+0Yy//LxoP/0AjE/8uGg//gEcj//+SQ//9jEH//41B//+NQv//iz7//JVR//+sav2GSiT/KRYO
1gMCAQADAgEAKRYO1oZKJP//rGr9/JVR//+LPv//jUL//41B//+NQf//jUH//oxB//+QQv/0hz7/zXE1/81xNf/NcTX/zXE1/81x
Nf/NcjX/zHE1/9FzNv/+kUL/4X87/z0iE/9AIxT/6oE7//+QQv/+jEH//41B//+NQf/+jEH//Y5C//eKQP9WLxn/NBwQ/z0iE/8x
GxD/yG40//+TQ//9i0D//41B//+NQv//iz7//JVR//+sav2GSiT/KRYO1gMCAQADAgEAKRYO1oZKJP//rGr9/JVR//+LPv//jUL/
/41B//+NQf/+jUH//49C/+2EPf9bMhr/LhkP/zEbEP8wGxD/MBsQ/zAbEP8wGxD/MRsQ/y0ZD/99RSL//5ZF/7NiL/8kFA3/w2wz
//+TRP/8i0D//41B//6MQf/7i0D//5VE/41NJv8tGQ//PyMT/zEbEP9iNhz//I5B//6NQf//jUH//41B//+NQv//iz7//JVR//+s
av2GSiT/KRYO1gMCAQADAgEAKRYO1oZKJP//rGr9/JVR//+LPv//jUL//41B//+NQf/8i0D//5RE/7hlMP8oFg7/PyMT/zwhEv88
IRL/PCES/zwhEv88IRP/PyIT/z0iE/80HRD/43w6//+XRf9rOx7/hEkk//+WRf/8i0D//ItA//6NQf//lkX/pVsr/zAbEP88IRP/
PCES/zEbEP/IbjT//5NE//2MQP//jUH//41B//+NQv//iz7//JVR//+sav2GSiT/KRYO1gMCAQADAgEAKRYO1oZKJP//rGr9/JVR
//+LPv//jUL//41B//+NQf/8i0D//5VE/7ZkL/8tGQ//PSIT/zogEv86IBL/OiAS/zogEv85IBL/MRsQ/yMTDP9cMxr/8og///uQ
Qv/kfzv/cj8g//aKQP//jUH//5NE//uOQf+UUij/MhsQ/zogEv8/IxP/KhcO/4tNJf//k0T//YxA//+NQf//jUH//41B//+NQv//
iz7//JVR//+sav2GSiT/KRYO1gMCAQADAgEAKRYO1oZKJP//rGr9/JVR//+LPv//jUL//41B//+NQf/8i0D//5VE/7ZkL/8sGA//
PSIT/zogEv86IBL/OiAS/zgfEv9DJRT/hEok/6xgLf/3iT///5ZF//+PQv//l0X/2nk4//GFPf/9kUP/xG00/2E1G/8tGQ//OyES
/z8jE/8sGA//aTkd//iMQf/9jkL//o1B//+NQf//jUH//41B//+NQv//iz7//JVR//+sav2GSiT/KRYO1gMCAQADAgEAKRYO1YZK
I///rGn9/JVR//+LPv//jUL//41B//+NQf/8i0D//5VE/7ZkL/8sGA//PSIT/zogEv86IBL/PCET/zsgEv86IBL/Uy4Y/4hMJf+x
Yi//yG80/9V2N//Qczb/v2oy/5NRJ/9dNBr/MxwQ/zIbEP8+IhP/PSIT/ysYDv9mOBz/8Yg///+PQv/+jEH//41B//+NQf//jUH/
/41B//+NQv//iz7//JVR//+saf2GSiP/KRYO1QMCAQACAQEAKhcPzH9EIP//qWb9/ZhV//+LPf//jUL//41B//+NQf/8i0D//5VE
/7ZkL/8sGA//PSIT/zogEv87IRL/MBoP/zkgEv89IhP/NR0R/ywYD/8sGA//NB0Q/zkgEv83HhH/LxoP/y0ZD/8zHBD/PiIT/z8j
E/80HBH/LxoP/4BHI//2i0D//5BD//6MQf//jUH//41B//+NQf//jUH//41B//+NQv//iz3//ZhW//+oZv1/RSD/KhcPywIBAAAA
AAAALhoPsGg3Gv//n178/p9g//+LPf//jUL//41B//+NQf/8i0D//5VE/7ZkL/8sGA//PyMT/y4aD/+iWiv/kFEn/zYeEf8tGQ//
Nh4R/z0iE/9AIxP/PiIT/z0hE/89IhP/PyMT/z8jE/86IBL/MRsQ/y4ZD/9TLhj/uWcx//+SQ///jkL//oxB//+NQf//jUH//41B
//+NQf//jUH//41B//+NQv//iz3//p9g//+fXfxoNxn/LhoQrwAAAAAAAAAANh4SfkYmE//sikn7/qls//6NQ///jUD//41B//+N
Qf/8i0D//5VE/7ZkL/8tGQ//QCQU/ywYD/+6ZzD//5tH/9d3OP+MTSb/US0X/zcfEf8tGQ//LRkP/y4ZD/8uGQ//LBgP/zEbEP9B
JBT/aTod/7BiL//1ij///5NE//6MQf/+jEH//41B//+NQf//jUH//41B//+NQf//jUH//41B//+NQP/+jUP//qlt/+uKSftGJRP/
NR4SfQAAAAAAAAAARigUMy8aD/6qXSz+/6xq//yZV///iz3//41C//+NQf/8i0D//5RE/7hlMP8oFg7/QiQU/ykWDv+3ZS///ZNE
//+QQv//lET/+Ik//9J1Nv+yYi//m1Yp/5BQJ/+UUif/pVsr/8FrMv/mgDv//5BC//+URP//jkL//YxA//+NQf//jUH//41B//+N
Qf//jUH//41B//+NQf//jUH//41C//+LPf/8mVj//6xq/6pdK/4uGg/+RygUMgAAAAB/AAAC//8AATIbEcFVLhf/+JFL/P6qcP/+
kkr//4s9//+NQv/+jUH//49C/+2EPf9cMxr/KhgO/1wzGv/thD3//49C//yMQP/8i0D//45B//+SQ///lET//5RE//+URP//lET/
/5RE//+URP//kEL//oxB//yLQP/+jUH//41B//+NQf//jUH//41B//+NQf//jUH//41B//+NQf//jUL//4s9//6SSv/9qm//95FL
/FUuFv8yGxHB//8AAX8AAAJVAAADAAAAAEQmFTwwGxD/jEsi+/+iW/78p27//pFK//+KPf//jUD//o1B//+QQ//0hz//zXI2//SH
P///kEP//o1B//+NQv//jUL//o1B//2MQf/8jEH//IxB//yMQf/8jEH//IxB//yMQf/+jUH//41C//+NQv//jUL//41C//+NQv//
jUL//41C//+NQv//jUL//41C//+NQP//ij3//pFK//ynbv//olv+i0sh+zAbEP9EJhU8AAAAAFUAAAMAAAAAVQAAAwAAAAA7IBGE
NR4S/6NXJ/r/o1v+/6pw//yZV//+jkP//4s+//6KPf//jD7//5FA//+MPv/+ij7//4s+//+LPv//iz7//4s+//+LPv//iz7//4s+
//+LPv//iz7//4s+//+LPv//iz7//4s+//+LPv//iz7//4s+//+LPv//iz7//4s+//+LPv//iz3//4s+//6OQ//8mVf//6pw//+i
W/6jVyf6NR4S/z0gE4QAAAAAVQAAAwAAAAAAAAAAAAAAAVUAAAMAAAAAOh8ToDUdEv+KSiL99ZFL/P+sa///qW3//59g//2YVv/7
lVL/+ZRR//uVUv/8llL//JZS//yWUv/8llL//JZS//yWUv/8llL//JZS//yWUv/8llL//JZS//yWUv/8llL//JZS//yWUv/8llL/
/JZS//yWUv/8llL//JZS//yWUv/9mFb//59g//+pbf//rGv/9ZFL/IpKIv01HRL/OyARnwAAAABVAAADAAAAAQAAAAAAAAAAAAAA
AAAAAAEAAAACAAAAADwiE4YwGxD/Vi4W/6heLP7pikn7/59e/P+pZv3/rGn9/6xp/f+saf3/rGn9/6xp/f+saf3/rGn9/6xp/f+s
af3/rGn9/6xp/f+saf3/rGn9/6xp/f+saf3/rGn9/6xp/f+saf3/rGn9/6xp/f+saf3/rGn9/6xp/f+saf3/qWb9/59e/OiKSfuo
XSz+Vi4W/y8bEP89IhOFAAAAAAAAAAIAAAABAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAABAAAAAQAAAABDJxNAMxwRvC8ZEP9HJRP/
ZzcZ/39FIP+GSiP/hkoj/4ZKI/+GSiP/hkoj/4ZKI/+GSiP/hkoj/4ZKI/+GSiP/hkoj/4ZKI/+GSiP/hkoj/4ZKI/+GSiP/hkoj
/4ZKI/+GSiP/hkoj/4ZKI/+GSiP/hkoj/4ZKI/9/RSD/ZzcZ/0clE/8vGhD/Mx4Ru0QoFD8AAAAAAAAAAQAAAAEAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAFUAAAMAAAAAAAAAAEgmGDU3HBJ9LhoQryoXD8wpFg7WKRYO1ikWDtYpFg7WKRYO1ikWDtYp
Fg7WKRYO1ikWDtYpFg7WKRYO1ikWDtYpFg7WKRYO1ikWDtYpFg7WKRYO1ikWDtYpFg7WKRYO1ikWDtYpFg7WKRYO1ikWDtUqFw/L
LhoQrjUcEn1IJhg1AAAAAAAAAABVAAADAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAABVAAADAAAA
AQAAAAAAAAAAAAAAAAIBAQADAgEAAwIBAAMCAQADAgEAAwIBAAMCAQADAgEAAwIBAAMCAQADAgEAAwIBAAMCAQADAgEAAwIBAAMC
AQADAgEAAwIBAAMCAQADAgEAAwIBAAMCAQADAgEAAwIBAAMCAQACAQEAAAAAAAAAAAAAAAAAAAAAAVUAAAMAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAoAAAAQAAAAIAAAAABACAAAAAAAABAAADEDgAAxA4AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAFUAAANVAAADAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAFUAAANVAAADAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAfwAAAgAAAAEAAAAAAAAAAD8VFQxCJRI2QSMTXUAjE3NBJRR8
QCQUfkAkFH5AJBR+QCQUfkAkFH5AJBR+QCQUfkAkFH5AJBR+QCQUfkAkFH5AJBR+QCQUfkAkFH5AJBR+QCQUfkAkFH5AJBR+QCQU
fkAkFH5AJBR+QCQUfkAkFH5AJBR+QCQUfkAkFH5AJBR+QCQUfkAkFH5AJBR+QSUUfEAjE3NBIxNdQiUSNkUXFwsAAAAAAAAAAAAA
AAF/AAACAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAfwAAAgAAAAAA
AAAAPSQSRj4jE544HxHlNB0R/zEbEf8vGhD/LxoQ/y8aEP8vGhD/LxoQ/y8aEP8vGhD/LxoQ/y8aEP8vGhD/LxoQ/y8aEP8vGhD/
LxoQ/y8aEP8vGhD/LxoQ/y8aEP8vGhD/LxoQ/y8aEP8vGhD/LxoQ/y8aEP8vGhD/LxoQ/y8aEP8vGhD/LxoQ/y8aEP8vGhD/LxoQ
/y8aEP8vGhD/MRsR/zQdEf84HxHlPiMTnj4kEkUAAAAAAAAAAH8AAAIAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAABfwAAAgAAAAA4IhE7PiMTuzceEv8yHBH/PiIS/1wyGP+ARB/9lVEl+55WJ/qeVij6nlYo+p5WKPqe
Vij6nlYo+p5WKPqeVij6nlYo+p5WKPqeVij6nlYo+p5WKPqeVij6nlYo+p5WKPqeVij6nlYo+p5WKPqeVij6nlYo+p5WKPqeVij6
nlYo+p5WKPqeVij6nlYo+p5WKPqeVij6nlYo+p5WKPqeVif6lVEl+4BEH/1cMRj/PiIS/zIcEf83HhL/PyITujkeEToAAAAAfwAA
AgAAAAEAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAABAAAAAAAAAAA8IhJ+OiAS/DEcEf9PKhb+nFQm+9x7
Ov77lE3+/59a//+mYv//qmf//6tp//+raf//q2n//6tp//+raf//q2n//6tp//+raf//q2n//6tp//+raf//q2n//6tp//+raf//
q2n//6tp//+raf//q2n//6tp//+raf//q2n//6tp//+raf//q2n//6tp//+raf//q2n//6tp//+raf//q2n//6pn//+mYv//nln/
+5NN/tx7Ov6cVSb7TioW/jEcEf86IBL7PSISfQAAAAAAAAAAAAAAAQAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAABAAAA
ASoAAAY+IBKjOiAS/zgfEv6SUCT874hB//+iW///qm3//6px//6ob//8o2j/+6Fk//ufYv/7n2L/+59i//ufYv/7n2L/+59i//uf
Yv/7n2L/+59i//ufYv/7n2L/+59i//ufYv/7n2L/+59i//ufYv/7n2L/+59i//ufYv/7n2L/+59i//ufYv/7n2L/+59i//ufYv/7
n2L/+59i//ufYv/7n2L/+59i//uhZP/8o2n//qhv//+qcf//qm3//6Fb/+6IQf+STyT8Nx4S/jsgEv8+IRKiKgAABgAAAAIAAAAB
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAABVQAAAwAAAAE8IBKkOSAT/0QlFPvFbDH+/51S//+obP/8qHD//p9h//+WT///j0T//41B
//+NQP//jED//4xA//+MQP//jED//4xA//+MQP//jED//4xA//+MQP//jED//4xA//+MQP//jED//4xA//+MQP//jED//4xA//+M
QP//jED//4xA//+MQP//jED//4xA//+MQP//jED//4xA//+MQP//jED//oxA//6MQP//jED//41B//+PRP/+lk///p9h//yocP//
qGz//51S/8RrMf5EJRX7OSAT/zwgEqQAAAAAVQAAAwAAAAEAAAAAAAAAAAAAAAAAAAAAVQAAAwAAAAA7IhJ9OiET/0QlFPvVdTX/
/6Ja//upcv/+o2X//5NK//+MPv//iz7//4xA//+NQf//jUH//41B//+NQf//jUH//41B//+NQf//jUH//41B//+NQf//jUH//41B
//+NQf//jUH//41B//+NQf//jUH//41B//+NQf//jUH//41B//+NQf//jUH//41B//+NQf//jUH//41B//+NQf//jUH//YxB//+O
Qv//jkL//YxB//+NQf//jED//4s+//+MPv//k0r//qNl//upcf//olr/1XY2/0MlFPs6IRP/PSASfQAAAABVAAADAAAAAAAAAAAA
AAAAfwAAAgAAAAA8IBI3OyAS+zceEvzGbDH+/6Ja//upc///nlz//41A//+MP///jUH//41C//+NQf//jUH//41B//+NQf//jUH/
/41B//+NQf//jUH//41B//+NQf//jUH//41B//+NQf//jUH//41B//+NQf//jUH//41B//+NQf//jUH//41B//+NQf//jUH//41B
//+NQf//jUH//41B//+NQf//jUH//41B//+SQ//4iUD/+IlA//+SQ///jUH//41B//+NQv//jUH//4w///+NQP//nlz/+6lz//+i
Wv/GbDH+Nx8S/DsgEvs4IRI2AAAAAH8AAAIAAAAAAAAAAP8AAAEAAAABPSESvzEbEf+TTyT8/51S//ypcv//nlz//4s///+NQf//
jUL//41B//+NQf//jUH//41B//+NQf//jUH//41B//+NQf//jUH//41B//+NQf//jUH//41B//+NQf/+jUH//oxB//yLQP/8i0D/
/YxB//6NQf//jUH//o1B//2MQP/8i0D//YxA//6MQf//jUH//41B//+NQf//jUH//4xB//+QQv+oXSz/TSoW/00qFv+oXSz//5BC
//+MQf//jUH//41B//+NQv//jUH//4s///+eXf/8qXH//51S/5NQJPwxGxH/PCESvgAAAAH/AAABAAAAAFUAAAMAAAAAPyESRDcf
Ef9PKxf984hB//6pbP/+omX//41A//+MQP//jUH//41B//+NQf//jUH//41B//+NQf//jUH//41B//+NQf//jUH//41B//+NQf//
jUH//41B//6MQf/8i0D//41B//+RQ///lET//5VE//+RQ///j0L//49C//+QQv//kkP//5VF//+TRP//j0L//o1B//yLQP/+jUH/
/YxB//+SQ//IbzT/MBoQ/zUdEf81HRH/MBoQ/8hvNP//kkP//YxA//+NQf//jUH//41B//+MQP//jUD//qJm//6obP/yh0D/TioW
/TceEf89IhNCAAAAAFUAAANVAAADAAAAAD0iE6ExGxH/nVUm+/+iW//9qHH//5JK//+LP///jUL//41B//+NQf//jUH//41B//+N
Qf//jUH//41B//+NQf//jUH//41B//+NQf//jUH//oxB//2MQf//kUP//5RE//yMQf/cejn/smMv/5VSKP+ARyP/dEAg/3I/H/93
QiH/h0ol/59YKv/BazL/64I8//+QQv//lET//45C//iJP///lkX/nFYp/ysYDv8/IxP/PyMT/ysYD/+cVin//5ZF//uLQP//jUH/
/41B//+NQf//jUL//4s///+TSv/9qHH//6Fb/51VJvsxHBH/PiMTnwAAAABVAAADAAAAAEUuFws4HxHmPiIS/+B8O/3+qm3//Z9g
//+MP///jUL//41B//+NQf//jUH//41B//+NQf//jUH//41B//+NQf//jUH//41B//+NQf//jUH//YtA//+QQ///kkT/3306/5pV
Kf9dNBr/PCES/zEbEP8rGA7/LhkP/zAaEP8wGxD/MBoP/y0ZD/8sGA//NR0R/0QmFP9wPh//tGMv//WHPv//kkP//5dF/5pVKf8r
Fw7/PiIT/z4iE/8qFw7/nFYp//+WRf/7i0D//41B//+NQf//jUH//41B//+NQv//jD///aBh//6qbf/eezr9PSES/zgfEeVMGRkK
AAAAAAAAAAA/JBI4Mx0R/14yGP/9k03//6px//+WUP//iz7//41C//+NQf//jUH//41B//+NQf//jUH//41B//+NQf//jUH//41B
//+NQf/+jEH//o1B//+URP/hfjv/g0kj/z8jE/8tGQ//MxwQ/zkgEv88IRL/PSIT/z0iE/89IRP/PSET/z0iE/89IhP/PSIT/zsh
Ev84HxH/MBsP/y8aD/9RLRf/oVkr//+TRP+lWyv/KBYO/z4iE/8+IhP/KhcO/5xWKf//lkX/+4tA//+NQf//jUH//41B//+NQf//
jUL//4s///+WUP//qnH//ZNM/10yGP8zHRH/QiESNgAAAAAAAAAAQSMSXjAbEf+BRR/9/59a//6ob///j0T//41A//+NQf//jUH/
/41B//+NQf//jUH//41B//+NQf//jUH//41B//+NQf/9jED//49C//+PQv+jWiv/QiQU/y4ZD/85HxL/PSIT/zwhEv87IRL/PCET
/z0iE/88IRL/OyAS/zogEv87IRL/PSIT/z0iE/88IRL/OyES/zwhE/89IRP/NR0R/yoXDv9rOh3/dUEg/zAbEP88IRL/PiIT/yoX
Dv+cVin//5ZF//uLQP//jUH//41B//+NQf//jUH//41B//+NQP//j0X//qhv//+eWv+BRB/9MBsR/0EjE10AAAAAAAAAAEIjE3Mv
GhD/lVEl+/+nY//8o2j//41B//+NQf//jUH//41B//+NQf//jUH//41B//+NQf//jUH//41B//+NQf/9jEH//5FD/+2GPv9zPx//
LRkP/zgfEv89IhP/OyAS/zshEv89IRP/OB8S/zEbEP8rGA7/MBoQ/zYeEf83HhH/NR0R/y4ZD/8sGA//MxwQ/zkgEv88IRL/OiAS
/zshEv89IhP/MxwQ/zQdEf87IBL/OiAS/z4iE/8qFw7/nFYp//+WRf/7i0D//41B//+NQf//jUH//41B//+NQf//jUH//41B//yk
af//p2L/lVEl+y8aEP9AIxNzAAAAAAAAAABBJBR9LxoQ/51VKPr/q2f/+6Bk//+NQP//jUH//41B//+NQf//jUH//41B//+NQf//
jUH//41B//+NQf/9jED//5FD/+WAO/9ZMRn/LRkP/z0iE/87IBL/OiAS/z0iE/81HRH/LhkP/0EkFP9sPB7/mVQp/7dlMP/DbDP/
x240/8BrMv+qXi3/iEwl/1wzGv87IBL/MRwQ/zogEv86IBL/OiAS/zwhEv87IRL/OiAS/zogEv8+IhP/KhcO/5xWKf//lkX/+4tA
//+NQf//jUH//41B//+NQf//jUH//41B//+NQP/7oGT//6tn/51WKPovGhD/QSIUfAAAAAAAAAAAQCQUfi8aEP+eVij6/6to//ug
Y///jED//41B//+NQf//jUH//41B//+NQf//jUH//41B//+NQf/+jEH//5BC/+mCPf9ULhj/MBsQ/z4iE/86IBL/OyES/zogEv8u
Gg//USwX/6FZK//lfzv//5FD//+OQf/ZeTj//5dF//+RQ///k0T//5VF//+YRv/0iD//w240/3dCIP87IBL/OiAS/zogEv86IBL/
OiAS/zogEv86IBL/PiIT/yoXDv+cVin//5ZF//uLQP//jUH//41B//+NQf//jUH//41B//+NQf//jED/+6Bj//+raP+eVij6LxoQ
/0AkFH4AAAAAAAAAAEAkFH4vGhD/nlYo+v+raP/7oGP//4xA//+NQf//jUH//41B//+NQf//jUH//41B//+NQf/+jEH//Y5C//eL
QP9kNxz/LxkP/z4iE/85IBL/PCES/zYeEf83HhH/klEn//CGPv//lET//5BC//+NQf/3ikD/cj8g/9Z3N//9kUP/+4o///2OQf+l
Wyv/TisX/00rF/9NKxb/OiAS/zogEv86IBL/OiAS/zogEv86IBL/OiAS/z4iE/8qFw7/nFYp//+WRf/7i0D//41B//+NQf//jUH/
/41B//+NQf//jUH//4xA//ugY///q2j/nlYo+i8aEP9AJBR+AAAAAAAAAABAJBR+LxoQ/55WKPr/q2j/+6Bj//+MQP//jUH//41B
//+NQf//jUH//41B//+NQf//jUH//YxA//+SQ/+MTSX/LBgP/z4iE/85IBL/PCES/zQdEf9FJhX/xW40//+URP//j0L//ItA//6M
Qf/8jED//5RE/39GIv9ZMRr/+o5B//6TQ//HbzT/MBoQ/zQcEP82HRH/NR0R/zogEv86IBL/OiAS/zogEv86IBL/OiAS/zogEv8+
IhP/KhcO/5xWKf//lkX/+4tA//+NQf//jUH//41B//+NQf//jUH//41B//+MQP/7oGP//6to/55WKPovGhD/QCQUfgAAAAAAAAAA
QCQUfi8aEP+eVij6/6to//ugY///jED//41B//+NQf//jUH//41B//+NQf//jUH//YtA//+SQ//JbzT/Mx0Q/zsgE/86IBL/PCES
/zQdEf9KKBb/2nk4//+URP/8i0D//oxB//+NQf//jUH//ItA//+VRP+mXCz/HxIM/5dSKP//nEj/mFQp/y0ZDv9AJBT/OyES/zsh
Ev87IBL/OyAS/zsgEv87IBL/OyAS/zsgEv87IBL/PyMT/ysYDv+cVin//5ZF//uLQP//jUH//41B//+NQf//jUH//41B//+NQf//
jED/+6Bj//+raP+eVij6LxoQ/0AkFH4AAAAAAAAAAEAkFH4vGhD/nlYo+v+raP/7oGP//4xA//+NQf//jUH//41B//+NQf//jUH/
/41B//6NQf/6jEH/YTUb/zIcEP88IRP/OyES/zgfEf8+IhP/03Y3//+URP/7i0D//41B//+NQf//jUH//41B//yMQP//lET/v2kx
/zUdEf80HRD/0nQ2/9N1Nv8tGQ//NB0R/zgfEf83HhH/Nx4R/zceEf83HhH/Nx4R/zceEf83HhH/OB8R/zQdEf8wGhD/yG80//+S
Q//9jED//41B//+NQf//jUH//41B//+NQf//jUH//4xA//ugY///q2j/nlYo+i8aEP9AJBR+AAAAAAAAAABAJBR+LxoQ/55WKPr/
q2j/+6Bj//+MQP//jUH//41B//+NQf//jUH//41B//yLQf//lET/u2cx/zAbEP88IRP/OiAS/zwhE/8wGw//rmAt//+VRP/8i0D/
/41B//+NQf//jUH//41B//+NQf/+jEH//5FC/9p4OP8+IhP/NBwQ/08sF//0hz//ql8t/0sqFv9EJRX/RSYV/0UmFf9FJhX/RSYV
/0UmFf9FJhX/RSYV/0QlFf9NKxf/qF0s//+QQv//jEH//41B//+NQf//jUH//41B//+NQf//jUH//41B//+MQP/7oGP//6to/55W
KPovGhD/QCQUfgAAAAAAAAAAQCQUfi8aEP+eVij6/6to//ugY///jED//41B//+NQf//jUH//41B//+NQf/+jUH//o9C/2s7Hf8x
Gw//PCET/zwiEv8xGxD/azsd//6QQv/8jEH//o1B//+NQf//jUH//41B//+NQf//jUH//oxB//+OQv/yhj7/RycV/zogEv8vGg//
eUMh//+VRf/2iT//84c+//WHPv/0hz7/9Ic+//SHPv/0hz7/9Ic+//WHPv/0hz7/+YpA//+SQ///jUH//41B//+NQf//jUH//41B
//+NQf//jUH//41B//+NQf//jED/+6Bj//+raP+eVij6LxoQ/0AkFH4AAAAAAAAAAEAkFH4vGhD/nlYo+v+raP/7oGP//4xA//+N
Qf//jUH//41B//+NQf/9jEH//5FC/916Of88IRP/OiAS/zsgEv87IBL/NR0R/8xwNf//kkT//YtB//+NQf//jUH//41B//+NQf//
jUH//41B//6NQf//jkH//YxB/181G/8zHBD/PyMT/y8aD/+qXSz//5VE//+NQf//j0L//49C//+PQv//j0L//49C//+PQv//j0L/
/49C//+OQf/9jEH//41B//+NQf//jUH//41B//+NQf//jUH//41B//+NQf//jUH//4xA//ugY///q2j/nlYo+i8aEP9AJBR+AAAA
AAAAAABAJBR+LxoQ/55WKPr/q2j/+6Bj//+MQP//jUH//41B//+NQf//jUH/+4tA//+VRf+nXCz/LhoP/z0iE/88IRP/MxwQ/2U4
HP/+jkH//o1B//+NQf//jUH//41B//+NQf//jUH//41B//+NQf//jUH//o1B//+QQv97RCL/LxoQ/z0iE/84HxL/PSIT/9l5OP//
kUP//IxA//6NQf/+jUH//o1B//6NQf/+jUH//o1B//6NQf/+jUH//41B//+NQf//jUH//41B//+NQf//jUH//41B//+NQf//jUH/
/41B//+MQP/7oGP//6to/55WKPovGhD/QCQUfgAAAAAAAAAAQCQUfi8aEP+eVij6/6to//ugY///jED//41B//+NQf//jUH//41B
//uLQP//lUX/qF0s/ykXDv9AIxT/QCMU/ykXDv+kWyz//5RE//yLQP//jUH//41B//+NQf//jUH//41B//+NQf//jUH//41B//yL
QP//lUT/llIo/ysXDv89IhP/PSET/zIcEP9eNBr/9otA//2OQv/+jEH//41B//+NQf//jUH//41B//+NQf//jUH//41B//+NQf//
jUH//41B//+NQf//jUH//41B//+NQf//jUH//41B//+NQf//jED/+6Bj//+raP+eVij6LxoQ/0AkFH4AAAAAAAAAAEAkFH4vGhD/
nlYo+v+raP/7oGP//4xA//+NQf//jUH//41B//+NQf/+jEH//49C/+yEPf9aMhn/KhcO/yoXDv9aMhn/7YQ9//+PQv/+jEH//41B
//+NQf/+jUH//o1B//6NQf/+jUH//o1B//6NQf/7i0D//pRE/7BhLv8wGg//PSES/zogEv89IhP/LRkP/41OJf//k0P//YtA//+N
Qf//jUH//41B//+NQf//jUH//41B//+NQf//jUH//41B//+NQf//jUH//41B//+NQf//jUH//41B//+NQf//jUH//4xA//ugY///
q2j/nlYo+i8aEP9AJBR+AAAAAAAAAABAJBR+LxoQ/55WKPr/q2j/+6Bj//+MQP//jUH//41B//+NQf//jUH//41B//+MQf//kEL/
7oQ9/6dcLP+nXCz/7oQ9//+QQv//jEH//41B//+NQf//jUH//49C//+PQv//j0L//49C//+PQv//j0L//45B//+URP/PcjX/OB8S
/zogEv86IBL/OiAS/zwhE/8zHBD/wGky//+URP/8i0D//41B//+NQf//jUH//41B//+NQf//jUH//41B//+NQf//jUH//41B//+N
Qf//jUH//41B//+NQf//jUH//41B//+MQP/7oGP//6to/55WKPovGhD/QCQUfgAAAAAAAAAAQCQUfi8aEP+eVij6/6to//ugY///
jED//41B//+NQf//jUH//41B//+NQf//jUH//oxB//+PQv//lUX//5VF//+PQv/+jEH//41B//+NQf//jUH//4xB//GFPv/1iD//
9Ic+//SHPv/0hz7/9Ic+//OGP//0ij//3ns5/0AjE/85HxL/OyAS/zogEv88IRL/Nh4R/0goFv/ogTz//5BC//2MQf//jUH//41B
//+NQf//jUH//41B//+NQf//jUH//41B//+NQf//jUH//41B//+NQf//jUH//41B//+NQf//jED/+6Bj//+raP+eVij6LxoQ/0Ak
FH4AAAAAAAAAAEAkFH4vGhD/nlYo+v+raP/7oGP//4xA//+NQf//jUH//41B//+NQf//jUH//41B//+NQf/+jEH//ItA//yLQP/+
jEH//41B//+NQf//jUH//oxB//+QQ/+MTSb/OB8R/0goFf9EJhT/RSYV/0UmFf9FJhX/RSYV/0UmFf87IBL/OiAS/zogEv86IBL/
OiAS/z0iE/8vGg//bz0f//6PQv/9jUH//o1B//+NQf//jUH//41B//+NQf//jUH//41B//+NQf//jUH//41B//+NQf//jUH//41B
//+NQf//jUH//4xA//ugY///q2j/nlYo+i8aEP9AJBR+AAAAAAAAAABAJBR+LxoQ/55WKPr/q2j/+6Bj//+MQP//jUH//41B//+N
Qf//jUH//41B//+NQf//jUH//41B//+NQf//jUH//41B//+NQf//jUH//41B//6MQf//j0L/74U+/1AtGP8xGxD/OR8S/zceEf83
HhH/Nx4R/zceEf83HhH/OiAS/zogEv86IBL/OiAS/zogEv86IBL/PSET/y4ZD/+iWSr//5RE//yLQP//jUH//41B//+NQf//jUH/
/41B//+NQf//jUH//41B//+NQf//jUH//41B//+NQf//jUH//41B//+MQP/7oGP//6to/55WKPovGhD/QCQUfgAAAAAAAAAAQCQU
fi8aEP+eVij6/6to//ugY///jED//41B//+NQf//jUH//41B//+NQf//jUH//41B//+NQf//jUH//41B//+NQf//jUH//41B//+N
Qf//jUH//YtA//+TRP/NcTb/Nx4R/zshEv87IBL/OyAS/zsgEv87IBL/OyAS/zsgEv87IBL/OyAS/zsgEv87IBL/OyAS/zshEv86
IBL/OR8S/9F0Nv//k0T//YtA//+NQf//jUH//41B//+NQf//jUH//41B//+NQf//jUH//41B//+NQf//jUH//41B//+NQf//jED/
+6Bj//+raP+eVij6LxoQ/0AkFH4AAAAAAAAAAEAkFH4vGhD/nlYo+v+raP/7oGP//4xA//+NQf//jUH//41B//+NQf//jUH//41B
//+NQf//jUH//41B//+NQf//jUH//41B//+NQf//jUH//41B//+NQf/8i0D//5RE/5hTKP8tGQ//PSIT/zogEv86IBL/OiAS/zog
Ev83HhH/Nx4R/zceEf83HhH/Nx4R/zceEf83HhH/OR8S/zAaEP9TLhj/8IY+//6PQv/+jEH//41B//6MQf/8i0D//ItA//6MQf//
jUH//41B//+NQf//jUH//41B//+NQf//jUH//4xA//ugY///q2j/nlYo+i8aEP9AJBR+AAAAAAAAAABAJBR+LxoQ/55WKPr/q2j/
+6Bj//+MQP//jUH//41B//+NQf//jUH//41B//+NQf//jUH//41B//+NQf//jUH//41B//+NQf//jUH//41B//+NQf//jUH//oxB
//2OQf/6jUH/ZTgc/zEbEP89IhP/OiAS/zogEv87IRL/RSYV/0UmFP9FJhX/RSYV/0UmFf9FJhX/RSYV/0QmFP9IJxX/OB8R/41O
Jv//kEP//oxB//6MQf//j0L//5VF//+VRf//j0L//oxB//+NQf//jUH//41B//+NQf//jUH//41B//+MQP/7oGP//6to/55WKPov
GhD/QCQUfgAAAAAAAAAAQCQUfi8aEP+eVij6/6to//ugY///jED//41B//+NQf//jUH//41B//+NQf//jUH//41B//+NQf//jUH/
/41B//+NQf//jUH//41B//+NQf//jUH//41B//+NQf/9jED//5FD/917Of8/IxP/OB8R/zwhEv85IBH/PiIT/9V2N//0ikD/84Y+
//SHPv/0hz7/9Ic+//SHPv/0hz7/9Ic+//WIP//xhT7//4xB//+MQf//kEL/7oQ9/6dcLP+nXCz/7oQ9//+QQv//jEH//41B//+N
Qf//jUH//41B//+NQf//jED/+6Bj//+raP+eVij6LxoQ/0AkFH4AAAAAAAAAAEAkFH4vGhD/nlYo+v+raP/7oGP//4xA//+NQf//
jUH//41B//+NQf//jUH//41B//+NQf//jUH//41B//+NQf//jUH//41B//+NQf//jUH//41B//+NQf//jUH//41B//2LQP//lET/
rV8t/y8aEP89IhP/PCET/zAbD/+1ZC///5ZF//+NQf//j0L//49C//+PQv//j0L//49C//+PQv//j0L//49C//6NQf//j0L/7IQ9
/1oyGf8qFw7/KhcO/1oyGf/shD3//49C//6MQf//jUH//41B//+NQf//jUH//4xA//ugY///q2j/nlYo+i8aEP9AJBR+AAAAAAAA
AABAJBR+LxoQ/55WKPr/q2j/+6Bj//+MQP//jUH//41B//+NQf//jUH//41B//+NQf//jUH//41B//+NQf//jUH//41B//+NQf//
jUH//41B//+NQf//jUH//41B//+NQf/+jUH//IxA//+RQ/94QyH/LhoP/0AkE/8tGQ//hkok//6SQ//8i0D//o1B//6NQf/+jUH/
/o1B//6NQf/+jUH//o1B//6NQf/8i0D//5RE/6RbK/8pFw7/QCMU/0AjFP8pFw7/qF0s//+VRf/7i0D//41B//+NQf//jUH//41B
//+MQP/7oGP//6to/55WKPovGhD/QCQUfgAAAAAAAAAAQCQUfi8aEP+eVij6/6to//ugY///jED//41B//+NQf//jUH//41B//+N
Qf//jUH//41B//+NQf//jUH//41B//6NQf/+jUH//o1B//6NQf/+jUH//o1B//6NQf/+jUH//o1B//2MQf/+j0L/64M9/0wqFv82
HhH/Nh0R/1oyGf/8i0D//45B//+NQf//jUH//41B//+NQf//jUH//41B//+NQf//jUH//o1B//6OQf9kNxz/MxwR/zwhE/89IhP/
LhoP/6dcLP//lUX/+4tA//+NQf//jUH//41B//+NQf//jED/+6Bj//+raP+eVij6LxoQ/0AkFH4AAAAAAAAAAEAkFH4vGhD/nlYo
+v+raP/7oGP//4xA//+NQf//jUH//41B//+NQf//jUH//41B//+NQf//jUH//41B//2MQf//jkH//49C//+PQv//j0L//49C//+P
Qv//j0L//49C//+PQv//j0L//4xB//+SQ//DazP/NB0R/zogEv8+IhP/33s6//+QQ//9jEH//41B//+NQf//jUH//41B//+NQf//
jUH//YtA//+TRP/LcDX/NR0R/zsgEv87IBL/OiAS/zwhE//dejn//5FC//2MQf//jUH//41B//+NQf//jUH//4xA//ugY///q2j/
nlYo+i8aEP9AJBR+AAAAAAAAAABAJBR+LxoQ/55WKPr/q2j/+6Bj//+MQP//jUH//41B//+NQf//jUH//41B//+NQf//jUH//41B
//+NQf//kkP/+YpA//SHPv/1hz7/9Ic+//SHPv/0hz7/9Ic+//SHPv/1hz7/9Ic+//mKQP//kEL//5NE/45OJv8wGw//Mx0Q/7Jj
L///lET//ItA//+NQf//jUH//41B//+NQf//jUH//o1B//yMQf/+kEL/azse/zEbEP88IhL/PSET/zEaD/9rPB7//o9C//6NQf//
jUH//41B//+NQf//jUH//41B//+MQP/7oGP//6to/55WKPovGhD/QCQUfgAAAAAAAAAAQCQUfi8aEP+eVij6/6to//ugY///jED/
/41B//+NQf//jUH//41B//+NQf//jUH//41B//+MQf//kEL/qF0s/00rF/9EJRX/RSYV/0UmFf9FJhX/RSYV/0UmFf9FJhX/RSYV
/0QlFf9NKxf/plwr//+RQv/1iT//XjQa/yUVDf+JTCX//5JD//2LQP//jUH//41B//+NQf//jUH//41B//yLQP//lUT/rV8t/zAb
EP88IRP/OiAS/zwiE/8wGhD/vGcx//+URP/8i0H//41B//+NQf//jUH//41B//+NQf//jED/+6Bj//+raP+eVij6LxoQ/0AkFH4A
AAAAAAAAAEAkFH4vGhD/nlYo+v+raP/7oGP//4xA//+NQf//jUH//41B//+NQf//jUH//41B//2MQP//kkP/yG80/zAaEP80HRH/
OB8R/zceEf83HhH/Nx4R/zceEf83HhH/Nx4R/zceEf84HxH/NB0R/zAbEP/GbTT//5dF/9V1N/81HRH/WTEZ//2MQf//jkL//41B
//+NQf//jUH//41B//uLQP//lET/03U2/z0iE/84HxH/OyES/zwhE/8yHBD/YTUb//uNQf/+jUH//41B//+NQf//jUH//41B//+N
Qf//jUH//4xA//ugY///q2j/nlYo+i8aEP9AJBR+AAAAAAAAAABAJBR+LxoQ/55WKPr/q2j/+6Bj//+MQP//jUH//41B//+NQf//
jUH//41B//+NQf/7i0D//5ZF/5xWKf8rGA7/PyMT/zsgEv87IBL/OyAS/zsgEv87IBL/OyAS/zsgEv87IRL/OyES/0AkFP8tGQ//
m1Yp//6URP//kkP/olkr/zEbEP/ifTr//5FC//2MQf//jUH//oxB//yLQP//lET/2no4/0ooFv81HRH/PCES/zogEv87IBP/NB0R
/8pvNP//kkP//YtA//+NQf//jUH//41B//+NQf//jUH//41B//+MQP/7oGP//6to/55WKPovGhD/QCQUfgAAAAAAAAAAQCQUfi8a
EP+eVij6/6to//ugY///jED//41B//+NQf//jUH//41B//+NQf//jUH/+4tA//+WRf+cVin/KhcO/z4iE/86IBL/OiAS/zogEv86
IBL/OiAS/zogEv86IBL/NR0R/zYdEf80HBD/MBoQ/8hvNP//kkP//IxA//2QQv9kNxz/qF0s//+WRf/7i0D//ItA//+PQv//lET/
xm40/0cnFf80HBD/PSES/zkgEv8+IhP/LBgP/41OJv//kkP//YxA//+NQf//jUH//41B//+NQf//jUH//41B//+NQf//jED/+6Bj
//+raP+eVij6LxoQ/0AkFH4AAAAAAAAAAEAkFH4vGhD/nlYo+v+raP/7oGP//4xA//+NQf//jUH//41B//+NQf//jUH//41B//uL
QP//lkX/nFYp/yoXDv8+IhP/OiAS/zogEv86IBL/OiAS/zogEv86IBL/OyAS/00rFv9NKxf/TisX/6VbK//9jkH//ItA//qLQP/9
kUP/1XY3/49PJv/9kEL//5BC//+URP/whj7/klIo/zceEf82HhH/PCES/zkgEv8+IhP/LhkP/2U3HP/3i0D//Y5C//6MQf//jUH/
/41B//+NQf//jUH//41B//+NQf//jUH//4xA//ugY///q2j/nlYo+i8aEP9AJBR+AAAAAAAAAABAJBR+LxoQ/55WKPr/q2j/+6Bj
//+MQP//jUH//41B//+NQf//jUH//41B//+NQf/7i0D//5ZF/5xWKf8qFw7/PiIT/zogEv86IBL/OiAS/zogEv86IBL/OiAS/zwh
Ev96QyH/xW80//WJP///l0b//5VF//+TRP//kkP//5JD//+YRv/mfzv/+olA/+aBPP+iWiv/USwX/y4aD/86IBL/PCES/zogEv8+
IhP/MBsQ/1UvGP/qgz3//5FC//6MQf//jUH//41B//+NQf//jUH//41B//+NQf//jUH//41B//+MQP/7oGP//6to/55WKPovGhD/
QCQUfgAAAAAAAAAAQSQUfS8aEP+dVij6/6tn//ugZP//jUD//41B//+NQf//jUH//41B//+NQf//jUH/+4tA//+WRf+cVin/KhcO
/z4iE/86IBL/OiAS/zshEv88IRL/OiAS/zogEv86IBL/MRsQ/zsgEv9eNBr/ikwl/6xfLf/BazL/ym80/8VtM/+zYy//m1Yp/249
H/9BJBT/LxoP/zUdEf89IhP/OiAS/zsgEv89IhP/LRkP/1kxGv/lgTz//5FD//2MQP//jUH//41B//+NQf//jUH//41B//+NQf//
jUH//41B//+NQf//jUD/+6Bk//+rZ/+dVij6LxoQ/0EiFHwAAAAAAAAAAEIjE3MvGhD/lVEl+/+nY//8o2j//41B//+NQf//jUH/
/41B//+NQf//jUH//41B//uLQP//lkX/nFYp/yoXDv8+IhP/OiAS/zshEv80HRH/MxwQ/z0hE/87IRL/OiAS/zwhEv85IBL/MxwQ
/ywYD/8uGg//NR0R/zgfEf82HhH/MRsQ/ysYDv8xGxD/OB8S/z0hE/87IRL/OiAS/z0iE/84HxL/LRkP/3E+H//thj3//5FD//2M
Qf//jUH//41B//+NQf//jUH//41B//+NQf//jUH//41B//+NQf//jUH//41B//ykaf//p2L/lVEl+y8aEP9AIxNzAAAAAAAAAABB
IxJeMBsR/4FFH/3/n1r//qhv//+PRP//jUD//41B//+NQf//jUH//41B//+NQf/7i0D//5ZF/5xWKf8qFw7/PiIT/zwhEv8xGxD/
dEAg/2o6Hf8rFw7/NR0R/z0hE/88IRP/OyES/zwhEv89IhP/PSET/zsgEv86IBL/OyAS/zwhEv89IhP/PCET/zshEv88IRL/PSIT
/zkgEv8uGQ//QCQU/6JaK///j0L//49C//2MQP//jUH//41B//+NQf//jUH//41B//+NQf//jUH//41B//+NQf//jUH//41A//+P
Rf/+qG///55a/4FEH/0wGxH/QSMTXQAAAAAAAAAAPyQSODMdEf9eMxj//ZNN//+qcf//lk///4s+//+NQv//jUH//41B//+NQf//
jUH/+4tA//+WRf+cVin/KhcO/z4iE/8+IhP/KBYO/6RaK//+lET/o1or/08sF/8vGg//MBsQ/zgfEv87IRL/PSIT/z0iE/89IRP/
PSET/z0hE/89IhP/PSIT/zwhEv85HxL/NBwQ/y0ZD/8/IhP/gUgj/918Ov//lET//o1B//6MQf//jUH//41B//+NQf//jUH//41B
//+NQf//jUH//41B//+NQf//jUH//41C//+LP///lk///6px//2TTP9dMhj/NB0R/0AgEjcAAAAAAAAAAD8qFQw5HhHnPiIS/+B8
O/3+qm3//Z9g//+MP///jUL//41B//+NQf//jUH//41B//uLQP//lkX/nFYp/yoXDv8+IhP/PiIT/ysXDv+aVSn//5dF//+RQ//z
hj7/smMv/249H/9DJRT/NB0R/ysYD/8tGQ//MBoQ/zEbEP8wGhD/LhoP/ysYDv8xGxD/PCES/1wzGv+ZVSn/3nw6//+SQ///kUP/
/YtA//+NQf//jUH//41B//+NQf//jUH//41B//+NQf//jUH//41B//+NQf//jUH//41B//+NQv//jD///Z9g//6qbf/eezr9PSES
/zgfEeVFFxcLAAAAAFUAAAMAAAAAPiISojEbEf6eVSb7/6Jb//2ocP//kkr//4s///+NQv//jUH//41B//+NQf/7i0D//5ZF/5xW
Kf8rGA7/PyMT/z8jE/8rGA7/nFYp//+WRf/4ij///45C//+URP//kEL/6YE7/79qMv+dVyn/hUok/3ZBIP9vPh//c0Ag/39GI/+U
Uif/smMv/9x6Of/8jED//5RE//+RQ//9jEH//oxB//+NQf//jUH//41B//+NQf//jUH//41B//+NQf//jUH//41B//+NQf//jUH/
/41B//+NQv//iz///5JK//2ocf//oVv/nVUm+zEcEf89IhOhAAAAAFUAAANVAAADAAAAAD8hEkQ3HxH/TysX/fOIQf/+qGz//qJl
//+NQP//jED//41B//+NQf//jUH//YxA//+SQ//IbzT/MBoQ/zUdEf81HRH/MBoQ/8hvNP//kkP//YxB//6NQf/8i0D//41B//+Q
Qv//k0T//5VE//+SQ///j0L//45C//+PQv//kUP//5VE//+URP//kUP//45B//yLQP/+jEH//41B//+NQf//jUH//41B//+NQf//
jUH//41B//+NQf//jUH//41B//+NQf//jUH//41B//+NQf//jED//41A//6iZv/+qGz/8odB/04rFv02HhH/PCITQwAAAABVAAAD
AAAAAP8AAAEAAAACPCESwTEbEf+VUCX8/5xS//ypcv//nlz//4s///+NQf//jUL//41B//+NQf//jEH//5BC/6hdLP9NKhb/TSoW
/6hdLP//kEL//4xB//+NQf//jUH//41B//+NQf/+jEH//IxA//yLQP/9jEH//o1B//+NQf/+jUH//oxB//yLQP/8i0D//YxB//6N
Qf//jUH//41B//+NQf//jUH//41B//+NQf//jUH//41B//+NQf//jUH//41B//+NQf//jUH//41B//+NQv//jUH//4s///+eXP/8
qXL//51S/5RPJPwxGxH/PSESvwAAAAH/AAABAAAAAAAAAABVAAADAAAAADsfEjg7IRL7Nx8S/MdtMf7/olr/+6lz//+eXP//jUD/
/4w///+NQf//jUL//41B//+NQf//kkP/+IlA//iJQP//kkP//41B//+NQf//jUH//41B//+NQf//jUH//41B//+NQf//jUH//41B
//+NQf//jUH//41B//+NQf//jUH//41B//+NQf//jUH//41B//+NQf//jUH//41B//+NQf//jUH//41B//+NQf//jUH//41B//+N
Qf//jUH//41C//+NQf//jD///41A//+eXP/7qXP//6Ja/8dsMf43HxL8OyAS+zwgEjcAAAAAfwAAAgAAAAAAAAAAAAAAAFUAAAMA
AAAAOiISfjohE/9EJRT71nY1//+iWv/7qXL//qNl//+TSv//jD///4s+//+MQP//jUH//YxB//+OQf//jkH//YxB//+NQf//jUH/
/41B//+NQf//jUH//41B//+NQf//jUH//41B//+NQf//jUH//41B//+NQf//jUH//41B//+NQf//jUH//41B//+NQf//jUH//41B
//+NQf//jUH//41B//+NQf//jUH//41B//+NQf//jUH//4xA//+LPv//jD7//5NK//6jZf/7qXL//6Ja/9V2Nf9FJhX7OiAT/z0i
En0AAAAAVQAAAwAAAAAAAAAAAAAAAAAAAAAAAAABVQAAAwAAAAE8IhKlOSAS/0UmFfvFbTH+/51S//+obP/8qHD//p9g//+VT///
j0T//41B//+MQP/+jED//oxA//+MQP//jUD//41A//+NQP//jUD//41A//+NQP//jUD//41A//+NQP//jUD//41A//+NQP//jUD/
/41A//+NQP//jUD//41A//+NQP//jUD//41A//+NQP//jUD//41A//+NQP//jUD//41A//+NQP//jUD//41B//+PRP//llD//p9h
//yocP//qGz//51S/8VsMf5EJRT7OSAS/zwiEqQAAAABVQAAAwAAAAEAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAEAAAABKgAABj4i
EqQ6IBL/OB8S/pRQJfzwiEH//6Jb//+qbf//qnH//qhv//yjaP/7oWT/+6Bk//ugZP/7oGT/+6Bk//ugZP/7oGT/+6Bk//ugZP/7
oGT/+6Bk//ugZP/7oGT/+6Bk//ugZP/7oGT/+6Bk//ugZP/7oGT/+6Bk//ugZP/7oGT/+6Bk//ugZP/7oGT/+6Bk//ugZP/7oGT/
+6Bk//ugZP/7oGT/+6Fk//yjaP/+qG///6px//+qbf//olv/74hB/5NQJfw4HxL+OiAS/z4iEqMqAAAGAAAAAQAAAAEAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAQAAAAAAAAAAPiISfzsgEv0xHBH/TysW/p1VJ/vdfDv++5NN/v+fWv//p2L//6pm//+q
Z///qmf//6pn//+qZ///qmf//6pn//+qZ///qmf//6pn//+qZ///qmf//6pn//+qZ///qmf//6pn//+qZ///qmf//6pn//+qZ///
qmf//6pn//+qZ///qmf//6pn//+qZ///qmf//6pn//+qZ///qmf//6pn//+qZv//p2L//59a//uTTf7dezr+nVUm+08rFv4xHBH/
OiAS/DwiEn8AAAAAAAAAAAAAAAEAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAABfwAAAgAAAAA7IhE8PiMS
vTceEv8yHBH/PiIT/10yGP+BRB/9lVEl+55WJ/qeVij6nlYo+p5WKPqeVij6nlYo+p5WKPqeVij6nlYo+p5WKPqeVij6nlYo+p5W
KPqeVij6nlYo+p5WKPqeVij6nlYo+p5WKPqeVij6nlYo+p5WKPqeVij6nlYo+p5WKPqeVij6nlYo+p5WKPqeVij6nlYo+p5WKPqe
Vij6lVEl+4FEH/1dMhj/PiIS/zEcEf83HhL/PiMSvDwiETsAAAAAfwAAAgAAAAEAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAACAAAAAAAAAABAIxFHPiMTnzggEeY0HRH/MRsR/y8aEP8vGhD/LxoQ/y8aEP8vGhD/LxoQ
/y8aEP8vGhD/LxoQ/y8aEP8vGhD/LxoQ/y8aEP8vGhD/LxoQ/y8aEP8vGhD/LxoQ/y8aEP8vGhD/LxoQ/y8aEP8vGhD/LxoQ/y8a
EP8vGhD/LxoQ/y8aEP8vGhD/LxoQ/y8aEP8vGhD/LxoQ/y8aEP8xGxH/NB0R/zggEeZAIxOfPSQSRgAAAAAAAAAAfwAAAgAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAH8AAAIAAAAAAAAAAAAAAAA6JxMN
QCUSN0EjEl5AIxNzQSQUfUAkFH5AJBR+QCQUfkAkFH5AJBR+QCQUfkAkFH5AJBR+QCQUfkAkFH5AJBR+QCQUfkAkFH5AJBR+QCQU
fkAkFH5AJBR+QCQUfkAkFH5AJBR+QCQUfkAkFH5AJBR+QCQUfkAkFH5AJBR+QCQUfkAkFH5AJBR+QCQUfkElFHxAIxNzQSMSXkAl
Ejc/KhUMAAAAAAAAAAAAAAAAfwAAAgAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAFUAAANVAAADAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAFUAAANVAAADAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAA==
'@
$iconOKData = @'
AAABAAUAEBAAAAAAIAAoBAAAVgAAABgYAAAAACAAKAkAAH4EAAAgIAAAAAAgACgQAACmDQAAMDAAAAAAIAAoJAAAzh0AAEBAAAAA
ACAAKEAAAPZBAAAoAAAAEAAAACAAAAABACAAAAAAAAAEAADEDgAAxA4AAAAAAAAAAAAAfwAAAgAAAAAkAAdGUEQamFdRH6pVTx+q
U00fq1NMH6tTTB+rU00fq1ROH6pUTh+qTkQamCQAB0YAAAAAfwAAAgAAAABALhJ/gJ0v/57XN/+e2jT/ndc0/5/bNf+i4jX/ouI1
/5/cNf+e2TT/o+Q1/5/ZN/+AnS//QC4SfwAAAAAoDgdFgZ0w/6fyM/6U2iD8lNoh/JvoIvyU2iH8hLoe/IK1HfyS1SD8k9gg/Ftk
FvyNzB78qPUz/oCcL/8oDgdFTEAZnZ7XN/6V2yD7ldgk/5ngJP9tiBz/PigT/zkeEv89JRP/RzkV/1tiGf84HBL/hbkh/5jjIPud
1Tf+TEAZnVVQH6ye2jX/lNog/JvkJf9gbRn/MxIR/2qDG/+OyyL/fKYe/z4oE/8vChD/NxkR/4a7If+Y4iH8ntk1/1VQH6xVTx+r
ndg1/5rlIvx7ox7/MhAR/4GxH/+d6CT/kM4i/4e9If9OSBb/UlEX/1ZaF/+PzCL/lt4h/J7ZNf9VTx+rVU8fq53XNP+c6yL8XWYZ
/1daF/+g7yX/UU4W/zMSEf+BsR//oO8l/5fdJP+Z4iT/ltoj/5XbIfye2jX/VU8fq1VPH6ue2jX/lt0h/I/NIv+T1iP/UE4W/zca
Ev9KQBX/NhgR/4S1IP+Z4iT/lNYj/5bcI/+V2yH8nto1/1VPH6tVTx+rnto1/5XbIfyW2yT/ldoj/1xlGP95oR7/l90j/0g8Ff85
HhL/isMh/5XZI/+PzCL/lt0h/J7aNf9VTx+rVU8fq57aNf+V2yH8ltoj/5niJP+f7SX/negl/5niJP+QzyL/QC0T/0U2FP9RThb/
XmkZ/5zqIvyd1zT/VU8fq1VPH6ue2TX/lt4h/I/MIv9WWRf/UU8W/05JFv+CsiD/oO8l/5PVI/9JPRX/LwgQ/3ylHv+a5SL8ndg1
/1VPH6tVUB+sndk1/5jiIfyGuyH/NxkR/y8KEP8+KRP/fakf/4rEIf9shhv/OiAS/2FvGf+a4yX/lNog/J7aNf9VUB+sTEAZnZ3V
N/6Y4yD7hbkh/zgcEv9bYhn/RzkV/z0lE/86HxL/PicT/2uEHP+Z4CT/ldgk/5XbIPue1zf+TEAZnSgOB0WAnS//qPUz/o3MHvxb
ZBb8k9gg/JHVIPyCtB38hLoe/JTaIfyb6CL8lNoh/JTaIPyn8jP+gZ0v/ygOB0UAAAAAQC4Sf4GdL/+f2Tf/o+Q1/57ZNf+f3DX/
ouI1/6LiNf+f2zX/ndc0/57aNP+e1zf/gZ0v/0AuEn8AAAAAfwAAAgAAAAAjAAdHUEQamFROH6pUTh+qU00fq1NMHatTTB2rU00f
q1RPH6pVUR+qUEQamCMAB0cAAAAAfwAAAigAAAAYAAAAMAAAAAEAIAAAAAAAAAkAAMQOAADEDgAAAAAAAAAAAAAAAAAAAAAAAgAB
AAAAAAAAGAAENCcABGgqBgh3KgYIdyoGCHcqBgh3KgYIdyoGCHcqBgh3KgYIdyoGCHcqBgh3KgYIdyoGCHcnAARoGAAENAAAAAAA
AQAAAAAAAgAAAAAAAAACAAEAACMADiQ7Iw61YWgg+3+ZMf+FojT/haI0/4WiNP+FojT/haI0/4WiNP+FojT/haI0/4WiNP+FojT/
hKA0/4SgNP9+mDH/YWgg+zsjDrQjAA4kAAEAAAAAAAIAAAABJAAOI0Y4EueWwTn/qu1C/6PpNP2h6TH8oukx/KHpMfyg5zH8oOYx
/KHoMfyh6DH8oOcx/KDnMfyh5zH8pfAx/Kj2Mvyk6jX9qu1C/5XBOf9GOBLnJQAPIgD/AAEAAAABOCINuJXBOf+o7zz5kdQe/5LW
H/+T1iD/kdQg/5LWIP+Y4SH/meMh/5bdIf+W3CH/mOIh/5jhIf+X4CH/eaIb/2BwF/+Q0h//kdUf/6juPPmVwTn/OCINuAAAAAAY
AAA0YGgg/qvuQv2R1B7/ldkk/5XZJP+U1yP/meAk/5fcJP97pB//YG0a/1FPF/9QTBb/WmIZ/3GQHf+Y3iT/WFwY/ywDEP+FtyH/
meEk/5DSHv+r7kL9YGcg/hkABTMlAgdsf5kx/6TqNPyS1h//ldkk/5TXI/+a4yT/hrsg/05IFv8xDRD/LggQ/zYXEf83GRH/MxIR
/zIQEP9IPBX/SDwV/zcZEf+DtCD/meEk/5HUH/+k6jT8f5gx/yYCB2sqBgZ4haI0/6LpMfyS1iD/lNcj/5niJP+Bsh//PCQS/zAL
EP9RThb/dpsd/4a7IP+LxCH/cI4c/0Y4FP83GxL/OiAS/zofEv+DsyD/meEk/5HUIP+i6TH8haI0/yoGBngqBgZ3haI0/6LpMfyS
1SD/l9wk/5DOIv9DMhT/MhAQ/2l/G/+Y4CT/n+0l/5zoJP+S0iL/QS4T/zMREf81FhH/NBUR/zIREf+DtCD/meEk/5HUIP+i6TH8
haI0/yoGBncqBgZ3haI0/6LpMfyR0yD/m+Yl/2d8Gv8uCBD/XmoZ/5znJP+Z4ST/fqof/4e9IP+Y4CT/Z3wb/1phGP9dZxj/WmIY
/2V4Gv+S1CP/ltoj/5LVIP+i6TH8haI0/yoGBncqBgZ3haI0/6HpMfyT1iD/ldkj/0IwE/81FhH/i8Qh/57sJf9xjxz/NhcR/z8r
E/+HvCD/oO8l/5rjJP+b5iT/m+Yk/5vlJP+W2iP/ldkj/5LWIP+i6TH8haI0/yoGBncqBgZ3haI0/6LpMfyS1SD/mN4k/2h+G/9p
fxv/nusk/3GPHf82GBH/NhgR/zUVEf9CMBP/icEh/5jeJP+S0yP/lNcj/5TWI/+V2SP/ldkj/5LWIP+i6TH8haI0/yoGBncqBgZ3
haI0/6LpMfyS1iD/ldkj/5nhJP+f7SX/eqIe/zQTEf8zExH/XGUY/0xEFf8xDRD/RjoU/47LIv+Y3yT/lNYj/5TXI/+U1yP/ldkj
/5LWIP+i6TH8haI0/yoGBncqBgZ3haI0/6LpMfyS1iD/ldkj/5PUI/+Z4ST/e6Qe/zkfEv9eahn/nOck/4vDIf9DMhT/Mg8Q/0tC
Ff+S0yL/l94j/5nhJP+a5CT/ldkj/5LWIP+i6TH8haI0/yoGBncqBgZ3haI0/6LpMfyS1iD/ldkj/5XZI/+T1iP/ltsj/43JIf+W
2iP/k9Uj/5riJP+GuyD/PysT/zIPEP9PTBb/l90j/2uDG/9ofhv/mN4k/5LVIP+i6TH8haI0/yoGBncqBgZ3haI0/6LpMfyS1iD/
ldkj/5baI/+b5ST/m+Uk/53pJP+b5ST/m+Qk/5TWI/+b5CT/gbEf/zwkEv8xDRD/UlEW/zogEv9BLhP/ldkj/5PWIP+h6TH8haI0
/yoGBncqBgZ3haI0/6LpMfyS1SD/ltoj/5LUI/9leBr/WmIY/11mGP9ZYBj/aX8b/5TXI/+T1CP/muIk/3ymHv9ENBT/OR4S/zMS
Ef9meRr/m+Yl/5HTIP+i6TH8haI0/yoGBncqBgZ3haI0/6LpMfyR1CD/meEk/4O0IP8yERH/NBUR/zUWEf8zERH/QS4T/5PUIv+a
4iT/meIk/53oJP9kdhr/MxMR/0MzFP+QziL/l9wk/5LVIP+i6TH8haI0/yoGBncqBgZ4haI0/6LpMfyR1CD/meEk/4OzIP86HxL/
OiAS/zcbEf9GORT/cI4c/4vEIf+HvSH/eJ0e/1BNFv8xDhD/PCMS/4KyH/+Z4iT/lNcj/5LWIP+i6TH8haI0/yoGBnglAgdsf5kx
/6TqNPyR1B//meEk/4O0IP83GRL/SDwV/0g8Ff8yDxH/MxIR/zcZEf82FxH/LggQ/zENEP9NRxb/hrog/5rjJP+U1yP/ldkk/5LW
H/+k6jX8f5kx/yUCB2wYAAA0YGgg/qvuQv2Q0h7/meEk/4W3If8sAxD/WFwY/5fdJP9xjx3/WmEY/1BMFv9RTxf/YG0a/3ukHv+X
3CT/meAk/5TXI/+V2ST/ldkk/5HUHv+r7kL9YGcg/hgABDQAAAABOSINuZbBOf+o7jz5kdUf/5DSH/9gcBf/eaIb/5fgIf+Y4SH/
mOEh/5XcIP+W3SD/meMh/5jhIf+S1iD/kdQg/5LWIP+S1h//kdQe/6jvPPmWwTn/OiINuAAAAAEA/wABJAAOI0Y5EuiWwTn/qu1C
/6TqNP2o9jL8pfEy/KHoMfyg5zH8oecx/KHoMfyh6DH8oOYx/KHnMfyi6TH8oukx/KLpMfyj6TT9qu1C/5bBOf9GOBLnJAAOIwAA
AAEAAAACAAEAACIADSU7Iw61YWkg+3+YMf+EoDP/hKAz/4WiNP+FojT/haI0/4WiNP+FojT/haI0/4WiNP+FojT/hKI0/4WjNP9/
mTH/YWgg+zsjDrUiAA0lAAEAAAAAAAIAAAAAAAAAAgABAAAAAAAAGAAENSYABGkqBgh3KgYIdyoGCHcqBgh3KgYIdyoGCHcqBgh3
KgYIdyoGCHcqBgh3KgYIdyoGCHcmAARpGAAENQAAAAAAAQAAAAAAAgAAAAAoAAAAIAAAAEAAAAABACAAAAAAAAAQAADEDgAAxA4A
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAwAAAAAAAQAAMQATGiYADDwkAApGJAAKRiQACkYkAApGJAAKRiQACkYkAApGJAAKRiQA
CkYkAApGJAAKRiQACkYkAApGJAAKRiQACkYkAApGJgAMPDEAExoAAQAAAAAAAAAAAAMAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAEA
AQAAMwsTQTIPDrA/Lg/sTkgW/1RQGf9UUBn/VFAZ/1RQGf9UUBn/VFAZ/1RQGf9UUBn/VFAZ/1RQGf9UUBn/VFAZ/1RQGf9UUBn/
VFAZ/1RQGf9OSBX/Py4P7DIRDrAzCxNBAAEAAAAAAAEAAAAAAAAAAAAAAAFVAAADAQIAADIOEIlFNhH/fZop/5/UQf+p5Ej/q+hI
/qroSP6q6Ej+quhI/qroSP6q6Ej+quhI/qroSP6q6Ej+quhI/qroSP6q6Ej+quhI/qroSP6p5Uf+qeVH/qnkSP+f1EH/fZkp/0U1
Ef8yDhCJAQIAAFUAAAMAAAABfwAAAgABAAAyDhCJU00V/57XPfyv70v8nt40/pfZKP+V2CX/ldgl/5XYJf+V2CX/ldgl/5XXJf+U
1SX/lNUl/5TVJf+U1SX/ldYl/5XXJf+V2CX/ldcl/5vjJv+b4yb/l9ko/57eNP6v70v8ntc9/FJMFf8wDhCJAAEAAH8AAAIAAAAA
MQwUPkU1Ef+f1zz7qOZG/pLUIP+T2B//lNki/5XZIv+V2SL/ldki/5TXIv+U1iL/ltwj/5niI/+a5CT/m+Uk/5rjI/+X3iP/lNgi
/5PWIv+W2yP/c5Yc/3OWHP+W2yL/k9cf/5LUIP+o5kb+n9c8+0U2Ef8xDBQ+AAAAAAABAAAxDwy1fZop/q/vS/yS1CD/ldkj/5XZ
JP+V2SP/ldkj/5XYI/+U1iP/meEk/5rkJP+OzCL/f6wf/3WXHf9zlR3/e6Qe/4nBIf+X3SP/n+wl/4O1IP80FBH/NBQR/4O1IP+Z
4SX/lNcj/5HUIP+v70v8fZop/jAPDLQAAQAAMQATGj4tDu+g1EL/nt40/pPYH/+V2ST/ldkj/5XZI/+U2CP/ldkj/5vlJP+DtCD/
WWAY/0IvE/84HBL/NRUR/zQVEf83GRH/PSYS/05JFv96oh7/fagf/zgbEf83GhH/fagf/5rjJP+U1yT/k9gf/57eNP6f1EL/Pi0O
7ygAFBklAAw9TkkW/6nkSP+X2Sj/lNki/5XZI/+V2SP/lNgj/5bbI/+X3CP/Y3Qa/zkeEv80ExH/MxER/zYXEf87IRL/PCQS/zcZ
Ef80FRH/NBQR/zYYEf9GORT/OyMS/zYYEf9+qh//muMk/5TXI/+U2SL/l9ko/6nkSP9OSBb/JQAMPSQACkZUUBn/quhI/pXYJf+V
2SL/ldkj/5XZI/+V2iP/ltsj/1ZYF/8zEhH/NxkR/zwlEv9cZRj/eJ4e/4S3IP+GuiD/gK8f/2FwGf9BLhP/OiAS/zgcEv87IhL/
NhgR/36qH/+a4yT/lNcj/5XZIv+V2CX/quhI/lRQGf8kAApGJAAKRlRQGf+q6Ej+ldgl/5XZIv+V2SP/lNcj/5rjJP9eahn/MxIR
/zcbEf9MRRb/h7wh/5vkJP+Z4ST/l90k/53pJP9ykhz/RTcU/0AsE/87IhL/PCUS/z0mEv82GRH/fagf/5rjJP+U1yP/ldki/5XY
Jf+q6Ej+VFAZ/yQACkYkAApGVFAZ/6roSP6V2CX/ldki/5TXI/+a4yT/e6Qe/zYZEf83GRL/T0oW/5XZI/+Y4CT/ldkj/5rkJP+V
2CP/meEk/1NSF/8qAA//MxMR/zMSEf8zEhH/MxIR/zQVEf+DtCD/meEk/5TXI/+V2SL/ldgl/6roSP5UUBn/JAAKRiQACkZUUBn/
quhI/pXYJf+V2SL/ldgj/5jfJP9QTBb/NRUR/0AsE/+MxyH/l90k/5feJP+MxyH/bosc/4zGIf+b5ST/icEh/2l/G/9nfBv/aH0a
/2h9G/9meRr/dpod/5bbI/+V2SP/ldkj/5XZIv+V2CX/quhI/lRQGf8kAApGJAAKRlRQGf+q6Ej+ldgl/5TXIv+Z4ST/g7Ug/zog
Ev8zEhH/Znoa/5vkJP+X3ST/i8Qh/0U2FP8wDBD/RjgU/43IIv+b5CT/m+Qk/5znJP+c5yT/nOck/5znJP+a5CT/ldkj/5XZI/+V
2SP/ldki/5XYJf+q6Ej+VFAZ/yQACkYkAApGVFAZ/6roSP6V2CX/lNgi/5jfJP+IviD/PCMS/zwkEv+IviH/nOck/4rDIf9DMxT/
NhgR/z4pE/82FhH/SD0V/5DPIv+W2yP/ktQj/5TWI/+T1iP/k9Yj/5TXI/+V2SP/ldkj/5XZI/+V2SL/ldgl/6roSP5UUBn/JAAK
RiQACkZUUBn/quhI/pXYJf+V2SL/ldgj/5jeI/+HvSD/hrsg/5rjJP+KwiH/QzMU/zcZEf86IBL/NRcR/zsiEv81FhH/TUYW/5TX
I/+X3CP/lNcj/5XZI/+V2SP/ldkj/5XZI/+V2SP/ldkj/5XZIv+V2CX/quhI/lRQGf8kAApGJAAKRlRQGf+q6Ej+ldgl/5XZIv+V
2SP/lNgj/5jfJP+Y3yT/ltoj/01GFf82GBH/NxkR/0Y5FP94nh3/PyoT/zkeEv81FhH/UlEX/5bcI/+W2yP/lNgj/5XZI/+U1yP/
lNgj/5XZI/+V2SP/ldki/5XYJf+q6Ej+VFAZ/yQACkYkAApGVFAZ/6roSP6V2CX/ldki/5XZI/+V2SP/lNcj/5TXI/+W2yP/TkkW
/y8KEP9FNhT/icAh/6DvJf9+qx//OiAS/zshEv80FBH/V1wY/5jgI/+V2SP/lNcj/5jfJP+Y3yT/lNgj/5XZI/+V2SL/ldgl/6ro
SP5UUBn/JAAKRiQACkZUUBn/quhI/pXYJf+V2SL/ldkj/5XZI/+V2SP/ldgj/5feI/+MxiH/b4sc/4zHIf+Z4iT/ktMj/5zmJP96
ox7/OBsR/zsiEv80ExH/XWgZ/5niJP+Y3iT/h7wg/4e9IP+Y3iP/ldgj/5XZIv+V2CX/quhI/lRQGf8kAApGJAAKRlRQGf+q6Ej+
ldgl/5XZIv+V2SP/ldkj/5XZI/+U1yP/k9Uj/5XaI/+a4yT/ldkj/5LUI/+V2CP/lNYj/5vnJP91mB3/NhgR/zwjEv8zEhH/Znoa
/4zHIf87IhL/PCMS/4i+IP+Y3yT/lNgi/5XYJf+q6Ej+VFAZ/yQACkYkAApGVFAZ/6roSP6V2CX/ldki/5XZI/+V2SP/ldkj/5rk
JP+c6CT/m+Yk/5rkJP+b5iT/nOck/5fdI/+V2CP/k9Yj/5znJP9vjBz/NRUR/zogEv86IRL/TUcW/zgcEv85HhL/g7Ug/5nhJP+U
1yL/ldgl/6roSP5UUBn/JAAKRiQACkZUUBn/quhI/pXYJf+V2SL/ldkj/5XZI/+W2yP/dpod/2Z5Gv9ofRv/aH0a/2d8G/9ofxv/
isMh/5fdI/+U2CP/lNYj/5zmJP9ofhv/NBQR/zshEv85HhL/NhgR/09MFv+Y3yT/ldgj/5XZIv+V2CX/quhI/lRQGf8kAApGJAAK
RlRQGf+q6Ej+ldgl/5XZIv+U1yP/meEk/4O0IP80FRH/MxIR/zMSEf8zEhH/MxMR/yoAD/9TUhb/muMk/5PVI/+U1iP/k9Qj/53q
Jf93nB7/PScT/zsjEv81FxH/e6Ue/5rjJP+U1yP/ldki/5XYJf+q6Ej+VFAZ/yQACkYkAApGVFAZ/6roSP6V2CX/ldki/5TXI/+a
4yT/fagf/zYZEf89JhL/PCUS/zsiEv9ALBP/RTcU/3KSHP+d6CT/mN4k/5rkJP+b5ST/hrsg/1JRFv86IRL/MhER/19qGf+a4yT/
lNcj/5XZI/+V2SL/ldgl/6roSP5UUBn/JAAKRiQACkZUUBn/quhI/pXYJf+V2SL/lNcj/5rjJP9+qh//NhgR/zsiEv84HBL/OiAS
/0EvFP9icRn/gbAf/4a6IP+EtyD/eJ4e/1xlGP88JRL/NRYR/zMREf9WWRf/ltsj/5XaI/+V2SP/ldkj/5XZIv+V2CX/quhI/lRQ
Gf8kAApGJQAMPU5JFv+p5Ej/l9ko/5TZIv+U1yP/muMk/36qH/82GBH/OyMS/0Y4FP82GBH/NBMR/zQVEf83GhH/PCQS/zsiEv82
FxH/MxER/zQTEf85HRL/Y3Ma/5fcI/+W2yP/lNgj/5XZI/+V2SP/lNki/5fZKP+p5Ej/TkgW/yUADD0xABMaPi0O8KDUQv+e3jT+
k9gf/5TXJP+a4yT/fagf/zcaEf84GxH/fagf/3qiHv9NSBb/PSYS/zYYEf80FBH/NRUR/zgcEv9BLxP/WWAY/4KzIP+b5ST/ldkj
/5TYI/+V2SP/ldkj/5XZJP+T2B//nt40/p/UQv8+LQ7vKAAUGQABAAAxDwy1fZop/q/vS/yS1CD/lNcj/5nhJf+DtSD/NBQR/zQU
Ef+DtSD/n+wl/5fcI/+JwCH/e6Me/3OUHf91lx3/f6sf/47LIv+a5CT/meEk/5TXI/+V2CP/ldkj/5XZI/+V2ST/ldkj/5HUIP+v
70v8fZop/jAPDLQAAQAAAAAAADAMFD9GNhH/n9g9+6jmRv6S1CD/k9cf/5bcIv9zlhz/c5Yc/5bbIv+T1iL/lNgi/5feI/+a4yP/
muUj/5rkI/+Z4iP/ltwj/5PWIv+U1yL/ldki/5XZIv+V2SL/lNki/5PYH/+S1CD/qOZG/p/YPPtFNhH/MQwUPgAAAAB/AAACAAEA
ADAOEIpTTRX/ntc9/K/vS/ye3jT+l9ko/5vjJ/+b4yf/ldgl/5XYJv+V2CX/ldYl/5TVJf+U1SX/lNUl/5TWJf+V1yX/ldgl/5XY
Jf+V2CX/ldgl/5XYJv+X2Sj/nt40/q/vS/ye1z38U00U/zAOEIkAAQAAfwAAAgAAAAFVAAADAQIAADEOEIpFNhH/fZop/6DUQf+p
5Ej/qeZH/qnlR/6q6Ej+quhI/qroSP6q6Ej+quhI/qroSP6q6Ej+quhI/qroSP6q6Ej+quhI/qroSP6q6Ej+q+hI/qnkSP+g1EH/
fZop/0U2Ef8yDhCJAQIAAFUAAAMAAAABAAAAAAAAAAAAAAABAAEAADILE0IyDw6xQC8P7E5IFv9UUBn/VFAZ/1RQGf9UUBn/VFAZ
/1RQGf9UUBn/VFAZ/1RQGf9UUBn/VFAZ/1RQGf9UUBn/VFAZ/1RQGf9UUBn/TkgW/0AuD+wyDw6xMgsTQgABAAAAAAABAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAACAAAAAAABAAAvABIbJQAMPSQACkYkAApGJAAKRiQACkYkAApGJAAKRiQACkYkAApGJAAKRiQACkYk
AApGJAAKRiQACkYkAApGJAAKRiQACkYlAAw9MQATGgABAAAAAAAAAAAAAwAAAAAAAAAAAAAAACgAAAAwAAAAYAAAAAEAIAAAAAAA
ACQAAMQOAADEDgAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAABVAAADAAAAAQAAAAAAAAAAAAEAAAECAAABAwAAAQMA
AAEDAAABAwAAAQMAAAEDAAABAwAAAQMAAAEDAAABAwAAAQMAAAEDAAABAwAAAQMAAAEDAAABAwAAAQMAAAEDAAABAwAAAQMAAAED
AAABAwAAAQMAAAEDAAABAgAAAAEAAAAAAAAAAAAAAAAAAVUAAAMAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAMAAAAAAAEAAD4rEzU5HBJ8NBQRrjMREcsyEBDVMhAQ1jIQENYyEBDWMhAQ1jIQENYyEBDWMhAQ1jIQENYyEBDW
MhAQ1jIQENYyEBDWMhAQ1jIQENYyEBDWMhAQ1jIQENYyEBDWMhAQ1jIQENYyEBDWMhAQ1jIQENUzERHLNhQRrjkcEnw/LBM0AAEA
AAAAAABVAAADAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAABAAAAAQAAAAA9KRQ+ORkTuzUVEv9BKRH/T0kS/1pf
Fv9eZhj/XmcZ/15nGf9eZxn/XmcZ/15nGf9eZxn/XmcZ/15nGf9eZxn/XmcZ/15nGf9eZxn/XmcZ/15nGf9eZxn/XmcZ/15nGf9e
Zxn/XmcZ/15nGf9eZxn/XmcZ/15mGP9aXxb/T0gS/0EpEf81FRL/OBoTuj0pFD4AAAAAAAAAAQAAAAEAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAEAAAACAAAAADsiE4U2FhL/RzcS/22JGv6Tyi/7puJD/K7rTf2x7k/9se9Q/bHvUP2x71D9se9Q/bHvUP2x71D9se9Q
/bHvUP2x71D9se9Q/bHvUP2x71D9se9Q/bHvUP2x71D9se9Q/bHvUP2x71D9se9Q/bHvUP2x71D9se9Q/bHuT/2u6039peJD/JPJ
L/ttiRr+RzcS/zYVEv87IhOEAAAAAAAAAAIAAAABAAAAAAAAAAAAAAAAAAAAAVUAAAMAAAAAOSATnzoaE/9dahX9mdcw/LHuUv+v
5lX/pt9H/6DbPP+d2jb/nNk1/5zZNf+c2TX/nNk1/5zZNf+c2TX/nNk1/5zZNf+c2TX/nNk1/5zZNf+c2TX/nNk1/5zZNf+c2TX/
nNk1/5zZNf+c2TX/nNk1/5zZNf+c2DX/m9c1/53ZNv+g2zz/pt9H/6/mVf+x7lL/mdYw/FxoFf06GRP/OiETngAAAABVAAADAAAA
AAAAAAAAAAAAVQAAAwAAAAA7IhGEOhoT/2iAF/qo6j7+sOVZ/6DaPv+W2CX/k9gf/5PYH/+T2B//k9gg/5PYIP+T2CD/k9gg/5PY
IP+T2CD/k9gg/5PYIP+T2CD/k9gg/5PYIP+T2CD/k9gg/5PYIP+T2CD/k9gg/5PYIP+T2CD/k9kg/5PXH/+V2yD/mOMh/5TbIP+S
1x//k9gf/5bYJf+g2j7/sORa/6jqPv5ogBf6OhoT/zojEYMAAAAAVQAAAwAAAABVAAADAAAAAD8uETw3FhL/XWoV+6jqP/6t4Fj/
mdot/5LYHv+V2SL/ldkk/5XZJP+V2ST/ldkk/5XZJP+V2ST/ldkk/5XZJP+V2ST/ldkk/5XYJP+U1yP/lNYj/5TXI/+U1yP/lNYj
/5TWI/+U1yP/ldgk/5XZJP+V2ST/ldgk/5jeJP+QzyP/fqof/5DPI/+Y3iT/ldgk/5XZIv+S2B7/mdku/63gWP+o6z7+XWoV+zcW
Ev9AKxE7AAAAAFUAAAN/AAAC//8AATYZEsBHNxL/mNYw/LDkWf+Z2S3/k9gf/5XZJP+V2SP/ldkj/5XZI/+V2SP/ldkj/5XZI/+V
2SP/ldkj/5XYI/+U1iP/ldgj/5feI/+a5CT/m+Uk/5vkJP+a5CT/m+Uk/5vlJP+Z4ST/ltsj/5TWI/+U1yP/l9wj/43KIf9KQBX/
MxIR/0pAFf+NyiH/l9wk/5XYI/+V2ST/k9gf/5nZLf+v5Fn/mNYw/Ec3Ev82GRLAAQEAAH8AAAIAAAAAQS0UMzUVEf5tiRv+se5S
/6DaPv+T2B7/ldkk/5XZI/+V2SP/ldkj/5XZI/+V2SP/ldkj/5XZI/+V2SP/lNYj/5bbI/+b5ST/l94j/4rCIf94nx7/bIUc/2R1
Gv9jcxr/Z3wa/3KSHf+BsR//ktMi/5vlJP+X3ST/muQk/3SVHf8yEBD/PicT/zIPEP90lh3/m+Uk/5TWI/+V2SP/ldkk/5PYHv+g
2j7/se5R/22IGv41FRH+PS0UMgAAAAAAAAAAOBwUfkEpEf+TyjD7ruZV/5XYJf+V2SL/ldkj/5XZI/+V2SP/ldkj/5XZI/+V2SP/
ldkj/5XYI/+U1yP/m+Qk/5LUI/9xkh3/UE0W/z0nE/82FxH/NBMR/zQVEf80FRH/NBQR/zQUEf85HhL/RTcU/2BuGf+DtSD/oPAl
/3WYHv8zExH/PSYT/zMUEf9zlB3/m+Yk/5TWI/+V2SP/ldkj/5XZIv+V2CX/r+ZV/5PJL/tAKRH/ORwUfAAAAAAAAQAANBQRsE9J
Ev+m4kP8pt9H/5PYH/+V2ST/ldkj/5XZI/+V2SP/ldkj/5XZI/+V2SP/lNcj/5bbI/+Z4iT/dpod/0Y5FP80FBH/NhcR/zogEv88
JRL/PSUS/zwjEv87IxL/PCQS/z0mE/87IxL/OBwS/zQUEf84HBL/YnIa/2qCG/81FRH/PSUS/zMTEf9zlB3/m+Yk/5TWI/+V2SP/
ldkj/5XZJP+T2B//pt9H/6XiQ/xPSRL/NBQRrgABAAABAgAAMxERzFpfFv+u6039oNs7/5PYH/+V2ST/ldkj/5XZI/+V2SP/ldkj
/5XZI/+U1yP/l94k/5PWI/9bYxn/NRUR/zcaEf88JRL/PCQS/zcaEf80ExH/NRYR/zkdEv85HxL/NxoR/zMSEf8zExH/OBwS/zsj
Ev86HxL/NRYR/zshEv86IBL/OyMS/zMTEf9zlB3/m+Yk/5TWI/+V2SP/ldkj/5XZJP+T2B//oNs8/67rTf1aXxX/MhERywACAAAB
AwAAMhAQ1V5mGP+x7k/9ndk3/5PYH/+V2ST/ldkj/5XZI/+V2SP/ldkj/5TXI/+X3SP/kdAi/05IFf8zEhH/OyMS/zwkEv82GBH/
NhkR/0pBFf9kdhr/d5sd/3+tH/+BsB//e6Ue/3COHP9eaRj/RTcU/zogEv86IRL/OyIS/zogEv86IBL/OyMS/zMTEf9zlB3/m+Yk
/5TWI/+V2SP/ldkj/5XZJP+T2B//ndk3/7HuT/1eZhj/MhAQ1QEDAAABAwAAMhAQ1l5mGP+x71D9ndk2/5PYH/+V2ST/ldkj/5XZ
I/+V2SP/ldgj/5baI/+U1yP/T0sW/zMTEf88JRL/OyES/zQVEf9LRBX/eqQe/5XZI/+b5ST/m+Qk/5niJP+Y4CT/nOgk/5LSIv9v
jBz/XGUY/z4oE/85HxL/OiAS/zogEv86IBL/OyMS/zMTEf9zlB3/m+Yk/5TWI/+V2SP/ldkj/5XZJP+T2B//ndk2/7HvUP1eZhj/
MhAQ1gEDAAABAwAAMhAQ1l5mGP+x71D9ndk2/5PYH/+V2ST/ldkj/5XZI/+V2SP/lNcj/5rjJP9eaxn/MxIR/zwlEv86IBL/NhcR
/2N0Gv+W2yP/muQk/5XZI/+U1iP/lNYj/5TXI/+V2SP/kdIi/0lAFf8wCxD/NhgR/zofEv86IBL/OiAS/zogEv86IBL/OyMS/zMU
Ef9zlB3/m+Yk/5TWI/+V2SP/ldkj/5XZJP+T2B//ndk2/7HvUP1eZhj/MhAQ1gEDAAABAwAAMhAQ1l5mGP+x71D9ndk2/5PYH/+V
2ST/ldkj/5XZI/+U1iP/muMk/3ulHv82GBH/OyIS/zsiEv82FxH/bIUb/5znJP+V2SP/lNYj/5TXI/+U1iP/lNYj/5TXI/+Y3yT/
iL8h/zcaEf88IxL/PCQS/zsiEv87IhL/OyIS/zsiEv87IhL/PCUS/zEPEP90lh3/m+Yk/5TWI/+V2SP/ldkj/5XZJP+T2B//ndk2
/7HvUP1eZhj/MhAQ1gEDAAABAwAAMhAQ1l5mGP+x71D9ndk2/5PYH/+V2ST/ldkj/5XZI/+V2SP/ltsj/0xFFf82GBH/PCUS/zQU
Ef9gbhn/nOck/5TWI/+U2CP/lNcj/5ngJP+b5ST/m+Qk/5XaI/+U2CP/ltsj/1piGP80FBH/NhgR/zYXEf82FxH/NhcR/zYXEf82
GBH/NBQR/0k/Ff+NyiH/l9wj/5TYI/+V2SP/ldkj/5XZJP+T2B//ndk2/7HvUP1eZhj/MhAQ1gEDAAABAwAAMhAQ1l5mGP+x71D9
ndk2/5PYH/+V2ST/ldkj/5TXI/+a4yT/e6Qe/zYYEf88IxL/NxoS/0c6FP+T1SP/ltsj/5XYI/+U1iP/muMk/4GvH/9cZRn/aoEb
/5TXI/+W3CP/ldoj/5XYI/+Brx//fakf/36qH/9+qh//fqof/36qH/9+qh//fqof/5DPIv+Y3iT/lNgj/5XZI/+V2SP/ldkj/5XZ
JP+T2B//ndk2/7HvUP1eZhj/MhAQ1gEDAAABAwAAMhAQ1l5mGP+x71D9ndk2/5PYH/+V2ST/ldkj/5TXI/+Z4iT/WmIY/zUVEf88
JRL/NRYR/3KTHP+b5ST/lNYj/5TWI/+b5iT/eqEe/zkfEv80FBH/Mg8Q/1ZYF/+X3CP/ldoj/5TYI/+a4iT/muMk/5rjJP+a4yT/
muMk/5rjJP+a4yT/muMk/5bbI/+U2CP/ldkj/5XZI/+V2SP/ldkj/5XZJP+T2B//ndk2/7HvUP1eZhj/MhAQ1gEDAAABAwAAMhAQ
1l5mGP+x71D9ndk2/5PYH/+V2ST/ldkj/5XZI/+W2yP/RzoV/zgbEf85HxL/QS0T/5DOIv+W2yP/k9Uj/5vmJP96oR7/OR4S/zke
Ev88JBL/PCQS/zMSEf9aYRj/meAk/5XYI/+U1iP/lNcj/5TXI/+U1yP/lNcj/5TXI/+U1yP/lNcj/5XYI/+V2SP/ldkj/5XZI/+V
2SP/ldkj/5XZJP+T2B//ndk2/7HvUP1eZhj/MhAQ1gEDAAABAwAAMhAQ1l5mGP+x71D9ndk2/5PYH/+V2ST/ldkj/5TXI/+Z4ST/
Znka/zMSEP8zERD/Znoa/5riJP+S1CP/m+Yk/3qhHv85HhL/OR0S/zsiEv87IRL/OiAS/zsjEv8zExH/X2wZ/5rjJP+U2CP/ldgj
/5XZI/+V2SP/ldkj/5XZI/+V2SP/ldkj/5XZI/+V2SP/ldkj/5XZI/+V2SP/ldkj/5XZJP+T2B//ndk2/7HvUP1eZhj/MhAQ1gED
AAABAwAAMhAQ1l5mGP+x71D9ndk2/5PYH/+V2ST/ldkj/5XZI/+V2iP/ltsj/3qiHv96oh7/ltoj/5TYI/+b5ST/eqIe/zkeEv85
HRL/OyIS/zsiEv83GhH/OiAS/zohEv87IxL/NBQR/2V4Gv+a5ST/lNcj/5XZI/+V2SP/ldkj/5XZI/+V2SP/ldkj/5XZI/+V2SP/
ldkj/5XZI/+V2SP/ldkj/5XZJP+T2B//ndk2/7HvUP1eZhj/MhAQ1gEDAAABAwAAMhAQ1l5mGP+x71D9ndk2/5PYH/+V2ST/ldkj
/5XZI/+V2SP/ldkj/5rkJP+a5CT/lNcj/5nhJP98px//OR4S/zkeEv87IhL/OyIS/zYYEf9JPhX/OyIS/zkeEv87IRL/OyES/zUV
Ef9rhBv/m+Yk/5TWI/+V2SP/ldkj/5XZI/+V2SP/ldkj/5XZI/+V2SP/ldkj/5XZI/+V2SP/ldkj/5XZJP+T2B//ndk2/7HvUP1e
Zhj/MhAQ1gEDAAABAwAAMhAQ1l5mGP+x71D9ndk2/5PYH/+V2ST/ldkj/5XZI/+V2SP/ldkj/5TXI/+U1iP/ldkj/5bbI/9MRRb/
NhcR/zwkEv88JBL/MxQR/1JRFv+X3CP/bIYb/zQUEf87IhL/OyES/zohEv82FxH/cZAc/5zmJP+U1iP/ldkj/5XZI/+V2SP/ldkj
/5XZI/+V2SP/ldkj/5XZI/+V2SP/ldkj/5XZJP+T2B//ndk2/7HvUP1eZhj/MhAQ1gEDAAABAwAAMhAQ1l5mGP+x71D9ndk2/5PY
H/+V2ST/ldkj/5XZI/+V2SP/ldkj/5XZI/+V2SP/ldkj/5bbI/9MRBb/NBMR/zsiEv8zERH/U1MX/5TYI/+X3CT/muMk/2V5Gv80
ExH/OyMS/zohEv86HxL/NxoR/3ebHf+b5iT/k9Yj/5XZI/+V2SP/ldkj/5TXI/+U1yP/ldkj/5XZI/+V2SP/ldkj/5XZJP+T2B//
ndk2/7HvUP1eZhj/MhAQ1gEDAAABAwAAMhAQ1l5mGP+x71D9ndk2/5PYH/+V2ST/ldkj/5XZI/+V2SP/ldkj/5XZI/+V2SP/lNcj
/5nhJP99qB//QS8T/zogEv9YXRj/lNcj/5fdI/+T1iP/ldgj/5rjJP9gbRn/NBMR/zsjEv87IhL/OR4S/zkeEv98ph7/m+Uk/5PV
I/+V2SP/ldkj/5rkJP+a5CT/ldkj/5XZI/+V2SP/ldkj/5XZJP+T2B//ndk2/7HvUP1eZhj/MhAQ1gEDAAABAwAAMhAQ1l5mGP+x
71D9ndk2/5PYH/+V2ST/ldkj/5XZI/+V2SP/ldkj/5XZI/+V2SP/ldkj/5TYI/+Z4ST/j80i/4e8IP+X3iP/ltsj/5TXI/+V2SP/
lNgj/5XZI/+Y4CT/WmEY/zQTEf87IxL/OyIS/zgdEv88IxL/gbAf/5rkJP+U1yP/ltsj/3qiHv96oh7/ltsj/5XaI/+V2SP/ldkj
/5XZJP+T2B//ndk2/7HvUP1eZhj/MhAQ1gEDAAABAwAAMhAQ1l5mGP+x71D9ndk2/5PYH/+V2ST/ldkj/5XZI/+V2SP/ldkj/5XZ
I/+V2SP/ldkj/5XZI/+U1yP/ltwj/5jfJP+V2CP/ldgj/5XZI/+V2SP/ldkj/5TYI/+W2iP/ltwj/1VXF/80FBH/OyMS/zsiEv84
GxH/PikT/4W3IP+f7CX/ZXga/zMREP8zEhD/Znka/5nhJP+U1yP/ldkj/5XZJP+T2B//ndk2/7HvUP1eZhj/MhAQ1gEDAAABAwAA
MhAQ1l5mGP+x71D9ndk2/5PYH/+V2ST/ldkj/5XZI/+V2SP/ldkj/5XZI/+V2CP/lNcj/5TXI/+U1yP/k9Yj/5PVI/+U1yP/lNcj
/5TXI/+V2SP/ldkj/5XZI/+U1yP/ltwj/5XYI/9QTBb/NBUR/zwjEv87IhL/NhgR/0Q0FP+FuSD/QjEU/zkdEv84GxH/RzoV/5bb
I/+V2SP/ldkj/5XZJP+T2B//ndk2/7HvUP1eZhj/MhAQ1gEDAAABAwAAMhAQ1l5mGP+x71D9ndk2/5PYH/+V2ST/ldkj/5XZI/+V
2SP/ldkj/5TYI/+W2yP/muMk/5rjJP+a4yT/muMk/5rjJP+a4yT/muMk/5niJP+V2SP/ldgj/5XZI/+V2SP/lNcj/5fdI/+R0iL/
S0IV/zUWEf88JBL/OyIS/zgcEv9GOBX/PCQS/zsiEv81FRH/WmIY/5niJP+U1yP/ldkj/5XZJP+T2B//ndk2/7HvUP1eZhj/MhAQ
1gEDAAABAwAAMhAQ1l5mGP+x71D9ndk2/5PYH/+V2ST/ldkj/5XZI/+V2SP/lNgj/5feJP+QzyL/fqof/36qH/9+qh//fqof/36q
H/9+qh//fakf/4GvH/+V2CP/ltsj/5XYI/+V2SP/ldkj/5TWI/+Y3yT/j8si/0Y5FP80FBH/OR8S/zohEv85HhL/Oh8S/zsiEv82
GBH/e6Ue/5rjJP+U1yP/ldkj/5XZJP+T2B//ndk2/7HvUP1eZhj/MhAQ1gEDAAABAwAAMhAQ1l5mGP+x71D9ndk2/5PYH/+V2ST/
ldkj/5XZI/+U2CP/l9wj/43KIf9JPxX/NBQR/zYYEf82FxH/NhcR/zYXEf82FxH/NhgR/zQUEf9aYhj/ltsj/5XZI/+V2SP/ldkj
/5XZI/+U1iP/meEk/4rCIf9KQBX/PikT/zsiE/86IBL/OyIS/zYYEf9NRRX/ltsj/5XZI/+V2SP/ldkj/5XZJP+T2B//ndk2/7Hv
UP1eZhj/MhAQ1gEDAAABAwAAMhAQ1l5mGP+x71D9ndk2/5PYH/+V2ST/ldkj/5XZI/+U1iP/m+Yk/3SWHf8xDxD/PCUS/zsiEv87
IhL/OyIS/zsiEv87IhL/PCUS/zwjEv83GhH/iL8h/5jfJP+U2CP/ldkj/5XZI/+V2SP/ktQj/5jfJP+b4yT/XmoZ/zcbEv86IRL/
OyIS/zYYEf97pR7/muMk/5TWI/+V2SP/ldkj/5XZJP+T2B//ndk2/7HvUP1eZhj/MhAQ1gEDAAABAwAAMhAQ1l5mGP+x71D9ndk2
/5PYH/+V2ST/ldkj/5XZI/+U1iP/m+Yk/3OUHf8zFBH/OyMS/zogEv86IBL/OiAS/zogEv86HxL/NhgR/y8LEP9JQBX/kdIi/5XZ
I/+U1yP/lNYj/5TWI/+V2SP/muQk/5XZI/9kdhr/OR4S/zofEv88JRL/MxIR/19rGf+a4yT/lNcj/5XZI/+V2SP/ldkj/5XZJP+T
2B//ndk2/7HvUP1eZhj/MhAQ1gEDAAABAwAAMhAQ1l5mGP+x71D9ndk2/5PYH/+V2ST/ldkj/5XZI/+U1iP/m+Yk/3OUHf8zExH/
OyMS/zogEv86IBL/OiAS/zkfEv8/KRP/XGYZ/2+MHP+S0iL/nOgk/5jgJP+Z4iT/m+Qk/5vlJP+W2SP/e6Qe/0xFFf80FBH/OiAS
/zwlEv8zExH/T0sW/5TYI/+W2iP/ldgj/5XZI/+V2SP/ldkj/5XZJP+T2B//ndk2/7HvUP1eZhj/MhAQ1gEDAAABAwAAMhAQ1V5m
GP+x7k/9ndk3/5PYH/+V2ST/ldkj/5XZI/+U1iP/m+Yk/3OUHf8zExH/OyMS/zogEv86IBL/OyIS/zohEv86IBL/RTgU/19qGf9x
kBz/fKUe/4KyH/+ArR//d5wd/2R2Gv9KQRX/NhkR/zYYEf88JBL/OyMS/zMSEf9OSBX/kdAi/5fdI/+U1yP/ldkj/5XZI/+V2SP/
ldkj/5XZJP+T2B//ndk3/7HuT/1eZhj/MhAQ1QEDAAABAgAAMxERzFpfFv+u6039oNs7/5PYH/+V2ST/ldkj/5XZI/+U1iP/m+Yk
/3OUHf8zExH/OyMS/zogEv87IRL/NRYR/zofEv87IxL/OBsS/zMSEf8zEhH/NxoR/zofEv85HRL/NRYR/zQTEf83GhH/PCQS/zwl
Ev83GhH/NRUR/1piGP+T1iP/l94k/5TXI/+V2SP/ldkj/5XZI/+V2SP/ldkj/5XZJP+T2B//oNs8/67rTf1aXxX/MhERywACAAAA
AQAANBQRsE9KEv+m4kP8pt9H/5PYH/+V2ST/ldkj/5XZI/+U1iP/m+Yk/3OUHf8zExH/PSUS/zUVEf9qgRv/Y3MZ/zgcEv80FBH/
OBwS/zsjEv89JhP/PCQS/zsjEv87IxL/PSUS/zwlEv86IBL/NhcR/zQVEf9GNxT/dZkd/5niJP+W2yP/lNcj/5XZI/+V2SP/ldkj
/5XZI/+V2SP/ldkj/5XZJP+T2B//pt9H/6XiQ/xPSRL/NBQRrwABAAAAAAAAOBwUfkEqEf+UyjD7ruZV/5XYJf+V2SL/ldkj/5XZ
I/+U1iP/m+Yk/3OUHf8zFBH/PSYT/zMTEf91mB7/oPAl/4OzIP9gbRn/RTYU/zkdEv80FBH/NBQR/zQVEf80FRH/NBMR/zYXEf89
JxL/UE0W/3GRHP+S0yP/muQk/5TXI/+V2CP/ldkj/5XZI/+V2SP/ldkj/5XZI/+V2SP/ldkj/5XZIv+V2CX/r+ZV/5PJMPtAKRH/
ORwUfQAAAAAAAAAAQS0UMzUVEf5tiRv+se5S/6DaPv+T2B7/ldkk/5XZI/+U1iP/m+Yk/3SWHf8yDxD/PigT/zIQEP9zlR3/muQk
/5feJP+b5CT/ktIj/4GwH/9xkRz/Z3sa/2JxGf9jdRr/a4Qb/3ifHv+KwiH/l94j/5vlJP+W2yP/lNYj/5XZI/+V2SP/ldkj/5XZ
I/+V2SP/ldkj/5XZI/+V2SP/ldkk/5PYHv+g2j7/se5R/22JG/41FRH+Qi0UMgAAAAB/AAAC//8AATcZEsFHOBL/mdcw/K/kWf+Z
2S3/k9gf/5XZJP+V2CP/l9wk/43KIf9KQBX/MxIR/0pAFf+NyiH/l9wj/5TXI/+U1iP/ltsj/5nhJP+b5iT/m+Uk/5rkJP+b5CT/
m+Uk/5rkJP+Y3iP/ldgj/5TWI/+V2CP/ldkj/5XZI/+V2SP/ldkj/5XZI/+V2SP/ldkj/5XZI/+V2ST/k9gf/5nZLf+w5Fn/mNYw
/Ec3Ev82GRLB//8AAX8AAAJVAAADAAAAAD8uETw3FhL/XWsV+6jrP/6t4Fj/mdot/5LYHv+V2SL/ldgk/5jeJP+QzyP/fqof/5DP
I/+Y3iT/ldgk/5XZJP+V2ST/ldgk/5TXJP+U1iP/lNcj/5TXI/+U1yP/lNYj/5TXI/+V2CT/ldkk/5XZJP+V2ST/ldkk/5XZJP+V
2ST/ldkk/5XZJP+V2ST/ldkk/5XZIv+S2B7/mdot/63gWP+o6z/+XmoV+zcWEv8/KhE8AAAAAFUAAAMAAAAAVQAAAwAAAAA7IhGE
OhoT/2mBF/qo6z/+sORZ/6DaPv+W2SX/k9gf/5LXH/+U2yD/mOMg/5TbIP+T1x//k9kf/5PYH/+T2B//k9gf/5PYH/+T2B//k9gf
/5PYH/+T2B//k9gf/5PYH/+T2B//k9gf/5PYH/+T2B//k9gf/5PYH/+T2B//k9gf/5PYH/+T2B//k9gf/5bZJf+g2j7/sORZ/6jq
Pv5ogRf6OhoT/zkiE4QAAAAAVQAAAwAAAAAAAAAAAAAAAVUAAAMAAAAAOiEToDoaE/9dahX9mdcw/LHuUv+v5lX/pt9H/6DbPP+d
2Tf/nNc3/53ZN/+d2jf/ndk3/53ZN/+d2Tf/ndk3/53ZN/+d2Tf/ndk3/53ZN/+d2Tf/ndk3/53ZN/+d2Tf/ndk3/53ZN/+d2Tf/
ndk3/53ZN/+d2Tf/ndk3/53ZN/+g2zz/pt9H/6/mVf+x7lH/mdYw/F1qFf06GhP/OyATnwAAAABVAAADAAAAAQAAAAAAAAAAAAAA
AAAAAAEAAAACAAAAADokE4Y2FhL/RzgS/22KGv6TyjD7puJD/K7rTf2x7k/9se5P/bHuT/2x7k/9se5P/bHuT/2x7k/9se5P/bHu
T/2x7k/9se5P/bHuT/2x7k/9se5P/bHuT/2x7k/9se5P/bHuT/2x7k/9se5P/bHuT/2x7k/9se5P/bHuT/2u6039puJD/JPKMPtt
iRr+RzgS/zYWEv87IhOFAAAAAAAAAAIAAAABAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAABAAAAAQAAAAA/KxNAOBkSvDUVEv9BKhH/
T0kS/1pfFv9eZhj/XmYY/15mGP9eZhj/XmYY/15mGP9eZhj/XmYY/15mGP9eZhj/XmYY/15mGP9eZhj/XmYY/15mGP9eZhj/XmYY
/15mGP9eZhj/XmYY/15mGP9eZhj/XmYY/15mGP9aXxb/T0kS/0EpEf81FRL/ORkTuzwsFD8AAAAAAAAAAQAAAAEAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAFUAAAMAAAAAAAEAAD4rEzU5GhJ9NRQRrzMREcwyEBDWMhAQ1jIQENYyEBDWMhAQ1jIQENYy
EBDWMhAQ1jIQENYyEBDWMhAQ1jIQENYyEBDWMhAQ1jIQENYyEBDWMhAQ1jIQENYyEBDWMhAQ1jIQENYyEBDWMhAQ1jIQENUzERHL
NBQRrjkcEn0+KxM1AAEAAAAAAABVAAADAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAABVAAADAAAA
AQAAAAAAAAAAAAEAAAECAAABAwAAAQMAAAEDAAABAwAAAQMAAAEDAAABAwAAAQMAAAEDAAABAwAAAQMAAAEDAAABAwAAAQMAAAED
AAABAwAAAQMAAAEDAAABAwAAAQMAAAEDAAABAwAAAQMAAAEDAAABAgAAAAEAAAAAAAAAAAAAAAAAAVUAAAMAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAoAAAAQAAAAIAAAAABACAAAAAAAABAAADEDgAAxA4AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAFUAAANVAAADAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAFUAAANVAAADAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAfwAAAgAAAAEAAAAAAAAAAD8qFQw9JRI2PCYTXTsnE3M9JxJ8
PCYSfjwmEn48JhJ+PCYSfjwmEn48JhJ+PCYSfjwmEn48JhJ+PCYSfjwmEn48JhJ+PCYSfjwmEn48JhJ+PCYSfjwmEn48JhJ+PCYS
fjwmEn48JhJ+PCYSfjwmEn48JhJ+PCYSfjwmEn48JhJ+PCYSfjwmEn48JhJ+PScSfDsnE3M8JhNdPSUSNkUuFwsAAAAAAAAAAAAA
AAF/AAACAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAgAAAAAA
AAAAPSQSRj0lE545HxHlOBoS/zgXE/84FRP/OBQS/zcUEv83FBL/NxQS/zcUEv83FBL/NxQS/zcUEv83FBL/NxQS/zcUEv83FBL/
NxQS/zcUEv83FBL/NxQS/zcUEv83FBL/NxQS/zcUEv83FBL/NxQS/zcUEv83FBL/NxQS/zcUEv83FBL/NxQS/zcUEv83FBL/NxQS
/zgUEv84FRP/OBcT/zgaEv85HxHlPSUTnj4kEkUAAAAAAAAAAAAAAAIAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAABfwAAAgAAAAA4IhE7PSQTuzkcE/84FxP/PCMS/0lBEv9YYRT9YnQX+2d9Gfpofhn6aH4Z+mh+Gfpo
fhn6aH4Z+mh+Gfpofhn6aH4Z+mh+Gfpofhn6aH4Z+mh+Gfpofhn6aH4Z+mh+Gfpofhn6aH4Z+mh+Gfpofhn6aH4Z+mh+Gfpofhn6
aH4Z+mh+Gfpofhn6aH4Z+mh+Gfpofhn6aH4Z+mh+GfpnfRn6YnQX+1hhFP1JQBL/PCMS/zgXE/85HRP/PSMTujkeEToAAAAAfwAA
AgAAAAEAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAABAAAAAAAAAAA6JBJ+OiAS/DgXEv9CMxP+ZnsX+4a6
If6b2TH+peQ//6zrSP+v70z/sO9O/7DvTv+w707/sO9O/7DvTv+w707/sO9O/7DvTv+w707/sO9O/7DvTv+w707/sO9O/7DvTv+w
707/sO9O/7DvTv+w707/sO9O/7DvTv+w707/sO9O/7DvTv+w707/sO9O/7DvTv+w707/sO9O/7DvTv+w707/r+9M/6zrSP+l5D//
m9kx/oa6If5mexf7QjIT/jgWEv86IBL7OyISfQAAAAAAAAAAAAAAAQAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAABAAAA
ASoAAAY7IxKjPB8T/zkdEv5idBf8kc0l/6jqPv+w51X/sONb/67hWf+q3lH/p91M/6bcSv+m3Er/ptxK/6bcSv+m3Er/ptxK/6bc
Sv+m3Er/ptxK/6bcSv+m3Er/ptxK/6bcSv+m3Er/ptxK/6bcSv+m3Er/ptxK/6bcSv+m3Er/ptxK/6bcSv+m3Er/ptxK/6bcSv+m
3Er/ptxK/6bcSv+m3Er/ptxK/6fdTP+q3lL/ruFZ/7DjW/+w51X/qOo+/5HOJf9icxb8OR4S/jwfE/87IhKiKgAABgAAAAIAAAAB
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAABVQAAAwAAAAE7IhKkPB4T/z4pE/t5oxv+o+g0/67kVf+u4Fz/pt5I/53cNP+X2if/ldkj
/5XZIv+U2SH/lNkh/5TZIf+U2SH/lNkh/5TZIf+U2SH/lNkh/5TZIf+U2SH/lNkh/5TZIf+U2SH/lNkh/5TZIf+U2SH/lNkh/5TZ
If+U2SH/lNkh/5TZIf+U2SH/lNkh/5TZIf+U2SH/lNkh/5TZIf+U2SH/lNgh/5TYIf+V2SL/ldkj/5faJ/+d3DT/pt5I/67gXP+u
5FX/o+g0/3miG/4+KBP7PB4T/zsiEqQAAAAAVQAAAwAAAAEAAAAAAAAAAAAAAAAAAAAAVQAAAwAAAAA7IhJ9PB8U/z4pE/uBsx3/
p+o+/6/gXf+p307/mtst/5TZIP+T2CD/lNki/5XZI/+V2SP/ldkj/5XZI/+V2SP/ldkj/5XZI/+V2SP/ldkj/5XZI/+V2SP/ldkj
/5XZI/+V2SP/ldkj/5XZI/+V2SP/ldkj/5XZI/+V2SP/ldkj/5XZI/+V2SP/ldkj/5XZI/+V2SP/ldkj/5XZI/+V2SP/lNcj/5bb
I/+W2yP/lNcj/5XZI/+V2SL/k9gg/5TZIP+a2y3/qd9O/6/gXf+n6j7/gbIe/z4pE/s8HxT/OyISfQAAAAAAAAADAAAAAAAAAAAA
AAAAfwAAAgAAAAA8IBI3OyAS+zkdEvx5ohz+qOo+/6/fXv+k3kP/ldki/5TZIf+V2SP/ldkk/5XZI/+V2SP/ldkj/5XZI/+V2SP/
ldkj/5XZI/+V2SP/ldkj/5XZI/+V2SP/ldkj/5XZI/+V2SP/ldkj/5XZI/+V2SP/ldkj/5XZI/+V2SP/ldkj/5XZI/+V2SP/ldkj
/5XZI/+V2SP/ldkj/5XZI/+V2SP/ldkj/5nhJP+S0yP/ktMj/5nhJP+V2SP/ldkj/5XZJP+V2SP/lNkh/5XZIv+l3kP/r99e/6jq
Pf95ohv+OR0S/DsgEvs4IRI2AAAAAH8AAAIAAAAAAAAAAP8AAAEAAAABOiIRvzgWE/9hcxb8o+g0/6/fXf+k3kP/k9gg/5XZI/+V
2ST/ldkj/5XZI/+V2SP/ldkj/5XZI/+V2SP/ldkj/5XZI/+V2SP/ldkj/5XZI/+V2SP/ldkj/5XZI/+V2SP/lNgj/5TWI/+U1iP/
lNgj/5XYI/+V2SP/ldgj/5TXI/+T1iP/lNcj/5XYI/+V2SP/ldkj/5XZI/+V2SP/lNgj/5feI/9shxv/QzET/0MxE/9shxv/l94j
/5TYI/+V2SP/ldkj/5XZJP+V2SP/k9gg/6TeQ/+v313/o+k0/2JzF/w4FxP/OyIRvgAAAAH/AAABAAAAAFUAAAMAAAAAPCUSRDkd
E/9CMxL9kc4l/67lVf+p307/ldkj/5XZIv+V2SP/ldkj/5XZI/+V2SP/ldkj/5XZI/+V2SP/ldkj/5XZI/+V2SP/ldkj/5XZI/+V
2SP/ldkj/5TYI/+U1iP/ldoj/5jfJP+b5ST/m+Yk/5jgJP+X3CP/ltwj/5fdI/+a4iT/nOck/5rjJP+X3SP/ldgj/5TWI/+V2CP/
lNcj/5niJP98pR7/NRYR/zgcEf84HBH/NRYR/3ylHv+Z4iT/lNcj/5XZI/+V2SP/ldkj/5XZIv+V2SP/qd9O/67lVf+RziX/QjMS
/TkdE/85JhNCAAAAAFUAAANVAAADAAAAADwkE6E4FxP/ZnwX+6jqP/+u4Fz/mtsu/5PZIf+V2ST/ldkj/5XZI/+V2SP/ldkj/5XZ
I/+V2SP/ldkj/5XZI/+V2SP/ldkj/5XZI/+V2SP/lNgj/5TXI/+Y3yT/m+Qk/5TXI/+FuCD/cpId/2R1Gv9aYhj/VVYX/1RVF/9X
Whf/XmgZ/2h/G/94nx7/jMYh/5feI/+b5ST/ltsj/5LTI/+c6CT/Z3wa/zMSEf89JBL/PSQS/zMSEf9nfBr/nOgk/5PWI/+V2SP/
ldkj/5XZI/+V2ST/k9kh/5rbLv+u4Fz/p+o+/2Z8F/s4FxP/OyQTnwAAAABVAAADAAAAAEUuAAs5HxHmPCMS/4i8Iv2w51X/pt5I
/5TYIf+V2ST/ldkj/5XZI/+V2SP/ldkj/5XZI/+V2SP/ldkj/5XZI/+V2SP/ldkj/5XZI/+V2SP/lNYj/5jfJP+a4iT/h70g/2Z6
Gv9KQRX/OyIS/zUXEf8zEhH/NRUR/zUXEf81FxH/NRYR/zQUEf8zExH/OBsS/z8pE/9TUxf/cpId/5DPIv+Z4ST/nekk/2Z6Gv8z
EhH/PCMS/zwjEv8zERH/Z3wa/5zoJP+T1iP/ldkj/5XZI/+V2SP/ldkj/5XZJP+U2SH/p95I/7DoVf+HuiH9PCMS/zkfEeUzMwAK
AAAAAAAAAAA7JBI4NxoS/0lBEv+b2jH/sONb/53bNP+T2CD/ldkk/5XZI/+V2SP/ldkj/5XZI/+V2SP/ldkj/5XZI/+V2SP/ldkj
/5XZI/+U2CP/ldkj/5vkJP+IwCH/XGYY/zwlEv80FBH/NxoR/zofEv87IhL/PCMS/zsjEv87IhL/OyIS/zsjEv87IxL/OyMS/zoh
Ev85HhL/NRYR/zUWEf9FNhT/aoAb/5rjJP9rhBv/Mg8R/zwjEv88IxL/MxER/2d8Gv+c6CT/k9Yj/5XZI/+V2SP/ldkj/5XZI/+V
2ST/lNkg/53cNP+w41v/m9kx/0lAEv83GhL/PSUSNgAAAAAAAAAAOyUSXjgWE/9YYRT9peQ//67hWf+X2Sb/ldki/5XZI/+V2SP/
ldkj/5XZI/+V2SP/ldkj/5XZI/+V2SP/ldkj/5XZI/+U1yP/l90j/5bcI/9rhBv/PicS/zUVEf85HxL/OyMS/zsiEv87IRL/OyIS
/zwjEv87IhL/OiES/zogEv86IRL/OyMS/zsjEv87IhL/OiES/zsiEv87IhL/OBsR/zIREf9QTRb/VlgX/zUXEf87IhL/PCMS/zMR
Ef9nfBr/nOgk/5PWI/+V2SP/ldkj/5XZI/+V2SP/ldkj/5XZIv+X2Sf/ruFZ/6XkP/9YYRT9NxYT/zwmE10AAAAAAAAAAD4nEXM4
FBP/Y3UX+6zsSP+q3lH/ldkj/5XZI/+V2SP/ldkj/5XZI/+V2SP/ldkj/5XZI/+V2SP/ldkj/5XZI/+U1yP/mOAk/4/MIv9UVRf/
NBQR/zkeEv87IxL/OiAS/zshEv87IhL/OR4S/zYXEf8zEhH/NhcR/zgcEv85HRL/OBsS/zQVEf80ExH/NxkR/zofEv87IhL/OiAS
/zshEv87IxL/NxkR/zcbEv87IRL/OiAS/zwjEv8zERH/Z3wa/5zoJP+T1iP/ldkj/5XZI/+V2SP/ldkj/5XZI/+V2SP/ldkj/6re
Uv+s60f/YnQW+zcUE/8+JxFzAAAAAAAAAAA9JhJ9OBQS/2d9Gfqv70z/p91M/5XZIv+V2SP/ldkj/5XZI/+V2SP/ldkj/5XZI/+V
2SP/ldkj/5XZI/+U1yP/mOAk/4rDIf9IPBX/NBQR/zsjEv86IRL/OiAS/zsjEv84GxL/NRUR/z0mE/9SUBf/ZXka/3KTHP96oh7/
fKUe/3ieHv9uihz/XmoZ/0pBFf86IBL/NhgR/zogEv86IBL/OiAS/zsiEv87IRL/OiAS/zogEv88IxL/MxER/2d8Gv+c6CT/k9Yj
/5XZI/+V2SP/ldkj/5XZI/+V2SP/ldkj/5XZIv+n3Uz/r+5M/2d9Gfo3FBL/OycSfAAAAAAAAAAAPCYSfjgUEv9ofhn6sO9N/6fd
TP+U2SL/ldkj/5XZI/+V2SP/ldkj/5XZI/+V2SP/ldkj/5XZI/+U1yP/mN8k/4zHIf9GORT/NRcR/zwjEv86IBL/OyES/zogEv81
FRH/RDQU/2qBG/+JwSH/l9wk/5vmJP+b5ST/muIk/5niJP+a4yT/nOck/57rJf+R0SL/e6Qe/1ZaF/86IRL/OiAS/zogEv86IBL/
OiAS/zogEv86IBL/PCMS/zMREf9nfBr/nOgk/5PWI/+V2SP/ldkj/5XZI/+V2SP/ldkj/5XZI/+U2SL/p91M/7DvTf9ofhn6OBQS
/zwmEn4AAAAAAAAAADwmEn44FBL/aH4Z+rDvTf+n3Uz/lNki/5XZI/+V2SP/ldkj/5XZI/+V2SP/ldkj/5XZI/+U2CP/ltoj/5PV
I/9NRxX/NRUR/zskEv86IBL/OyIS/zkcEv84HRL/Y3Ma/5DOIv+b5ST/l94j/5XZI/+U1iP/lNYj/5TXI/+U1yP/k9Yj/5bbI/9r
hRv/QzIT/0MzFP9DMhP/OiAS/zogEv86IBL/OiAS/zogEv86IBL/OiAS/zwjEv8zERH/Z3wa/5zoJP+T1iP/ldkj/5XZI/+V2SP/
ldkj/5XZI/+V2SP/lNki/6fdTP+w703/aH4Z+jgUEv88JhJ+AAAAAAAAAAA8JhJ+OBQS/2h+Gfqw703/p91M/5TZIv+V2SP/ldkj
/5XZI/+V2SP/ldkj/5XZI/+V2SP/lNcj/5rjJP9fbRn/NBMR/zwkEv86HxL/OyIS/zcaEv8/KxP/e6Qe/5vlJP+X3CP/k9Yj/5TY
I/+V2SP/ldkj/5XZI/+V2SP/lNcj/5niJP98ph7/NRYR/zgaEf84HBL/OBwS/zogEv86IBL/OiAS/zogEv86IBL/OiAS/zogEv88
IxL/MxER/2d8Gv+c6CT/k9Yj/5XZI/+V2SP/ldkj/5XZI/+V2SP/ldkj/5TZIv+n3Uz/sO9N/2h+Gfo4FBL/PCYSfgAAAAAAAAAA
PCYSfjgUEv9ofhn6sO9N/6fdTP+U2SL/ldkj/5XZI/+V2SP/ldkj/5XZI/+V2SP/lNcj/5rjJP97pR7/NxsR/zshEv86IBL/OyIS
/zgbEf9BLxP/hLgg/5vlJP+U1iP/ldgj/5XZI/+V2SP/ldkj/5XZI/+V2SP/ldkj/5PWI/+c6ST/Z3sa/zQTEf89JhL/OyES/zsh
Ev86IRL/OiES/zohEv86IRL/OiES/zohEv86IRL/PSUS/zMSEf9nexr/nOgk/5PWI/+V2SP/ldkj/5XZI/+V2SP/ldkj/5XZI/+U
2SL/p91M/7DvTf9ofhn6OBQS/zwmEn4AAAAAAAAAADwmEn44FBL/aH4Z+rDvTf+n3Uz/lNki/5XZI/+V2SP/ldkj/5XZI/+V2SP/
ldkj/5XZI/+U2CP/S0QV/zYYEf87IhL/OyES/zkfEv88JBL/gbEf/5vlJP+T1SP/ldkj/5XZI/+V2SP/lNcj/5XZI/+V2SP/lNcj
/5XZI/+U1yP/meIk/3ylHv81FhH/OBsR/zkeEv85HRL/OR0S/zkdEv85HRL/OR0S/zkdEv85HRL/OR4S/zgbEf81FhH/fKUe/5ni
JP+U1yP/ldkj/5XZI/+V2SP/ldkj/5XZI/+V2SP/lNki/6fdTP+w703/aH4Z+jgUEv88JhJ+AAAAAAAAAAA8JhJ+OBQS/2h+Gfqw
703/p91M/5TZIv+V2SP/ldkj/5XZI/+V2SP/ldkj/5TWI/+a5CT/dZkd/zUXEf87IhL/OiAS/zsiEv81FxH/b4wc/5vnJP+T1SP/
ldkj/5XZI/+V2CP/ldgj/5rjJP+W2iP/ltoj/5rjJP+V2CP/ldkj/5TYI/+X3iP/bIcb/0MyE/8/KRP/PyoT/z8qE/8/KhP/PyoT
/z8qE/8/KhP/PyoT/z8pE/9DMhP/bIcb/5feI/+U2CP/ldkj/5XZI/+V2SP/ldkj/5XZI/+V2SP/ldkj/5TZIv+n3Uz/sO9N/2h+
Gfo4FBL/PCYSfgAAAAAAAAAAPCYSfjgUEv9ofhn6sO9N/6fdTP+U2SL/ldkj/5XZI/+V2SP/ldkj/5XZI/+V2SP/l90k/1FOFv82
FxH/OyIS/zsiEv82FxH/UU4W/5fdI/+V2CP/ldgj/5XZI/+V2CP/ldgj/5jfI/9ykRz/T0sW/09LFv9ykRz/mN8j/5XYI/+V2CP/
ldkj/5nhJP+S0yL/kM8i/5DPIv+QzyL/kM8i/5DPIv+QzyL/kM8i/5DPIv+QzyL/ktMi/5nhJP+V2SP/ldkj/5XZI/+V2SP/ldkj
/5XZI/+V2SP/ldkj/5XZI/+U2SL/p91M/7DvTf9ofhn6OBQS/zwmEn4AAAAAAAAAADwmEn44FBL/aH4Z+rDvTf+n3Uz/lNki/5XZ
I/+V2SP/ldkj/5XZI/+V1yP/mN8j/4W4IP87IhL/Oh8S/zohEv86IRL/OBwR/32pHv+a4yT/lNYj/5XZI/+V2CP/ldgj/5rjJP9m
ehr/NBQR/zYYEf82GBH/MxQR/2l/G/+b4yT/lNcj/5XYI/+U1yP/ltsj/5bcI/+W3CP/ltwj/5bcI/+W3CP/ltwj/5bcI/+W3CP/
ltwj/5bbI/+U1yP/ldkj/5XZI/+V2SP/ldkj/5XZI/+V2SP/ldkj/5XZI/+V2SP/lNki/6fdTP+w703/aH4Z+jgUEv88JhJ+AAAA
AAAAAAA8JhJ+OBQS/2h+Gfqw703/p91M/5TZIv+V2SP/ldkj/5XZI/+V2SP/k9Yj/5znJP9shhv/NRUR/zwjEv87IhL/NxkS/05I
Ff+W2iP/ldkj/5XZI/+V2CP/ldgj/5riJP9mehr/NRYR/zsiEv87IhL/OyIS/zshEv82FxH/bokc/5vlJP+U1yP/ldkj/5XYI/+V
2CP/ldgj/5XYI/+V2CP/ldgj/5XYI/+V2CP/ldgj/5XYI/+V2CP/ldkj/5XZI/+V2SP/ldkj/5XZI/+V2SP/ldkj/5XZI/+V2SP/
ldkj/5TZIv+n3Uz/sO9N/2h+Gfo4FBL/PCYSfgAAAAAAAAAAPCYSfjgUEv9ofhn6sO9N/6fdTP+U2SL/ldkj/5XZI/+V2SP/ldkj
/5PWI/+c5yT/bIYb/zIQEf89JhL/PSYS/zIQEf9rgxz/m+Uk/5TWI/+V2CP/ldgj/5rjJP9meRr/NRUR/zshEv86IRL/OiAS/zog
Ev86IRL/OiAS/zYaEv9zlB3/m+Uk/5PWI/+V2SP/ldkj/5XZI/+V2SP/ldkj/5XZI/+V2SP/ldkj/5XZI/+V2SP/ldkj/5XZI/+V
2SP/ldkj/5XZI/+V2SP/ldkj/5XZI/+V2SP/ldkj/5XZI/+U2SL/p91M/7DvTf9ofhn6OBQS/zwmEn4AAAAAAAAAADwmEn44FBL/
aH4Z+rDvTf+n3Uz/lNki/5XZI/+V2SP/ldkj/5XZI/+V2CP/ltwj/43JIf9IPRT/MxEQ/zMREP9IPRT/jcoi/5bcI/+U1yP/ldgj
/5riJP9meRr/NRYR/zshEv86IRL/OiAS/zogEv86IBL/OiAS/zoiEv85HxL/OB0S/3mfHv+b5ST/k9Yj/5XZI/+V2SP/ldkj/5XZ
I/+V2SP/ldkj/5XZI/+V2SP/ldkj/5XZI/+V2SP/ldkj/5XZI/+V2SP/ldkj/5XZI/+V2SP/ldkj/5XZI/+V2SP/lNki/6fdTP+w
703/aH4Z+jgUEv88JhJ+AAAAAAAAAAA8JhJ+OBQS/2h+Gfqw703/p91M/5TZIv+V2SP/ldkj/5XZI/+V2SP/ldkj/5TYI/+Y3yP/
jckh/2yGG/9shhv/jckh/5feI/+U2CP/ldkj/5riJP9mehr/NRUR/zshEv86IRL/OiAS/zogEv87IRL/OyES/zogEv86IBL/OyIS
/zkdEv87IRL/fakf/5vkJP+U1SP/ldkj/5XZI/+V2SP/ldkj/5XZI/+V2SP/ldkj/5XZI/+V2SP/ldkj/5XZI/+V2SP/ldkj/5XZ
I/+V2SP/ldkj/5XZI/+V2SP/ldkj/5TZIv+n3Uz/sO9N/2h+Gfo4FBL/PCYSfgAAAAAAAAAAPCYSfjgUEv9ofhn6sO9N/6fdTP+U
2SL/ldkj/5XZI/+V2SP/ldkj/5XZI/+V2SP/lNgj/5fcI/+c5yT/nOck/5fcI/+U2CP/ldkj/5ngJP9nexr/NRYR/zshEv86IRL/
OiAS/zogEv86IRL/NxkR/zcaEf87IhL/OiAS/zogEv87IhL/OBwS/z0nE/+Csh//muMk/5TVI/+V2SP/ldkj/5XZI/+V2SP/ldkj
/5XZI/+V2SP/ldkj/5XZI/+V2SP/ldkj/5XZI/+V2SP/ldkj/5XZI/+V2SP/ldkj/5XZI/+U2SL/p91M/7DvTf9ofhn6OBQS/zwm
En4AAAAAAAAAADwmEn44FBL/aH4Z+rDvTf+n3Uz/lNki/5XZI/+V2SP/ldkj/5XZI/+V2SP/ldkj/5XZI/+V2CP/k9Yj/5PWI/+V
2CP/lNcj/5rjJP9xkR3/NBQR/zshEv86IRL/OiAS/zohEv87IRL/NRUR/2Z6Gv9aYRj/NBMR/zsjEv86IBL/OiAS/zsiEv83GxH/
QS4U/4e8If+Z4iT/lNYj/5XZI/+V2SP/ldkj/5XZI/+V2SP/ldkj/5XZI/+V2SP/ldkj/5XZI/+V2SP/ldkj/5XZI/+V2SP/ldkj
/5XZI/+V2SP/lNki/6fdTP+w703/aH4Z+jgUEv88JhJ+AAAAAAAAAAA8JhJ+OBQS/2h+Gfqw703/p91M/5TZIv+V2SP/ldkj/5XZ
I/+V2SP/ldkj/5XZI/+V2SP/ldkj/5XZI/+V2SP/ldkj/5XZI/+W2iP/T0oW/zYYEf87IxL/OiAS/zohEv87IhL/NRYR/2R2Gv+b
5ST/lNgj/1JQFv80FRH/OyQS/zogEv86IBL/OyMS/zcZEf9ENRT/i8Qh/5jgJP+U1iP/ldkj/5XZI/+V2SP/ldkj/5XZI/+V2SP/
ldkj/5XZI/+V2SP/ldkj/5XZI/+V2SP/ldkj/5XZI/+V2SP/ldkj/5TZIv+n3Uz/sO9N/2h+Gfo4FBL/PCYSfgAAAAAAAAAAPCYS
fjgUEv9ofhn6sO9N/6fdTP+U2SL/ldkj/5XZI/+V2SP/ldkj/5XZI/+V2SP/ldkj/5XZI/+V2SP/ldkj/5XZI/+V2SP/ltoj/09K
Fv82GRH/PCQS/zsiEv87IhL/NRUR/2V3Gv+a4yT/lNcj/5bcI/+S0yP/TUcW/zUWEf87JBL/OiAS/zogEv87IxL/NhcR/0k+FP+P
zCL/l94k/5TXI/+V2SP/ldkj/5XZI/+V2SP/ldkj/5XZI/+V2SP/ldkj/5XZI/+V2SP/ldkj/5XZI/+V2SP/ldkj/5XZI/+U2SL/
p91M/7DvTf9ofhn6OBQS/zwmEn4AAAAAAAAAADwmEn44FBL/aH4Z+rDvTf+n3Uz/lNki/5XZI/+V2SP/ldkj/5XZI/+V2SP/ldkj
/5XZI/+V2SP/ldkj/5XZI/+V2SP/lNcj/5riJP9ykR3/MxIR/zYYEf82GBH/NBQR/2V4Gv+a4iT/ldkj/5XYI/+U1yP/l94k/4/M
Iv9IPhT/NhcR/zsjEv86IBL/OiAS/zskEv81FhH/TUcW/5LSIv+X3CP/lNcj/5XZI/+V2SP/ldkj/5XYI/+T1iP/k9Yj/5XYI/+V
2SP/ldkj/5XZI/+V2SP/ldkj/5XZI/+V2SP/lNki/6fdTP+w703/aH4Z+jgUEv88JhJ+AAAAAAAAAAA8JhJ+OBQS/2h+Gfqw703/
p91M/5TZIv+V2SP/ldkj/5XZI/+V2SP/ldkj/5XZI/+V2SP/ldkj/5XZI/+V2SP/ldkj/5XZI/+V2CP/l90j/3KSHP9PShb/T0sW
/3KRHP+Y4CP/ldkj/5XYI/+V2SP/ldkj/5TWI/+Y4CT/i8Uh/0Q2FP83GBH/OyMS/zogEv86IBL/OyQS/zQVEf9SURb/ldgj/5bc
I/+U1yP/ldkj/5TYI/+X3CP/nOck/5znJP+X3CP/lNgj/5XZI/+V2SP/ldkj/5XZI/+V2SP/ldkj/5TZIv+n3Uz/sO9N/2h+Gfo4
FBL/PCYSfgAAAAAAAAAAPCYSfjgUEv9ofhn6sO9N/6fdTP+U2SL/ldkj/5XZI/+V2SP/ldkj/5XZI/+V2SP/ldkj/5XZI/+V2SP/
ldkj/5XZI/+V2SP/ldkj/5XZI/+a4yT/ltoj/5baI/+a4yT/ldgj/5XYI/+V2SP/ldkj/5XZI/+V2SP/lNYj/5niJP+HvCH/QS4U
/zcaEf87IhL/OiAS/zogEv88IxL/NBQR/1daF/+W3CP/ltsj/5TWI/+X3iP/jckh/2yGG/9shhv/jckh/5jfI/+U2CP/ldkj/5XZ
I/+V2SP/ldkj/5XZI/+U2SL/p91M/7DvTf9ofhn6OBQS/zwmEn4AAAAAAAAAADwmEn44FBL/aH4Z+rDvTf+n3Uz/lNki/5XZI/+V
2SP/ldkj/5XZI/+V2SP/ldkj/5XZI/+V2SP/ldkj/5XZI/+V2SP/ldkj/5XZI/+V2SP/lNcj/5XZI/+V2SP/lNcj/5XZI/+V2SP/
ldkj/5XZI/+V2SP/ldkj/5XZI/+U1SP/muMk/4KzIP8+JxP/OBwR/zsiEv86IBL/OiAS/zwjEv80FBH/XGUY/5jeI/+X3ST/jckh
/0g9FP8zERD/MxEQ/0g9FP+NySH/ltwj/5XYI/+V2SP/ldkj/5XZI/+V2SP/lNki/6fdTP+w703/aH4Z+jgUEv88JhJ+AAAAAAAA
AAA8JhJ+OBQS/2h+Gfqw703/p91M/5TZIv+V2SP/ldkj/5XZI/+V2SP/ldkj/5XZI/+V2SP/ldkj/5XZI/+V2SP/ldkj/5XZI/+V
2SP/ldkj/5XZI/+V2SP/ldkj/5XZI/+V2SP/ldkj/5XZI/+V2SP/ldkj/5XZI/+V2SP/ldkj/5TVI/+a5CT/fqsf/zsiEv85HRL/
OyIS/zogEv86IBL/OyIS/zQUEf9hbhn/n+0l/2uDG/8yEBH/PSYS/z0mEv8yEBH/bYcb/5zmJP+T1iP/ldkj/5XZI/+V2SP/ldkj
/5TZIv+n3Uz/sO9N/2h+Gfo4FBL/PCYSfgAAAAAAAAAAPCYSfjgUEv9ofhn6sO9N/6fdTP+U2SL/ldkj/5XZI/+V2SP/ldkj/5XZ
I/+V2SP/ldkj/5XZI/+V2SP/ldkj/5XYI/+V2CP/ldgj/5XYI/+V2CP/ldgj/5XYI/+V2CP/ldgj/5XYI/+V2CP/ldkj/5XZI/+V
2SP/ldkj/5XZI/+V2SP/k9Yj/5vlJP95nx7/OR0S/zkeEv86IhL/OiAS/zogEv87IhL/NRUR/3GQHf9SURb/NRcR/zsiEv88IxL/
NRUR/22HG/+c5yT/k9Yj/5XZI/+V2SP/ldkj/5XZI/+U2SL/p91M/7DvTf9ofhn6OBQS/zwmEn4AAAAAAAAAADwmEn44FBL/aH4Z
+rDvTf+n3Uz/lNki/5XZI/+V2SP/ldkj/5XZI/+V2SP/ldkj/5XZI/+V2SP/ldkj/5TXI/+W2yP/ltwj/5bcI/+W3CP/ltwj/5bc
I/+W3CP/ltwj/5bcI/+W3CP/ltsj/5TXI/+V2SP/ldkj/5XZI/+V2SP/ldkj/5XZI/+T1iP/m+Uk/3SUHf83GhL/OiAS/zohEv86
IBL/OyES/zkdEv9CMBT/PSUS/zofEv86IRL/Oh8S/zsiEv+EuCD/mN8j/5XXI/+V2SP/ldkj/5XZI/+V2SP/lNki/6fdTP+w703/
aH4Z+jgUEv88JhJ+AAAAAAAAAAA8JhJ+OBQS/2h+Gfqw703/p91M/5TZIv+V2SP/ldkj/5XZI/+V2SP/ldkj/5XZI/+V2SP/ldkj
/5XZI/+Z4ST/ktMi/5DPIv+QzyL/kM8i/5DPIv+QzyL/kM8i/5DPIv+QzyL/kM8i/5LTIv+Z4ST/ldkj/5XZI/+V2SP/ldkj/5XZ
I/+V2SP/ldkj/5TXI/+b5ST/booc/zYXEf87IhL/OyMS/zohEv86IRL/Oh8S/zogEv86IBL/OyIS/zYXEf9RTxb/l90k/5XZI/+V
2SP/ldkj/5XZI/+V2SP/ldkj/5TZIv+n3Uz/sO9N/2h+Gfo4FBL/PCYSfgAAAAAAAAAAPCYSfjgUEv9ofhn6sO9N/6fdTP+U2SL/
ldkj/5XZI/+V2SP/ldkj/5XZI/+V2SP/ldkj/5TYI/+X3iP/bIcb/0MyE/8/KRP/PyoT/z8qE/8/KhP/PyoT/z8qE/8/KhP/PyoT
/z8pE/9DMhP/bIcb/5feI/+U2CP/ldkj/5XZI/+V2SP/ldkj/5XZI/+V2SP/lNcj/5rjJP9pfxv/NBMR/zUWEf84HBL/OiAS/zog
Ev86IBL/OiAS/zsiEv82FxH/dpkd/5rkJP+U1iP/ldkj/5XZI/+V2SP/ldkj/5XZI/+U2SL/p91M/7DvTf9ofhn6OBQS/zwmEn4A
AAAAAAAAADwmEn44FBL/aH4Z+rDvTf+n3Uz/lNki/5XZI/+V2SP/ldkj/5XZI/+V2SP/ldkj/5TXI/+Z4iT/fKUe/zUWEf84GxH/
OR4S/zkdEv85HRL/OR0S/zkdEv85HRL/OR0S/zkdEv85HhL/OBsR/zUWEf98ph7/meIk/5TXI/+V2SP/ldkj/5XZI/+V2SP/ldkj
/5XZI/+V2CP/mN8j/3COHP9SUhf/RjkU/zkfEv86IBL/OiAS/zsiEv82GBH/TEUV/5XYI/+V2SP/ldkj/5XZI/+V2SP/ldkj/5XZ
I/+V2SP/lNki/6fdTP+w703/aH4Z+jgUEv88JhJ+AAAAAAAAAAA8JhJ+OBQS/2h+Gfqw703/p91M/5TZIv+V2SP/ldkj/5XZI/+V
2SP/ldkj/5XZI/+T1iP/nOgk/2d8Gv8zEhH/PSUS/zohEv86IRL/OiES/zohEv86IRL/OiES/zohEv87IRL/OyES/z0mEv80ExH/
Z3sa/5zoJP+T1iP/ldkj/5XZI/+V2SP/ldkj/5XZI/+V2SP/lNcj/5PVI/+g7yX/hbkg/0MzFP85HRL/OiES/zohEv86IRL/NxsR
/3ymHv+a4iT/lNcj/5XZI/+V2SP/ldkj/5XZI/+V2SP/ldkj/5TZIv+n3Uz/sO9N/2h+Gfo4FBL/PCYSfgAAAAAAAAAAPCYSfjgU
Ev9ofhn6sO9N/6fdTP+U2SL/ldkj/5XZI/+V2SP/ldkj/5XZI/+V2SP/k9Yj/5zoJP9nfBr/MxER/zwjEv86IBL/OiAS/zogEv86
IBL/OiAS/zogEv86IBL/OBwS/zgcEv84GhH/NRYR/3ylHv+Z4iT/lNcj/5XZI/+V2SP/ldkj/5XZI/+U2CP/k9Yj/5fcI/+b5ST/
eqMe/0AsE/83GhH/OyES/zogEv88JBL/NBMR/2FtGf+a4iT/lNcj/5XZI/+V2SP/ldkj/5XZI/+V2SP/ldkj/5XZI/+U2SL/p91M
/7DvTf9ofhn6OBQS/zwmEn4AAAAAAAAAADwmEn44FBL/aH4Z+rDvTf+n3Uz/lNki/5XZI/+V2SP/ldkj/5XZI/+V2SP/ldkj/5PW
I/+c6CT/Z3wa/zMREf88IxL/OiAS/zogEv86IBL/OiAS/zogEv86IBL/OiES/0MyFP9DMhT/QzIT/2uFG/+W2yP/k9Yj/5TXI/+U
1yP/lNYj/5TWI/+V2SP/l94j/5vlJP+QzyL/Y3Qa/zgdEv84HBL/OyIS/zogEv88JBL/NRUR/01IFv+U1iP/ltoj/5XYI/+V2SP/
ldkj/5XZI/+V2SP/ldkj/5XZI/+V2SP/lNki/6fdTP+w703/aH4Z+jgUEv88JhJ+AAAAAAAAAAA8JhJ+OBQS/2h+Gfqw703/p91M
/5TZIv+V2SP/ldkj/5XZI/+V2SP/ldkj/5XZI/+T1iP/nOgk/2d8Gv8zERH/PCMS/zogEv86IBL/OiAS/zogEv86IBL/OiAS/zsi
Ev9XXBf/fKYe/5HRIv+e6yX/nOck/5rjJP+Z4iT/muIk/5vlJP+b5iT/l9wj/4rCIf9rghv/RDUU/zUVEf86IBL/OyES/zogEv88
IxL/NRcR/0Y5FP+MxyH/mN8k/5TXI/+V2SP/ldkj/5XZI/+V2SP/ldkj/5XZI/+V2SP/ldkj/5TZIv+n3Uz/sO9N/2h+Gfo4FBL/
PCYSfgAAAAAAAAAAPSYSfTgUEv9nfRn6r+9M/6fdTP+V2SL/ldkj/5XZI/+V2SP/ldkj/5XZI/+V2SP/k9Yj/5zoJP9nfBr/MxER
/zwjEv86IBL/OiAS/zshEv87IhL/OiAS/zogEv86IBL/NhgR/zohEv9LQhX/X2sZ/2+LHP95nx7/fKcf/3qiHv9zkxz/Znka/1JQ
Fv8+JxP/NRUR/zgbEv87IxL/OiAS/zohEv87IxL/NBQR/0g9Ff+KwyH/mOAk/5TXI/+V2SP/ldkj/5XZI/+V2SP/ldkj/5XZI/+V
2SP/ldkj/5XZI/+V2SL/p91M/6/uTP9nfRn6NxQS/zsnEnwAAAAAAAAAAD4nEXM4FBP/Y3UX+6zsSP+q3lH/ldkj/5XZI/+V2SP/
ldkj/5XZI/+V2SP/ldkj/5PWI/+c6CT/Z3wa/zMREf88IxL/OiAS/zshEv83GxH/NxkR/zsjEv87IRL/OiAS/zsiEv86HxL/NxkR
/zMTEf81FRH/OBsS/zkeEv84HBL/NhcR/zMSEf82FxH/OR4S/zsiEv87IRL/OiAS/zsjEv85HxL/NBQR/1NTF/+PzSL/mOAk/5TX
I/+V2SP/ldkj/5XZI/+V2SP/ldkj/5XZI/+V2SP/ldkj/5XZI/+V2SP/ldkj/6reUv+s60f/YnQW+zcUE/8+JxFzAAAAAAAAAAA7
JRJeOBYT/1hiFP2l5T//ruFZ/5fZJv+V2SL/ldkj/5XZI/+V2SP/ldkj/5XZI/+T1iP/nOgk/2d8Gv8zERH/PCMS/zsiEv81FxH/
VVcX/1BMFv8zEhH/OBsR/zsiEv87IhL/OiES/zsiEv88IxL/OyIS/zohEv86IBL/OiES/zsiEv88IxL/OyIS/zshEv87IhL/OyMS
/zkfEv80FBH/PSYT/2uDG/+X3CP/l90j/5TXI/+V2SP/ldkj/5XZI/+V2SP/ldkj/5XZI/+V2SP/ldkj/5XZI/+V2SP/ldki/5fZ
J/+u4Vn/peQ//1hhFP03FhP/PCYTXQAAAAAAAAAAOyQSODcaEv9JQhL/nNox/7DjW/+d2zT/k9gg/5XZJP+V2SP/ldkj/5XZI/+V
2SP/k9Yj/5zoJP9nfBr/MxER/zwjEv88IxL/MhAR/2uDG/+a5CT/aoIb/0Q0FP81FhH/NhcR/zkeEv87IRL/PCMS/zsjEv87IxL/
OyIS/zsiEv87IxL/PCMS/zsiEv86HxL/NxkR/zQUEf89JRL/W2MY/4e9If+b5ST/ldkj/5TYI/+V2SP/ldkj/5XZI/+V2SP/ldkj
/5XZI/+V2SP/ldkj/5XZI/+V2SP/ldkk/5PYIP+d2zT/sONb/5vaMf9JQBL/NxoS/zwlEjcAAAAAAAAAAD8qAAw5HhHnPCMS/4i8
Iv2w6FX/pt5I/5TYIP+V2ST/ldkj/5XZI/+V2SP/ldkj/5PWI/+c6CT/Z3wa/zMREf88IxL/PCMS/zMSEf9mehr/nekk/5jhJP+Q
ziL/cpEc/1JSFv8+KBP/NxsS/zMSEf80FBH/NRYR/zYXEf81FxH/NRUR/zMSEf81FxH/OyIS/0pBFf9mehr/h7wg/5njJP+Y3yT/
lNYj/5XZI/+V2SP/ldkj/5XZI/+V2SP/ldkj/5XZI/+V2SP/ldkj/5XZI/+V2SP/ldkj/5XZJP+U2CH/pt5I/7DoVf+HuyH9PCMS
/zkfEeUuLgALAAAAAFUAAAMAAAAAOyQSojgXE/5mfRf7qOo+/67gW/+a2y3/k9kh/5XZJP+V2SP/ldkj/5XZI/+T1iP/nOgk/2d7
Gv8zEhH/PSQS/z0kEv8zEhH/Z3sa/5zoJP+S0yP/ltsj/5vlJP+X3SP/i8Uh/3idHv9ofRr/XWcZ/1ZYF/9TUxb/VFYX/1phGP9j
dRr/cpId/4W4IP+U1yP/m+Qk/5jfJP+U1yP/lNcj/5XZI/+V2SP/ldkj/5XZI/+V2SP/ldkj/5XZI/+V2SP/ldkj/5XZI/+V2SP/
ldkj/5XZJP+T2SH/mtsu/67gXP+n6j7/ZnwX+zgXE/88JBOhAAAAAFUAAANVAAADAAAAADwlEkQ5HRP/QzQS/ZHOJv+u5FX/qd9O
/5XZI/+V2SL/ldkj/5XZI/+V2SP/lNcj/5niJP98pR7/NRYR/zgcEf84HBH/NRYR/3ylHv+Z4iT/lNcj/5XYI/+U1iP/ldgj/5fd
I/+a4yT/nOck/5niJP+X3SP/ltsj/5fcI/+Y4CT/m+Yk/5vlJP+Y3yT/ldoj/5TWI/+U2CP/ldkj/5XZI/+V2SP/ldkj/5XZI/+V
2SP/ldkj/5XZI/+V2SP/ldkj/5XZI/+V2SP/ldkj/5XZI/+V2SL/ldkj/6nfTv+u5VX/kc4l/0IzEv05HRP/OSYTQwAAAABVAAAD
AAAAAP8AAAF/AAACOyIRwTgXE/9idRf8o+k0/6/fXf+k3kP/k9gg/5XZI/+V2ST/ldkj/5XZI/+U2CP/l94j/2yHG/9DMRP/QzET
/2yHG/+X3iP/lNgj/5XZI/+V2SP/ldkj/5XZI/+V2CP/lNcj/5PWI/+U1yP/ldgj/5XZI/+V2CP/lNgj/5TWI/+U1iP/lNgj/5XZ
I/+V2SP/ldkj/5XZI/+V2SP/ldkj/5XZI/+V2SP/ldkj/5XZI/+V2SP/ldkj/5XZI/+V2SP/ldkj/5XZJP+V2SP/k9gg/6TeQ/+v
313/o+g0/2J0F/w4FxP/OiIRvwAAAAH/AAABAAAAAAAAAABVAAADAAAAADsfEjg7IRL7OR0S/HmkHP6o6j7/r99e/6TeQ/+V2SL/
lNkh/5XZI/+V2ST/ldkj/5XZI/+Z4ST/ktMj/5LTI/+Z4ST/ldkj/5XZI/+V2SP/ldkj/5XZI/+V2SP/ldkj/5XZI/+V2SP/ldkj
/5XZI/+V2SP/ldkj/5XZI/+V2SP/ldkj/5XZI/+V2SP/ldkj/5XZI/+V2SP/ldkj/5XZI/+V2SP/ldkj/5XZI/+V2SP/ldkj/5XZ
I/+V2SP/ldkk/5XZI/+U2SH/ldki/6TeQ/+v317/qOo+/3mjHP45HRL8OyAS+zwgEjcAAAAAfwAAAgAAAAAAAAAAAAAAAFUAAAMA
AAAAOiISfjwfFP8+KRP7grMd/6jqPv+v4F3/qd9N/5rbLf+U2SD/k9gg/5XZIv+V2SP/lNcj/5bbI/+W2yP/lNcj/5XZI/+V2SP/
ldkj/5XZI/+V2SP/ldkj/5XZI/+V2SP/ldkj/5XZI/+V2SP/ldkj/5XZI/+V2SP/ldkj/5XZI/+V2SP/ldkj/5XZI/+V2SP/ldkj
/5XZI/+V2SP/ldkj/5XZI/+V2SP/ldkj/5XZI/+V2SP/lNki/5PYIP+U2SD/mtst/6nfTv+v4F3/p+o+/4GzHf8+KhP7PB8U/zsi
En0AAAAAAAAAAwAAAAAAAAAAAAAAAAAAAAAAAAABVQAAAwAAAAE6IxKlPB4T/z4qE/t5pBv+o+g0/67kVf+u31z/pt5I/53cNP+X
2if/ldkj/5XZIv+U2CL/lNgi/5XZIv+V2SL/ldki/5XZIv+V2SL/ldki/5XZIv+V2SL/ldki/5XZIv+V2SL/ldki/5XZIv+V2SL/
ldki/5XZIv+V2SL/ldki/5XZIv+V2SL/ldki/5XZIv+V2SL/ldki/5XZIv+V2SL/ldki/5XZIv+V2SL/ldkj/5faJ/+d3DT/pt5I
/67fXP+u5FX/o+g0/3mjG/4+KRP7PB4T/zsiEqQAAAABVQAAAwAAAAEAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAEAAAABKgAABjsj
EqQ8HxP/OR0S/mJ0F/yRziX/qOo//7DnVf+w41v/ruFZ/6reUf+n3U3/p91M/6fdTP+n3Uz/p91M/6fdTP+n3Uz/p91M/6fdTP+n
3Uz/p91M/6fdTP+n3Uz/p91M/6fdTP+n3Uz/p91M/6fdTP+n3Uz/p91M/6fdTP+n3Uz/p91M/6fdTP+n3Uz/p91M/6fdTP+n3Uz/
p91M/6fdTP+n3Uz/p91N/6reUf+u4Vn/sONb/7DnVf+o6j7/kc8l/2J0Fvw5HRL+PB8T/zsjEqMqAAAGAAAAAQAAAAEAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAQAAAAAAAAAAPCQSfzsgEv04FhL/QzQT/mZ9F/uGuyH+m9kx/qXkP/+s7Ej/r+9M/6/v
TP+v70z/r+9M/6/vTP+v70z/r+9M/6/vTP+v70z/r+9M/6/vTP+v70z/r+9M/6/vTP+v70z/r+9M/6/vTP+v70z/r+9M/6/vTP+v
70z/r+9M/6/vTP+v70z/r+9M/6/vTP+v70z/r+9M/6/vTP+v70z/r+9M/6/vTP+s7Ej/peQ//5vZMf6GuyH+ZnwX+0MzE/44FhL/
OiAS/DokEn8AAAAAAAAAAAAAAAEAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAABfwAAAgAAAAA7IhE8PCQS
vTocE/84FhP/PCMS/0lBE/9YYRT9YnUX+2d9Gfpofhn6aH4Z+mh+Gfpofhn6aH4Z+mh+Gfpofhn6aH4Z+mh+Gfpofhn6aH4Z+mh+
Gfpofhn6aH4Z+mh+Gfpofhn6aH4Z+mh+Gfpofhn6aH4Z+mh+Gfpofhn6aH4Z+mh+Gfpofhn6aH4Z+mh+Gfpofhn6aH4Z+mh+Gfpn
fRn6YnUX+1hhFP1JQRP/PCMS/zgXE/85HBP/PSQSvDwiETsAAAAAfwAAAgAAAAEAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAACAAAAAAAAAAA9IxFHPCQTnzkfEeY4GhL/OBcT/zcUE/84FBL/OBQS/zgUEv84FBL/OBQS
/zgUEv84FBL/OBQS/zgUEv84FBL/OBQS/zgUEv84FBL/OBQS/zgUEv84FBL/OBQS/zgUEv84FBL/OBQS/zgUEv84FBL/OBQS/zgU
Ev84FBL/OBQS/zgUEv84FBL/OBQS/zgUEv84FBL/OBQS/zcUE/84FhP/OBoS/zkfEeY8JBOfPSQSRgAAAAAAAAAAAAAAAgAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAH8AAAIAAAAAAAAAAAAAAAA6JxMN
QCUSNz4lEl4+JxNzPSYSfTwmEn48JhJ+PCYSfjwmEn48JhJ+PCYSfjwmEn48JhJ+PCYSfjwmEn48JhJ+PCYSfjwmEn48JhJ+PCYS
fjwmEn48JhJ+PCYSfjwmEn48JhJ+PCYSfjwmEn48JhJ+PCYSfjwmEn48JhJ+PCYSfjwmEn48JhJ+PCYSfj0nEnw+JxNzPiUSXjwl
Ejc/KhUMAAAAAAAAAAAAAAAAfwAAAgAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAFUAAANVAAADAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAFUAAANVAAADAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAA==
'@
$iconWarningData = @'
AAABAAUAEBAAAAAAIAAoBAAAVgAAABgYAAAAACAAKAkAAH4EAAAgIAAAAAAgACgQAACmDQAAMDAAAAAAIAAoJAAAzh0AAEBAAAAA
ACAAKEAAAPZBAAAoAAAAEAAAACAAAAABACAAAAAAAAAEAADEDgAAxA4AAAAAAAAAAAAAfwAAAgAAAAAvAABGQ0E+mEZMTKpFSUyq
RklKq0RHSatER0mrRElKq0VJS6pGSUiqQz88mC8AAEYAAAAAfwAAAgAAAAA6LCh/Vo+q/13C8f9bxPr/W8L4/1vF/f9cy///XMz/
/1zG/v9bxPv/XM3//17D8/9Wj6r/OiwofwAAAAAwDgNFVpCt/1jY//5Iwv/8ScL//ErO//xIwv/8RaTX/EWg0fxIvvb8SMD9/D5b
avxGte/8Wdv//laPrP8wDgNFQD08nV3C9/5Jw//7S8D7/0zH//9EepT/Oycd/zogEv87JRn/PTYx/0BaZ/86HAz/SaXV/0nJ//td
wfX+QD08nUVLTqxbxPv/SMH//EzL//9BY3T/ORUG/0N2jf9Jr9v/RpW8/zsoH/84DAD/ORoJ/0mn2P9Jyf/8W8P6/0VLTaxGSkyr
W8L4/0rM//xGkrr/ORMA/0eZxP9O3P//QWJx/z04Nf8/UFT/PklO/z9SXP9Ktu7/Scb//FvD+v9GSkyrRkpMq1vC+P9K0f/8QV1s
/z9RWv9Mz///S8b7/0N3k/9EfZr/TdL//0zG//9MyP//S8L//0nD//xbxPv/RkpMq0ZKTKtbxPv/ScX//Eq38f9KuvT/S8H7/0zK
//8/TlX/P01U/0zJ/f9Lvvv/S8H//0vD//9Jw//8W8T7/0ZKTKtGSkyrW8T7/0nD//xLw///S8H//0u++/9MyP3/PT49/z0/Pv9M
yf//S8H7/0q69f9Kt/H/ScX//FvE+/9GSkyrRkpMq1vE+/9Jw//8S8L//0zI//9Mx///TdL//z1FSP89QUL/TMX7/0zP//8/UVr/
QV5s/0rR//xbwvj/RkpMq0ZKTKtbw/r/Scb//Eq27v8/Ulz/PklO/z9QVv86IRT/PkVJ/07c//9HmcT/ORMA/0aSuv9KzP/8W8L5
/0ZKTKtFS06sW8P6/0nJ//xJp9j/ORoJ/zgLAP87Lij/Qmp9/0SBnv9Ee5L/ORQF/0FjdP9My///SMH//FvE+/9FS02sQD08nV3B
9f5Jyf/7SaXV/zocDP9AWmf/PTUv/zwsIv87Jxz/OyYc/0R6lP9Mx///S8D7/0nD//tdwvf+QD08nTAOA0VWj6z/WNv//ka17/w+
W2r8SMD9/Ei+9vxFns78RaPU/EnC//xKzv/8ScL//EjC//xY2P/+Vo+t/zAOA0UAAAAAOiwqf1aPqv9dxPP/XM3//1vE+/9cxv7/
XMz//1zL//9cxv3/W8L4/1vE+v9dwvH/VpCq/zosKH8AAAAAfwAAAgAAAAAuAABHQz88mEZJSKpFSUuqRElKq0RHSatER0mrRElK
q0VJTKpGTEyqQ0E+mC4AAEcAAAAAfwAAAigAAAAYAAAAMAAAAAEAIAAAAAAAAAkAAMQOAADEDgAAAAAAAAAAAAAAAAAAAAAAAgAB
AgAAAAAALAAANDECAGgxCAB3MQgAdzEIAHcxCAB3MQgAdzEIAHcxCAB3MQgAdzEIAHcxCAB3MQgAdzEIAHcxAgBoLAAANAAAAAAA
AQIAAAAAAgAAAAAAAAACAAEBADgAACQ4IRe1SGBq+1eMo/9albL/WpSy/1qUs/9alLP/WpSz/1qUsv9alLL/WpSz/1qUs/9alLP/
WpOw/1qSrv9Xi6P/SGBq+zgiFrQ4AAAkAAEBAAAAAAIAAP8BMwAAIzw0Medgr9T/ZNb//1nR//1X0f/8V9H//FfR//xXz//8V8//
/FfQ//xX0P/8V8///FfP//xX0P/8WNf//Fjc//xZ0v/9ZNb//2Cv0/87NDHnNAAAIgAA/wEAAP8BNiEYuGCv2P9f2P/5R7z6/0i+
/P9Jvvz/SLz6/0i+/P9Jx///Ssn//0nE//9Jw///Ssj//0rH//9Jxv7/Q5G5/z9mef9HuvT/R736/1/X//lgr9n/NiEYuAAAAQAs
AAA0R19r/mTX//1HvPr/TMH//0zB//9Lv/3/TMf//0zE//9Hk7n/QWNz/z9JTv8+Rkv/QFlm/0WCov9Mxff/QFRe/zgHAP9JpNP/
TMj//0e6+P9k1//9R19r/i0AADMvBABsV4yn/1rS//xIvvv/TMH//0u//f9Myv//SKbU/z5DRP84DwD/OAsA/zkWBP85GAb/ORQA
/zkSAP89OTf/PTk2/zoaC/9IodD/TMj//0i8+f9a0v/8V4yn/y8EAGswCAB4WpSz/1fR//xIvvz/S7/9/0zJ//9Hn8r/OiMY/zgO
AP8+SU7/RYyt/0qy5/9KuOz/RH+b/zw1Mf85Gwz/OiAS/zofEP9IoM//TMj//0i8+f9X0f/8WpSz/zAIAHgxCAB3WpSz/1fR//xI
vfr/TMT+/0q47f88MCr/OBIA/0NzjP9MyP//Tc7//0aSuf9Fhqf/PDAp/zkTAP85FwX/ORcE/zkSAP9IodD/TMj//0i8+f9X0f/8
WpSz/zEIAHcxCAB3WpSz/1fR//xIvPj/Tcz//0JwiP84CwD/QWBw/0zN//9LxP//Sazg/zgRAP84EAD/QWFz/0FcaP9AXWz/QFln
/0Jtg/9Lvfb/S8L+/0i++/9X0f/8WpSz/zEIAHcxCAB3WpSz/1fR//xIvvz/S8H9/zsuJv85Fwf/SbDm/0vF/f9Lv/z/S8L6/0Jp
fv9Can//TM3//0zM//9MzP//TMz//0zM//9Lwv//S8H//0i+/P9X0f/8WpSz/zEIAHcxCAB3WpSz/1fR//xIvfv/TMX+/0Nyi/9D
dY7/TMf//0u//f9Lwv7/S8D4/0BaaP9AWmj/S771/0u/+v9Lvvv/S7/7/0u/+/9Lwf//S8H//0i+/P9X0f/8WpSz/zEIAHcxCAB3
WpSz/1fR//xIvvz/S8H//0zK//9Myv//S8D+/0vA/f9Mx///SKjb/zkXBP85FwT/SKjb/0zH//9LwP3/S8H//0u//P9Lv/z/S8H/
/0i+/P9X0f/8WpSz/zEIAHcxCAB3WpSz/1fR//xIvvz/S8H//0u//P9Lv/z/S8H//0vA/f9Mx///SKnb/zoiFP86IhT/SKnb/0zH
//9LwP3/S8D+/0zK//9Myv//S8H//0i+/P9X0f/8WpSz/zEIAHcxCAB3WpSz/1fR//xIvvz/S8H//0vB//9Lv/v/S7/7/0u++f9M
xPv/SKfY/zogEv86IBL/SKnb/0zH//9Lvvz/TMf//0N1jv9Dcov/TMX+/0i9+/9X0f/8WpSz/zEIAHcxCAB3WpSz/1fR//xIvvz/
S8H//0vC//9MzP//TMz//0zL//9N0v//SbPq/zohE/86IRP/SKrc/0vF//9LxP3/SbDm/zkXB/88Lif/S8H9/0i+/P9X0f/8WpSz
/zEIAHcxCAB3WpSz/1fR//xIvvv/S8L+/0u99v9CbYP/QFln/0BdbP9BXWn/QFxq/zogEv86HQ3/SKTV/0vG//9Mzf//QWBw/zgL
AP9DcIj/Tcz//0i8+P9X0f/8WpSz/zEIAHcxCAB3WpSz/1fR//xIvPn/TMj//0ih0P85EgD/ORcE/zkXBP85FAL/Oykf/zssJP88
Lif/S7/3/0zM//9Dcov/OBIA/zwwKv9KuO3/TMT+/0i9+v9X0f/8WpSz/zEIAHcwCAB4WpSz/1fR//xIvPn/TMj//0igz/86HxD/
OiAS/zkcDP88NTH/RYOh/0aWvv9Gkbf/RpGv/z5ITf84DgD/OiQY/0efyv9Myf//S7/9/0i+/P9X0f/8WpSz/zAIAHgvBABsV4yn
/1rS//xIvPn/TMj//0ih0P85Ggv/PTg2/z05N/85EgD/ORMA/zogEf86Hg7/OAsA/zgPAP8+QkP/SKbT/0zK//9Lv/3/TMH//0i+
+/9a0v/8V4yn/y8EAGwsAAA0R19r/mTX//1Huvj/TMj//0mk0/84BwD/QFRe/0zF9/9FgaH/QFll/z5FSP8+R0z/QWNz/0eTuP9M
xP//TMf//0u//f9Mwf//TMH//0e8+v9k1//9R19r/iwAADQAAP8BNSEYuWCw2f9g1//5R736/0e69P8/Znn/Q5C5/0nG/v9KyP//
Scj//0nD//9JxP//Ssn//0nH//9Ivvz/SLz6/0m+/P9Ivvz/R7z6/1/Y//lgr9n/NiEYuAAA/wEAAP8BMwAAIzw1MuhgsNT/ZNb/
/1nS//1Y3P/8WNj//FfQ//xXz//8V8///FfQ//xX0P/8V8///FfP//xX0f/8V9H//FfR//xZ0f/9ZNb//2Cw1P87NDLnMwAAIwAA
/wEAAAACAAEBADcAACU4IRe1SGBq+1eMo/9akq7/WpOw/1qUs/9alLP/WpSz/1qUsv9alLL/WpSz/1qUs/9alLP/WpSy/1qVsv9X
jKT/SGBq+zghF7U3AAAlAAEBAAAAAAIAAAAAAAAAAgABAgAAAAAAKwAANTACAGkxCAB3MQgAdzEIAHcxCAB3MQgAdzEIAHcxCAB3
MQgAdzEIAHcxCAB3MQgAdzEIAHcwAgBpKwAANQAAAAAAAQIAAAAAAgAAAAAoAAAAIAAAAEAAAAABACAAAAAAAAAQAADEDgAAxA4A
AAAAAAAAAAAAAAAAAAAAAAAAAAAAVQAAAwAAAQAAAQIAOgAAGjcAADwzAABGMwAARjMAAEYzAABGMwAARjMAAEYzAABGMwAARjMA
AEYzAABGMwAARjMAAEYzAABGMwAARjMAAEYzAABGNwAAPDoAABoAAQIAAAABAFUAAAMAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAEA
AQIAOg8AQTgRALA4LCTsPkNE/0JKTv9CSk7/QkpO/0JKTv9CSk7/QkpO/0JKTv9CSk7/QkpO/0JKTv9CSk7/QkpO/0JKTv9CSk7/
QkpO/0JKTv8+Q0T/OCwk7DcRALA6DwBBAAECAAAAAAEAAAAAAAAAAAAAAAFVAAADAAIDADkQAIk8Mi//UYym/2TB7P9p0P//adP/
/mnT//5p0//+adP//mnT//5p0//+adP//mnT//5p0//+adP//mnT//5p0//+adP//mnT//5p0f/+adH//mnQ//9kwOz/UYum/zwy
Lv85EACJAAIDAFUAAAMAAAABfwAAAgABAgA3EACJQUdL/2DD7vxs2v/8Wcj//k/B/v9NwP3/TcD9/03A/f9NwP3/TcD9/0y//P9M
vvr/TL75/0y++f9Mvvr/TL/7/03A/P9NwP3/TcD9/07K//9Oyv//T8H+/1nI//5s2v/8YMPu/EFHS/83EACJAAECAH8AAAIAAAEA
ORAEPjwzLf9gxPP7Z9D//ki8+v9Iv/7/SsH//0rB//9Lwf//S8H//0q//f9Kv/z/S8T//0vJ//9My///TMv//0vK//9Lxv//SsD+
/0q++/9Lw/7/RIap/0SGqf9Kw/7/SL/9/0i8+v9o0P/+YMTz+zwyLv85DAQ+AAABAAABAgA1EAK1UYyr/mzZ//xIvPr/S8H//0zB
//9Lwf//S8H//0vB//9Lv/z/TMj//0zL//9Kte3/R5rF/0WIq/9Fhqj/RpO7/0ms3/9MxP//TdL//0ii0P85FgP/ORYD/0ii0P9N
yP//Sr/9/0i8+v9s2f/8UYuq/jURArQAAQIAOgAAGjgrJO9kwfL/Wcj//ki//v9Mwf//S8H//0vB//9LwP7/S8H+/0zL//9Iocz/
QFhj/zstJf85HA3/ORcE/zkWBP85Ggn/OiYa/z5DRf9GkbP/R5bA/zkcDP85Gwv/R5bA/0zK//9Lv/z/SL/+/1nI//5kwfH/OCsk
7z0AABk2AAA9PkNF/2nQ//9Pwv7/SsH//0vB//9Lwf//S8D+/0vD/v9LxP3/Qml8/zoeD/85FQL/ORMA/zkYB/86IRP/OiMW/zka
Cv85FgT/ORUC/zkZCf88NjL/OiIV/zkZB/9HmMP/TMr//0u//P9Kwf//T8L+/2nQ//8+Q0X/NgAAPTMAAEZCSk7/adP//k3A/f9K
wf//S8H//0vB/v9Lwv3/S8P6/z9RWv85FAH/ORoI/zokGf9AXGj/RYyu/0ik0/9Ip9j/R5vF/0Fmdv87LCP/OiAS/zocDP86IhT/
ORkH/0eYw/9Myv//S7/8/0rB//9NwP3/adP//kJKTv8zAABGMwAARkJKTv9p0//+TcD9/0rB//9Lwf//S7/9/0zK//9BYXL/ORQA
/zkbC/89QUP/SKjU/0zL//9N0P//S8P//0zM//9FiKv/PDMt/zsrIf86IhX/OiQY/zolGf85Ggj/R5bA/0zK//9Lv/z/SsH//03A
/f9p0//+QkpO/zMAAEYzAABGQkpO/2nT//5NwP3/SsH//0u//P9Myv//RpO9/zkZCP85Ggn/PkVI/0vA9v9Mx///S8P7/0im1f88
NDD/PkBA/zw0L/84CQD/ORMA/zkUAf85FAH/ORQA/zkWA/9Ioc//TMj//0u//f9Kwf//TcD9/2nT//5CSk7/MwAARjMAAEZCSk7/
adP//k3A/f9Kwf//S8D+/0zG//8+R0v/ORYE/zsqIv9Jseb/TMf//0u79/9Mzv//Qm+I/zgJAP84DQD/QV1t/0R/lf9CboT/QnGJ
/0Nxiv9CbYP/RYqu/0vD/v9Lwf7/S8H//0rB//9NwP3/adP//kJKTv8zAABGMwAARkJKTv9p0//+TcD9/0q//f9Mx///SKLT/zog
Ev85FAD/Qm6F/0zO//9Lvfv/S8D+/0vG/v9Iqdj/PUJE/z1CQ/9JrN7/TdL//0zM//9Mzf//TM3//0zO//9Myv//S8H//0vB//9L
wf//SsH//03A/f9p0//+QkpO/zMAAEYzAABGQkpO/2nT//5NwP3/SsD9/0zG//9Iqtv/OiMX/zojFv9JrN7/S8b+/0vA/f9Lwf//
S8H+/0zH//9EgJ//RICf/0vG//9Lvvr/S777/0u++/9Lvvv/S777/0u//P9Lwf//S8H//0vB//9Kwf//TcD9/2nT//5CSk7/MwAA
RjMAAEZCSk7/adP//k3A/f9Kwf//S8D+/0vG//9IqNr/SKja/0vF//9LwP7/S8H//0u+/P9My///RYSl/zgRAP84EQD/RYSl/0zL
//9Lvvz/S8H//0vB//9Lwf//S8H//0vB//9Lwf//S8H//0rB//9NwP3/adP//kJKTv8zAABGMwAARkJKTv9p0//+TcD9/0rB//9L
wf//S8D+/0zG//9Mxv//S8D+/0vB//9Lwf//S777/0zN//9DboX/ORgG/zkYBv9DboX/TM3//0u++/9Lwf//S8H//0vB//9LwP3/
S8D9/0vB//9Lwf//SsH//03A/f9p0//+QkpO/zMAAEYzAABGQkpO/2nT//5NwP3/SsH//0vB//9Lwf//S8D9/0vA/f9Lwf//S8H/
/0vB//9Lvvv/TM3//0Nyiv85FwT/ORcE/0Nyiv9Mzf//S777/0vB//9Lwf//S8D+/0zG//9Mxv//S8D+/0vB//9Kwf//TcD9/2nT
//5CSk7/MwAARjMAAEZCSk7/adP//k3A/f9Kwf//S8H//0vB//9Lwf//S8H//0vB//9Lwf//S8H//0u++/9Mzf//Q3GJ/zkXBP85
FwT/Q3GJ/0zN//9Lvvv/S8H//0vA/v9Lxf//SKja/0io2v9Lxv//S8D+/0rB//9NwP3/adP//kJKTv8zAABGMwAARkJKTv9p0//+
TcD9/0rB//9Lwf//S8H//0vB//9Lv/z/S777/0u++/9Lvvv/S7v3/0zK+/9DcIj/ORcE/zkXBP9DcYn/TM3//0u++/9LwP3/S8b+
/0ms3v86Ixb/OiMX/0iq2/9Mxv//SsD9/03A/f9p0//+QkpO/zMAAEYzAABGQkpO/2nT//5NwP3/SsH//0vB//9Lwf//S8H//0zK
//9Mzv//TM3//0zN//9Myv//Tdn//0N1j/85FgP/ORcE/0Nxif9Mzf//S777/0u9+/9Mzv//Qm6F/zkUAP86IBL/SKLT/0zH//9K
v/3/TcD9/2nT//5CSk7/MwAARjMAAEZCSk7/adP//k3A/f9Kwf//S8H//0vB/v9Lw/7/RYqu/0Jtg/9DcYr/QnGJ/0JuhP9EfpT/
QV5t/zkcC/85FwX/Q3GJ/0zN//9Lu/f/TMf//0mx5v87KiL/ORYE/z5HS/9Mxv//S8D+/0rB//9NwP3/adP//kJKTv8zAABGMwAA
RkJKTv9p0//+TcD9/0rB//9Lv/3/TMj//0ihz/85FgP/ORQA/zkUAf85FAH/ORIA/zgOAP85EwD/OR0N/zgNAP9Cbob/TMr8/0vG
//9LwPb/PkRI/zkaCf85GQj/RpS9/0zK//9Lv/z/SsH//03A/f9p0//+QkpO/zMAAEYzAABGQkpO/2nT//5NwP3/SsH//0u//P9M
yv//R5bA/zkaCP86JRn/OiQY/zoiFf87KiD/PTk0/0JwiP8+REj/PTs6/0my5v9N0f//SKfU/z1BRP85Gwv/ORQA/0Fhc/9Myv//
S7/9/0vB//9Kwf//TcD9/2nT//5CSk7/MwAARjMAAEZCSk7/adP//k3A/f9Kwf//S7/8/0zK//9HmMP/ORkH/zoiFP86HAz/OiAS
/zwtJf9BZnb/SKHN/0ik1P9Ioc7/RpO2/0BcaP86JRn/ORoJ/zkUAf8/UVv/S8P6/0vC/f9Lwf7/S8H//0rB//9NwP3/adP//kJK
Tv8zAABGNgAAPT5DRf9p0P//T8L+/0rB//9Lv/z/TMr//0eYw/85GQf/OiIV/zw1Mf85GQr/ORUC/zkWBP85Ggn/OiQY/zoiFf85
Fwb/ORMA/zkVAv86Hg//Qmh7/0vE/f9Lw///S8D+/0vB//9Lwf//SsH//0/C/v9p0P//PkNF/zYAAD06AAAaOCsk8GTB8v9ZyP/+
SL/+/0u//P9Myv//R5bA/zkbC/85HAz/R5fB/0aRs/8+Q0T/OyUZ/zkaCP85FQP/ORYE/zocDf87LSX/QFhj/0efyv9My///S8H+
/0vA/v9Lwf//S8H//0zB//9Iv/7/Wcj//mTB8f83KyTvPQAAGQABAgA1EAK1UYyr/mzZ//xIvPr/Sr/9/03I//9IodD/ORYD/zkW
Av9IotD/TdL//0zE//9JrN7/RpK6/0WFp/9FiKv/R5rF/0q17f9Myv//TMj//0u//P9Lwf//S8H//0vB//9Mwf//S8H//0i8+v9s
2f/8UYyq/jURArQAAQIAAAABADwQBD88My7/YMTz+2fQ//5IvPr/SL/9/0rD/v9Ehqn/RIap/0vD/v9Kvvv/SsD+/0vG//9Lyv//
TMv//0vL//9Lyf//S8T//0q//P9Kv/3/SsH//0rB//9Kwf//SsH//0i//v9IvPr/Z9D//mDE8/s8My7/ORAEPgAAAQB/AAACAAEC
ADcQAIpBSEv/YMPv/GzZ//xZyP/+T8H+/07K//9Oyv//TcD9/03A/f9NwPz/Tb/7/02++v9Nvvn/Tb75/02++v9Nv/z/TcD9/03A
/f9NwP3/TcD9/03A/f9Pwf7/Wcj//mzZ//xgw+78QUdL/zcQAIkAAQIAfwAAAgAAAAFVAAADAAIDADkQAIo8My//UYyn/2TB7f9p
0P//adH//mnR//5p0//+adP//mnT//5p0//+adP//mnT//5p0//+adP//mnT//5p0//+adP//mnT//5p0//+adP//mnQ//9kwe3/
UYym/zwzL/85EACJAAIDAFUAAAMAAAABAAAAAAAAAAAAAAABAAECADkPAEI4EgCxOSwl7D5DRf9CSk7/QkpO/0JKTv9CSk7/QkpO
/0JKTv9CSk7/QkpO/0JKTv9CSk7/QkpO/0JKTv9CSk7/QkpO/0JKTv9CSk7/PkNF/zksJOw4EgCxOQ8AQgABAgAAAAABAAAAAAAA
AAAAAAAAAAAAAAAAAAB/AAACAAABAAABAgBCAAAbNgAAPTMAAEYzAABGMwAARjMAAEYzAABGMwAARjMAAEYzAABGMwAARjMAAEYz
AABGMwAARjMAAEYzAABGMwAARjMAAEY2AAA9OgAAGgABAgAAAAEAVQAAAwAAAAAAAAAAAAAAACgAAAAwAAAAYAAAAAEAIAAAAAAA
ACQAAMQOAADEDgAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAABVAAADAAAAAQAAAAAAAAAAAAACAAACAwAAAwQAAAME
AAADBAAAAwQAAAMEAAADBAAAAwQAAAMEAAADBAAAAwQAAAMEAAADBAAAAwQAAAMEAAADBAAAAwQAAAMEAAADBAAAAwQAAAMEAAAD
BAAAAwQAAAMEAAADBAAAAgMAAAACAAAAAAAAAAAAAAAAAVUAAAMAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAMAAAAAAAEBADkrITU7HAx8OhUCrjkUAMs4EwDVOBMA1jgTANY4EwDWOBMA1jgTANY4EwDWOBMA1jgTANY4EwDW
OBMA1jgTANY4EwDWOBMA1jgTANY4EwDWOBMA1jgTANY4EwDWOBMA1jgTANY4EwDWOBMA1jgTANU5FADLOhUErjscDHw6LCI0AAEB
AAAAAABVAAADAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAABAAAAAQAAAAA5KSA+PBsJuzoWBP89KB3/PUNF/0BW
Yv9CXWv/Ql1r/0Jda/9CXWv/Ql1r/0Jda/9CXWv/Ql1r/0Jda/9CXWv/Ql1r/0Jda/9CXWv/Ql1r/0Jda/9CXWv/Ql1r/0Jda/9C
XWv/Ql1r/0Jda/9CXWv/Ql1r/0Jda/9AVmL/PUNF/z0oHf86FgT/OhsJujkpID4AAAAAAAAAAQAAAAEAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAEAAAACAAABADkiF4U7FwT/PTQw/0J7lf5VteT7Zs3//G3W//1v2v/9cNr//XDa//1w2v/9cNr//XDa//1w2v/9cNr/
/XDa//1w2v/9cNr//XDa//1w2v/9cNr//XDa//1w2v/9cNr//XDa//1w2v/9cNr//XDa//1w2v/9cNr//W/a//1t1v/9Zs3//FW0
4/tCe5X+PTQw/zsYBP85IheEAAAAAAAAAAIAAAABAAAAAAAAAAAAAAAAAAAAAVUAAAMAAAEAOSATnz4bB/8+YHH9VsDz/HHZ//90
0///aMv//1/G/P9bxPv/WsT7/1rE+/9axPv/WsT7/1rE+/9axPv/WsT7/1rE+/9axPv/WsT7/1rE+/9axPv/WsT7/1rE+/9axPv/
WsT7/1rE+/9axPv/WsT7/1rE+/9aw/r/WsL4/1vD+v9fxvz/aMv//3TT//9x2f//VsDz/D5fcP0+Gwf/OiATngAAAQBVAAADAAAA
AAAAAAAAAAAAVQAAAwAAAAA5IhWEPhsI/0B0j/pi1P/+d9L//2HG+/9NwP7/SL/+/0fA//9IwP//SMD//0jA//9IwP//SMD//0jA
//9IwP//SMD//0jA//9IwP//SMD//0jA//9IwP//SMD//0jA//9IwP//SMD//0jA//9IwP//SMD//0i//v9Iwv//Scn//0jC//9H
v/7/SMD//03A/v9hxvv/eNL//2HU//5Ac4/6PhsI/zojFYMAAAAAVQAAAwAAAABVAAADAAAAADsqIjw7FwT/PWBx+2HU//52zvv/
U8L+/0fA//9Kwf//TMH//0zB//9Mwf//TMH//0zB//9Mwf//TMH//0zB//9Mwf//TMH//0vA/f9Lv/z/S7/7/0u//P9Lv/z/S7/8
/0u/+/9LwP3/S8H+/0zB//9Mwf//S8D+/0zG//9LuPL/R5jD/0u48v9Mxv//TMD+/0rB//9HwP//U8L+/3bO+/9h1P/+PmBy+zsX
BP88Kx47AAAAAFUAAAN/AAACAP//AToaCcA9NC//VsH2/HfS/f9Tw/7/R8D//0zB//9Lwf//S8H//0vB//9Lwf//S8H//0vB//9L
wf//S8H//0vA/v9Lv/z/S8D+/0vF//9My///TMz//0zL//9My///TMv//0zM//9MyP//S8L//0u//P9Lv/v/S8T+/0m06f89Ozv/
ORMA/z08O/9JtOn/TMT+/0vA/v9Mwf//R8D//1PD/v930v3/VsD1/D00L/86GgnAAAEBAH8AAAIAAAAAPC0jMzoWA/5Ce5n+cdn/
/2DG+/9HwP//TMH//0vB//9Lwf//S8H//0vB//9Lwf//S8H//0vB//9Lwf//S7/8/0vC//9My///S8b//0mt4v9Gj7X/Q3iU/0Jq
f/9CaHz/QnCI/0SDpP9Hnsv/S7z3/0zL//9Mxf//TMr9/0WGqP84EQD/Oycb/zgSAP9Fh6r/TMz//0u/+/9Lwf//TMH//0fA//9h
xvv/cdn//0J7mP46FgP+OC0jMgAAAAAAAAAAOhwOfj0oHf9Vtej7dNP+/03B/v9Kwf//S8H//0vB//9Lwf//S8H//0vB//9Lwf//
S8H//0vA/v9Lv/3/TMv//0u89P9Eg6D/PkhL/zomG/85GAf/ORUC/zkWA/85FgP/ORUC/zkVA/86Hg//PDQv/0Fkdv9IodD/TdX/
/0aIrP85FAH/OyUa/zkVAv9Fhaf/TMz//0u++/9Lwf//S8H//0rB//9Nwf7/dNP+/1W15/s9KB3/ORwMfAAAAAAAAAEAORUCsD5D
Rv9mzf/8aMv+/0jA//9Mwf//S8H//0vB//9Lwf//S8H//0vB//9Lwf//S7/9/0vD//9MyP//RYqs/zw2Mv85FgP/ORgH/zogEv86
JBj/OiUZ/zojFv86IhX/OiQX/zslGf86IhX/OhwN/zkVAv86HQ3/QWd3/0N1kP85FgX/OiQZ/zkUAf9Fhaf/TMz//0u++/9Lwf//
S8H//0zB//9IwP//aMv+/2bN//w9Q0b/OhUErgAAAQAAAgMAOBQAzEBXY/9t1v/9X8b8/0fA//9Mwf//S8H//0vB//9Lwf//S8H/
/0vB//9Lv/3/TMX//0u+9f9AW2f/ORcE/zkbCv86JBj/OiMW/zkaCv85FQL/ORcF/zodDv86HxD/ORsK/zkUAP85FAH/OhwM/zoj
Fv86HxH/ORcG/zohFP86IBL/OiMW/zkUAf9Fhaf/TMz//0u++/9Lwf//S8H//0zB//9HwP//X8b8/23W//1AVmL/OBQAywACAwAA
AwQAOBMA1UJda/9v2v/9W8T7/0jA//9Mwf//S8H//0vB//9Lwf//S8H//0u//v9Lxf//Srnu/z5DRv85EwD/OiIW/zokGP85GQj/
ORoJ/z09O/9Ca33/RYuv/0eaxf9Hncr/RpO7/0SAn/9BX2//PDQv/zogE/86IBP/OiIV/zogEf86IBL/OiMW/zkUAf9Fhaf/TMz/
/0u++/9Lwf//S8H//0zB//9IwP//W8T7/2/a//1CXWv/OBMA1QADBAAAAwQAOBMA1kJda/9v2v/9W8T7/0jA//9Mwf//S8H//0vB
//9Lwf//S8D+/0vC/f9LwPb/PkVK/zkUAf86JBj/OiEU/zkWBP89P0H/RpO3/0vC+/9MzP//TMn//0zK//9MyP//TM3//0q79v9E
fpv/QVxp/zsnHP86HxD/OiAT/zogEv86IBL/OiMW/zkUAf9Fhaf/TMz//0u++/9Lwf//S8H//0zB//9IwP//W8T7/2/a//1CXWv/
OBMA1gADBAAAAwQAOBMA1kJda/9v2v/9W8T7/0jA//9Mwf//S8H//0vB//9Lwf//S7/9/0zK//9AYXP/ORQA/zokGP86IBL/ORkH
/0Jpff9Lw/r/TMr//0vB//9Lvvv/S8b//0q69f9KvPX/S8L9/z07Ov84DgD/ORkH/zofEf86IBL/OiAS/zogEv86IBL/OiMW/zkV
Av9Fhaf/TMz//0u++/9Lwf//S8H//0zB//9IwP//W8T7/2/a//1CXWv/OBMA1gADBAAAAwQAOBMA1kJda/9v2v/9W8T7/0jA//9M
wf//S8H//0vB//9Lv/z/TMr//0aUvf85GQj/OiIV/zoiFP85GQf/Q3iU/0zN//9Lwf//S7/8/0u//f9MyP//RYSl/zsuKP88NTH/
Qm2F/zoiFP86IRT/OiQY/zoiFf86IhT/OiIV/zoiFP86IhX/OiQY/zgRAP9Fh6r/TMz//0u/+/9Lwf//S8H//0zB//9IwP//W8T7
/2/a//1CXWv/OBMA1gADBAAAAwQAOBMA1kJda/9v2v/9W8T7/0jA//9Mwf//S8H//0vB//9Lwf7/S8L7/z1AQf85GQj/OiQY/zkW
A/9BZHb/TM3//0u/+/9LwP7/S8D9/0zG//9Jqt3/OiAS/zkaCf85GQj/OiQX/z5FSP86Ggr/ORgG/zkYB/85GAb/ORgG/zkYB/85
GQf/ORYD/z07Ov9JtOn/S8T+/0vA/v9Lwf//S8H//0zB//9IwP//W8T7/2/a//1CXWv/OBMA1gADBAAAAwQAOBMA1kJda/9v2v/9
W8T7/0jA//9Mwf//S8H//0u//P9Myv//RpO8/zkZCP86Ixb/OhsK/zw3NP9Lvvb/S8P9/0vA/v9Lwf//S7/8/0zJ//9Hmsf/ORcF
/zolGf86JBj/ORoJ/0eZxf9Ipc3/RpW//0eYw/9HmMP/R5jD/0eYw/9HmMP/R5jD/0q48v9Mxf//S8D+/0vB//9Lwf//S8H//0zB
//9IwP//W8T7/2/a//1CXWv/OBMA1gADBAAAAwQAOBMA1kJda/9v2v/9W8T7/0jA//9Mwf//S8H//0u//P9Myf//QFlm/zkXBP86
JRn/ORgG/0SEpv9MzP//S778/0vB//9Lwf//S8H//0vC/v9Lvvb/PkRG/zgPAP84DwD/PkNG/0q/9v9Myv//TMr//0zK//9Myv//
TMr//0zK//9Myv//TMr//0vD//9LwP7/S8H//0vB//9Lwf//S8H//0zB//9IwP//W8T7/2/a//1CXWv/OBMA1gADBAAAAwQAOBMA
1kJda/9v2v/9W8T7/0jA//9Mwf//S8H//0vB//9Lwv//PTcz/zkcDP86HxD/Oywj/0q48f9Lw/7/S8D+/0vB//9Lwf//S8H//0vA
/v9LxP//S736/0SEpf9EhKX/S776/0vE//9Lvvz/S7/8/0u//P9Lv/z/S7/8/0u//P9Lv/z/S7/8/0vA/v9Lwf//S8H//0vB//9L
wf//S8H//0zB//9IwP//W8T7/2/a//1CXWv/OBMA1gADBAAAAwQAOBMA1kJda/9v2v/9W8T7/0jA//9Mwf//S8H//0u//f9MyP//
Qm2D/zgTAP84EwD/Qm6F/0zJ//9Lv/3/S8H//0vB//9Lwf//S8H//0vA/v9Lxv//SKTU/0BebP9AXmz/SKTU/0vG//9LwP7/S8H/
/0vB//9Lwf//S8H//0vB//9Lwf//S8H//0vB//9Lwf//S8H//0vB//9Lwf//S8H//0zB//9IwP//W8T7/2/a//1CXWv/OBMA1gAD
BAAAAwQAOBMA1kJda/9v2v/9W8T7/0jA//9Mwf//S8H//0vB/v9Lwv//S8P//0aRuf9Gkbn/S8L//0vB/v9Lwf7/S8H//0vB//9L
wf//S8D+/0vE//9Jter/PC0l/zgRAP84EQD/PC0l/0m16v9LxP//S8D+/0vB//9Lwf//S8H//0vB//9Lwf//S8H//0vB//9Lwf//
S8H//0vB//9Lwf//S8H//0zB//9IwP//W8T7/2/a//1CXWv/OBMA1gADBAAAAwQAOBMA1kJda/9v2v/9W8T7/0jA//9Mwf//S8H/
/0vB//9Lwf//S8H//0zK//9Myv//S8H//0vB//9Lwf//S8H//0vB//9Lwf//S7/8/0zK//9HmMP/ORgF/zokGP86JBj/ORgF/0eY
w/9Myv//S7/8/0vB//9Lwf//S8H//0vB//9Lwf//S8H//0vB//9Lwf//S8H//0vB//9Lwf//S8H//0zB//9IwP//W8T7/2/a//1C
XWv/OBMA1gADBAAAAwQAOBMA1kJda/9v2v/9W8T7/0jA//9Mwf//S8H//0vB//9Lwf//S8H//0u//P9Lv/z/S8H//0vB//9Lwf//
S8H//0vB//9Lwf//S7/8/0zK//9HmMP/ORgH/zoiFf86IhX/ORgH/0eYw/9Myv//S7/8/0vB//9Lwf//S8H//0vB//9Lwf//S8H/
/0vB//9Lwf//S8H//0vB//9Lwf//S8H//0zB//9IwP//W8T7/2/a//1CXWv/OBMA1gADBAAAAwQAOBMA1kJda/9v2v/9W8T7/0jA
//9Mwf//S8H//0vB//9Lwf//S8H//0vB//9Lwf//S8H//0vB//9Lwf//S8H//0vB//9Lwf//S7/8/0zK//9HmMP/ORgG/zoiFf86
IhX/ORgG/0eYw/9Myv//S7/8/0vB//9Lwf//S8H//0vB//9Lwf//S8H//0u//P9Lv/z/S8H//0vB//9Lwf//S8H//0zB//9IwP//
W8T7/2/a//1CXWv/OBMA1gADBAAAAwQAOBMA1kJda/9v2v/9W8T7/0jA//9Mwf//S8H//0vB//9Lwf//S8H//0vB//9Lwf//S8H/
/0vB//9Lwf//S8H//0vB//9Lwf//S7/8/0zK//9HmMP/ORgG/zoiFf86IhX/ORgG/0eYw/9Myv//S7/8/0vB//9Lwf//S8H//0vB
//9Lwf//S8H//0zK//9Myv//S8H//0vB//9Lwf//S8H//0zB//9IwP//W8T7/2/a//1CXWv/OBMA1gADBAAAAwQAOBMA1kJda/9v
2v/9W8T7/0jA//9Mwf//S8H//0vB//9Lwf//S8H//0vB//9Lwf//S8H//0vB//9Lwf//S8H//0vB//9Lwf//S7/8/0zK//9HmMP/
ORgG/zoiFf86IhX/ORgG/0eYw/9Myv//S7/8/0vB//9Lwf//S8H//0vB/v9Lwf7/S8L//0aRuf9Gkbn/S8P//0vC//9Lwf7/S8H/
/0zB//9IwP//W8T7/2/a//1CXWv/OBMA1gADBAAAAwQAOBMA1kJda/9v2v/9W8T7/0jA//9Mwf//S8H//0vB//9Lwf//S8H//0vB
//9Lwf//S8H//0vB//9Lwf//S8H//0vB//9Lwf//S7/8/0zK//9HmMP/ORgG/zoiFf86IhX/ORgG/0eYw/9Myv//S7/8/0vB//9L
wf//S8H//0u//f9Myf//Qm6F/zgTAP84EwD/Qm2D/0zI//9Lv/3/S8H//0zB//9IwP//W8T7/2/a//1CXWv/OBMA1gADBAAAAwQA
OBMA1kJda/9v2v/9W8T7/0jA//9Mwf//S8H//0vB//9Lwf//S8H//0vB//9LwP7/S7/8/0u//P9Lv/z/S7/8/0u//P9Lv/z/S735
/0zI/f9HmML/ORgG/zoiFf86IhX/ORgG/0eYw/9Myv//S7/8/0vB//9Lwf//S8D+/0vD/v9KuPH/PCwj/zofEP85HAz/PTc0/0vD
//9Lwf//S8H//0zB//9IwP//W8T7/2/a//1CXWv/OBMA1gADBAAAAwQAOBMA1kJda/9v2v/9W8T7/0jA//9Mwf//S8H//0vB//9L
wf//S8H//0vA/v9Lw///TMr//0zK//9Myv//TMr//0zK//9Myv//TMj//03S//9HmcT/ORgG/zoiFf86IhX/ORgG/0eYw/9Myv//
S7/8/0vB//9Lwf//S778/0zM//9EhKX/ORgF/zolGf85FgT/QFpm/0zJ//9Lv/z/S8H//0zB//9IwP//W8T7/2/a//1CXWv/OBMA
1gADBAAAAwQAOBMA1kJda/9v2v/9W8T7/0jA//9Mwf//S8H//0vB//9Lwf//S8D+/0zF//9KuPL/R5jD/0eYw/9HmMP/R5jD/0eY
w/9HmMP/RpW//0imzf9HlsD/ORkI/zoiFP86IhX/ORgG/0eYw/9Myv//S7/8/0vB//9LwP7/S8P9/0u99v88NjP/OhsK/zojFv85
GQj/RpS9/0zK//9Lv/z/S8H//0zB//9IwP//W8T7/2/a//1CXWv/OBMA1gADBAAAAwQAOBMA1kJda/9v2v/9W8T7/0jA//9Mwf//
S8H//0vB//9LwP7/S8T+/0m06f89Ozr/ORYD/zkZB/85GAf/ORgG/zkYBv85GAf/ORcF/zodDv89OTf/OiIU/zogEv86IhX/ORgH
/0eYwv9Myv//S7/8/0vA/v9Lv/v/TMz//0Fjdv85FgP/OiQY/zkZB/89QUL/S8P7/0vB/v9Lwf//S8H//0zB//9IwP//W8T7/2/a
//1CXWv/OBMA1gADBAAAAwQAOBMA1kJda/9v2v/9W8T7/0jA//9Mwf//S8H//0vB//9Lv/v/TMz//0WHqv84EQD/OiQY/zoiFf86
IhT/OiIV/zoiFP86IhX/OiQX/zokF/85GAb/ORsK/zojFv86Ixf/ORcF/0ebyP9Myf//S735/0vB/v9Mzv//Q3eT/zkZB/86IhT/
OiIV/zkZB/9GlL7/TMr//0u//P9Lwf//S8H//0zB//9IwP//W8T7/2/a//1CXWv/OBMA1gADBAAAAwQAOBMA1kJda/9v2v/9W8T7
/0jA//9Mwf//S8H//0vB//9Lvvv/TMz//0WFp/85FQL/OiMW/zogEv86IBL/OiAS/zogEv86HxH/ORgH/zgNAP89Pz//PUNG/zgQ
AP84DwD/PkNF/0q78v9Lwv7/TMr//0vD+v9Can7/ORkI/zogEv86JBj/ORMA/0Fhc/9Myv//S7/9/0vB//9Lwf//S8H//0zB//9I
wP//W8T7/2/a//1CXWv/OBMA1gADBAAAAwQAOBMA1kJda/9v2v/9W8T7/0jA//9Mwf//S8H//0vB//9Lvvv/TMz//0WFp/85FAH/
OiMW/zogEv86IBL/OiAT/zoeEP87KB3/QV1r/0R9mv9Lvvr/S8T//0SBoP9EgqL/S8L//03P//9LwPr/RpO4/z1AQf85FgP/OiEU
/zokGP85FAH/PkZL/0vA9/9Lwv3/S8D+/0vB//9Lwf//S8H//0zB//9IwP//W8T7/2/a//1CXWv/OBMA1gADBAAAAwQAOBMA1UJd
a/9v2v/9W8T7/0jA//9Mwf//S8H//0vB//9Lvvv/TMz//0WFp/85FAH/OiMW/zogEv86IBL/OiIV/zogE/86IBP/PDUw/0Fgcf9E
gaD/Rpa//0iq3f9Ip9j/RY6z/0Jqff89PTz/ORoJ/zkZCP86JBj/OiIW/zkTAP8+Q0f/Srru/0vF//9Lv/7/S8H//0vB//9Lwf//
S8H//0zB//9IwP//W8T7/2/a//1CXWv/OBMA1QADBAAAAgMAOBQAzEBXY/9t1v/9X8b8/0fA//9Mwf//S8H//0vB//9Lvvv/TMz/
/0WFp/85FAH/OiMW/zogEv86IRP/ORcF/zogEf86Ixb/OhwM/zkUAf85FAH/ORoK/zodDf85Gwv/ORcE/zkVAv85Ggr/OiMW/zok
GP85Gwv/ORcE/0BaZv9LvvX/TMX//0u//f9Lwf//S8H//0vB//9Lwf//S8H//0zB//9HwP//X8b8/23W//1AVmL/OBQAywACAwAA
AAIAORUCsD5ER/9mzf/8aMv+/0jA//9Mwf//S8H//0vB//9Lvvv/TMz//0WFp/85FAH/OiQZ/zkWBf9DdY//Qml5/zkdDf85FQL/
OhwN/zoiFv87JRn/OiMX/zoiFf86Ixb/OiUZ/zokGP86IBL/ORgH/zkWBP88NDD/RYmr/0zI//9Lw///S7/9/0vB//9Lwf//S8H/
/0vB//9Lwf//S8H//0zB//9IwP//aMv+/2bN//w9Q0b/OhUErwAAAQAAAAAAOhwOfj0oHf9Wten7dNP+/03A/v9Kwf//S8H//0vB
//9Lvvv/TMz//0WFp/85FQL/OyUa/zkUAf9Fiaz/TdX//0igz/9BY3T/PDMu/zodDv85FQL/ORUD/zkWBP85FgP/ORUB/zkYB/87
Jhr/PkdL/0WCn/9LvPP/TMv//0vA/f9LwP7/S8H//0vB//9Lwf//S8H//0vB//9Lwf//S8H//0rB//9Nwf7/dNP+/1W15/s9KB3/
OxwMfQAAAAAAAAAAPC0jMzoWA/5DfJr+cdn//2DG+/9HwP//TMH//0vB//9Lv/v/TMz//0WHqv84EQD/Oycb/zgRAP9Fhqj/TMr9
/0zF//9My///S7v2/0edyf9EgqL/Qm+H/0Fmev9Can7/Q3eT/0aPtf9JreL/S8X//0zL//9Lw///S7/8/0vB//9Lwf//S8H//0vB
//9Lwf//S8H//0vB//9Lwf//TMH//0fA//9gxvv/cdn//0J7mf46FgP+PS0jMgAAAAB/AAACAP//AToZCcE9NTD/VsH2/HfS/f9T
w/7/R8D//0zB//9LwP7/TMT+/0m06f89Ozv/ORMA/z07O/9JtOn/S8T+/0u/+/9Lv/z/S8P//0zI//9MzP//TMv//0zL//9My///
TMz//0zL//9Lxf//S8D+/0u//P9LwP7/S8H//0vB//9Lwf//S8H//0vB//9Lwf//S8H//0vB//9Mwf//R8D//1PD/v930v3/VsD2
/D00L/86GQnBAP//AX8AAAJVAAADAAAAADsqHTw7FwT/PmFz+2HU//52zvv/U8P+/0fA//9Kwf//TMD+/0zG//9LuPL/R5jD/0u4
8v9Mxv//S8D+/0zB//9Mwf//TMH+/0vA/f9Lv/v/S7/8/0u//P9Lv/z/S7/7/0u//P9LwP3/TMH//0zB//9Mwf//TMH//0zB//9M
wf//TMH//0zB//9Mwf//TMH//0rB//9HwP//U8P+/3bO+/9h1P/+PmBy+zsXBP87KiI8AAAAAFUAAAMAAAAAVQAAAwAAAAA5IhWE
PhsI/0B0kPpi1P/+d9L//2HG+/9NwP7/R8D//0e//v9Iwv//Scn//0jC//9Iv/7/SMD//0jA//9IwP//SMD//0jA//9IwP//SMD/
/0jA//9IwP//SMD//0jA//9IwP//SMD//0jA//9IwP//SMD//0jA//9IwP//SMD//0jA//9HwP//SL/+/03B/v9hxvv/d9L//2LU
//5AdI/6PhsI/zkiFYQAAAAAVQAAAwAAAAAAAAAAAAAAAVUAAAMAAAEAOSEToD4bCP8+YHL9VsH0/HHZ//900///aMv//1/G/P9b
w/r/W8L4/1vD+v9bxPv/W8T7/1vE+/9bxPv/W8T7/1vE+/9bxPv/W8T7/1vE+/9bxPv/W8T7/1vE+/9bxPv/W8T7/1vE+/9bxPv/
W8T7/1vE+/9bxPv/W8T7/1vE+/9fxvz/aMv//3TT//9x2f//VsHz/D1gcf0+Gwf/OSATnwAAAQBVAAADAAAAAQAAAAAAAAAAAAAA
AAAAAAEAAAACAAABADoiFoY7FwT/PTUx/0J7lv5VteT7Zs3//G3W//1v2v/9b9r//W/a//1v2v/9b9r//W/a//1v2v/9b9r//W/a
//1v2v/9b9r//W/a//1v2v/9b9r//W/a//1v2v/9b9r//W/a//1v2v/9b9r//W/a//1v2v/9b9r//W/a//1t1v/9Zs3//FW15PtC
e5b+PTUx/zsXBP87IheFAAABAAAAAAIAAAABAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAABAAAAAQAAAAA7Jx9AOxsJvDoWBP89KB3/
PURG/0BXY/9CXWv/Ql1r/0Jda/9CXWv/Ql1r/0Jda/9CXWv/Ql1r/0Jda/9CXWv/Ql1r/0Jda/9CXWv/Ql1r/0Jda/9CXWv/Ql1r
/0Jda/9CXWv/Ql1r/0Jda/9CXWv/Ql1r/0Jda/9AV2P/PURG/z0oHf86FgT/PBsJuzgoID8AAAAAAAAAAQAAAAEAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAMAAAAAAAEBADkrITU7HAx9OhUCrzkSAMw4EwDWOBMA1jgTANY4EwDWOBMA1jgTANY4
EwDWOBMA1jgTANY4EwDWOBMA1jgTANY4EwDWOBMA1jgTANY4EwDWOBMA1jgTANY4EwDWOBMA1jgTANY4EwDWOBMA1jgTANU4EgDL
OhUCrjscDH05KyE1AAEBAAAAAAAAAAADAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAABVAAADAAAA
AQAAAAAAAAAAAAACAAACAwAAAwQAAAMEAAADBAAAAwQAAAMEAAADBAAAAwQAAAMEAAADBAAAAwQAAAMEAAADBAAAAwQAAAMEAAAD
BAAAAwQAAAMEAAADBAAAAwQAAAMEAAADBAAAAwQAAAMEAAADBAAAAgMAAAACAAAAAAAAAAAAAAAAAVUAAAMAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAoAAAAQAAAAIAAAAABACAAAAAAAABAAADEDgAAxA4AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAFUAAANVAAADAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAFUAAANVAAADAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAfwAAAgAAAAEAAAAAAAAAAD8qFQw9JRw2OSYbXTklGnM7Jxp8
OiYafjomGn46Jhp+OiYafjomGn46Jhp+OiYafjomGn46Jhp+OiYafjomGn46Jhp+OiYafjomGn46Jhp+OiYafjomGn46Jhp+OiYa
fjomGn46Jhp+OiYafjomGn46Jhp+OiYafjomGn46Jhp+OiYafjomGn46Jhp+OycafDklGnM5JhtdPSUcNkUuFwsAAAAAAAAAAAAA
AAF/AAACAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAgAAAAAA
AAAAOiQZRjsjGJ45HxDlOhsK/zwYBf89FgL/PhYA/z4WAP8+FgD/PhYA/z4WAP8+FgD/PhYA/z4WAP8+FgD/PhYA/z4WAP8+FgD/
PhYA/z4WAP8+FgD/PhYA/z4WAP8+FgD/PhYA/z4WAP8+FgD/PhYA/z4WAP8+FgD/PhYA/z4WAP8+FgD/PhYA/z4WAP8+FgD/PhYA
/z4WAP89FgL/PBgF/zobCv85HxDlOyMYnjskGUUAAAAAAAAAAAAAAAIAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAABfwAAAgAAAAA4IhU7PCMXuzsdDf89GAX/OyIV/zs8O/88WGb9QGl++0FxifpCcor6QnKK+kJyivpC
cor6QnKK+kJyivpCcor6QnKK+kJyivpCcor6QnKK+kJyivpCcor6QnKK+kJyivpCcor6QnKK+kJyivpCcor6QnKK+kJyivpCcor6
QnKK+kJyivpCcor6QnKK+kJyivpCcor6QnKK+kJyivpBcYn6QGl++zxYZf07Ozr/OyIV/z0YBf87HQ3/PCMXujkeEToAAAAAfwAA
AgAAAAEAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAABAAAAAAAAAAA6IhZ+OiAS/DwYBf87MSv+QG+J+0mm
1f5Ww/r+Ys7//2nW//9t2f//btr//27a//9u2v//btr//27a//9u2v//btr//27a//9u2v//btr//27a//9u2v//btr//27a//9u
2v//btr//27a//9u2v//btr//27a//9u2v//btr//27a//9u2v//btr//27a//9u2v//btr//27a//9u2v//bdn//2nW//9izv//
VsP6/kml1f5Ab4n7OzAr/jwYBf86IBL7OyIWfQAAAAAAAAAAAAAAAQAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAABAAAA
ASoAAAY7IhWjPh8O/zoeD/4+aX38TLjs/2HT//901P//edH//3fP/f9xzPv/bcr7/2vJ+/9ryfv/a8n7/2vJ+/9ryfv/a8n7/2vJ
+/9ryfv/a8n7/2vJ+/9ryfv/a8n7/2vJ+/9ryfv/a8n7/2vJ+/9ryfv/a8n7/2vJ+/9ryfv/a8n7/2vJ+/9ryfv/a8n7/2vJ+/9r
yfv/a8n7/2vJ+/9ryfv/a8n7/23K+/9xzPv/d8/9/3nR//901P//YdP//0y37P8+aHz8Oh0O/j4fD/87IhaiKgAABgAAAAIAAAAB
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAABVQAAAwAAAAE5IhWkPh4N/zooHvtDkrn+WtD//3TR//95zvv/acr9/1nF/v9Owv//S8H/
/0rB//9Kwf//SsH//0rB//9Kwf//SsH//0rB//9Kwf//SsH//0rB//9Kwf//SsH//0rB//9Kwf//SsH//0rB//9Kwf//SsH//0rB
//9Kwf//SsH//0rB//9Kwf//SsH//0rB//9Kwf//SsH//0rB//9KwP//SsD+/0rA/v9Kwf//S8H//07C//9Zxf7/acr9/3nO+/90
0f//WtD//0ORuP46KB37Ph4O/zkiFaQAAAAAVQAAAwAAAAEAAAAAAAAAAAAAAAAAAAAAAAAAAwAAAAA5IhR9Ph8P/zooHvtGn83/
YdP//3rP+/9uzP7/U8T//0nA//9IwP//SsH//0vB//9Lwf//S8H//0vB//9Lwf//S8H//0vB//9Lwf//S8H//0vB//9Lwf//S8H/
/0vB//9Lwf//S8H//0vB//9Lwf//S8H//0vB//9Lwf//S8H//0vB//9Lwf//S8H//0vB//9Lwf//S8H//0vB//9Lwf//S7/9/0vD
//9Lw///S7/9/0vB//9Kwf//SMD//0nA//9TxP//bsz+/3rP+/9h0///Rp/M/zonHfs+Hw//OSIUfQAAAAAAAAADAAAAAAAAAAAA
AAAAfwAAAgAAAAA8IBI3OyES+zoeDvxEkbv+YdP//3vO+v9lyv//S8H//0nA//9Lwf//TMH//0vB//9Lwf//S8H//0vB//9Lwf//
S8H//0vB//9Lwf//S8H//0vB//9Lwf//S8H//0vB//9Lwf//S8H//0vB//9Lwf//S8H//0vB//9Lwf//S8H//0vB//9Lwf//S8H/
/0vB//9Lwf//S8H//0vB//9Lwf//S8H//0zI//9KvPf/Srz3/0zI//9Lwf//S8H//0zB//9Lwf//ScD//0vB//9myv//e877/2DU
//9Ekbr+Oh4O/DsgEvs4IRI2AAAAAH8AAAIAAAAAAAAAAP8AAAEAAAABOSIWvz0YBP8/aH38WdD//3rO+/9lyv//ScD//0vB//9M
wf//S8H//0vB//9Lwf//S8H//0vB//9Lwf//S8H//0vB//9Lwf//S8H//0vB//9Lwf//S8H//0vB//9Lwf7/S8D9/0u/+/9Lvvv/
S8D9/0vB/v9Lwf7/S8D+/0u//P9Lvvv/S7/8/0vA/v9Lwf//S8H//0vB//9Lwf//S8H+/0vF//9Depb/Oy8o/zsvKP9Depb/S8X/
/0vB/v9Lwf//S8H//0zB//9Lwf//ScD//2XK//96z/v/WdD//z5ofvw8GAT/OSIWvgAAAAH/AAABAAAAAFUAAAMAAAAAOCEaRDsd
Df87MSv9Tbjw/3TR/v9uzP3/SsH//0rB//9Lwf//S8H//0vB//9Lwf//S8H//0vB//9Lwf//S8H//0vB//9Lwf//S8H//0vB//9L
wf//S8H//0vA/f9Lv/z/S8L//0zG//9MzP//TMz//0zH//9LxP//S8T//0vF//9Myf//TM3//0zK//9Lxf//S8D+/0u//P9LwP7/
S7/8/0zJ//9GlL3/ORcF/zkcDP85HAz/ORcF/0aUvf9Myf//S7/8/0vB//9Lwf//S8H//0rB//9Kwf//bsz9/3TR/v9Nt+//OzAq
/TsdDf85IhtCAAAAAFUAAANVAAADAAAAADokF6E9GAT/QHCK+2HT//95zvz/U8T//0nA//9Mwf//S8H//0vB//9Lwf//S8H//0vB
//9Lwf//S8H//0vB//9Lwf//S8H//0vB//9Lwf//S8D9/0u//f9Mxv//TMv//0vA/P9IpdX/RIOj/0JqgP9AWWb/P09X/z9OVf8/
Ulz/QV9u/0NyjP9Gj7T/SrHn/0vF//9My///S8P//0u89/9Mzv7/QnCI/zkUAf86JBj/OiQY/zkUAf9CcIj/TM7//0u++/9Lwf//
S8H//0vB//9Mwf//ScD//1TE//95zvz/YdP//0Bvifs+GAT/OyMYnwAAAABVAAADAAAAAC4uFws5HxDmOyMV/0mo2f101P7/acr9
/0nA//9Mwf//S8H//0vB//9Lwf//S8H//0vB//9Lwf//S8H//0vB//9Lwf//S8H//0vB//9Lwf//S7/8/0zG//9Myf//SKjZ/0Jv
hf89PTz/OiIU/zkZB/85FAD/ORYE/zkYBv85GAb/ORcF/zkVAv85FAH/OhwL/zsoHv8+TVT/RYOk/0q58/9MyP//TND//0Jvhv85
FAH/OiMW/zojFv85EwD/QnCI/0zO//9Lvvv/S8H//0vB//9Lwf//S8H//0zB//9JwP//asr9/3PV/v9Ip9j9OyIU/zkfEOUzMxkK
AAAAAAAAAAA7JBs4OhsK/zs8Pf9Ww/3/edH//1nG/v9IwP//TMH//0vB//9Lwf//S8H//0vB//9Lwf//S8H//0vB//9Lwf//S8H/
/0vB//9LwP3/S8H+/0zL//9Jq9v/QFxq/zokGP85FgP/ORoK/zofEf86IhT/OiMW/zoiFv86IhX/OiIV/zoiFf86Ixb/OiMW/zoh
E/86Hg//ORgG/zkXBf88My7/Q3SN/0zK//9Dd5L/ORIA/zojFv86Ixb/ORMA/0JwiP9Mzv//S777/0vB//9Lwf//S8H//0vB//9M
wf//SMD//1nG/v950f//VsP9/zs8O/86Gwr/OCUcNgAAAAAAAAAAOyUbXjwYBf88WGf9Ys7//3fP/v9Owv//SsH//0vB//9Lwf//
S8H//0vB//9Lwf//S8H//0vB//9Lwf//S8H//0vB//9Lv/3/S8X//0vE//9DdpD/OyYb/zkWA/86HxD/OiIW/zohFP86IRP/OiIV
/zojFv86IhT/OiET/zogEv86IRP/OiIV/zojFv86IRT/OiET/zoiFf86IhX/ORwM/zkTAP89R03/P1Fa/zkYCP86IhT/OiMW/zkT
AP9CcIj/TM7//0u++/9Lwf//S8H//0vB//9Lwf//S8H//0rB//9Owv//d8/+/2LO//88V2b9PBgF/zkmG10AAAAAAAAAADknHHM9
FgH/PmmA+2rW//9xy/v/S8H//0vB//9Lwf//S8H//0vB//9Lwf//S8H//0vB//9Lwf//S8H//0vB//9Lv/3/TMf//0q36v8/Tlb/
ORUD/zofD/86Ixb/OiAT/zohFP86IhX/Oh4Q/zkYB/85FAD/ORgH/zodDf86HQ7/OhwM/zkWBP85FQH/ORoK/zogEf86IhT/OiAS
/zohFP86IhX/ORoJ/zkbC/86IRP/OiAS/zojFv85EwD/QnCI/0zO//9Lvvv/S8H//0vB//9Lwf//S8H//0vB//9Lwf//S8H//3HM
+/9p1v//Pml++z0WAv85JRxzAAAAAAAAAAA7Jhp9PhYA/0Fxifpt2f//bcr7/0rB//9Lwf//S8H//0vB//9Lwf//S8H//0vB//9L
wf//S8H//0vB//9Lv/3/TMf//0mu3/89OTf/ORYD/zojFv86IRP/OiAS/zoiFf86HAz/ORYE/zslG/8+Sk//Qm2D/0SDpP9Gkbj/
RpO8/0aOs/9DfJn/QWBw/z09PP86IBP/ORkI/zogEv86IBL/OiAS/zohFP86IRT/OiAS/zogEv86Ixb/ORMA/0JwiP9Mzv//S777
/0vB//9Lwf//S8H//0vB//9Lwf//S8H//0rB//9tyvv/bdn//0Fxifo+FgD/OyUafAAAAAAAAAAAOiYafj4WAP9Bcor6btr//2zK
+/9Kwf//S8H//0vB//9Lwf//S8H//0vB//9Lwf//S8H//0vB//9Lv/7/TMb//0mx5f88NTL/ORgF/zojF/86IBL/OiEU/zogEv85
FgT/PDIt/0J0jv9JrOD/S8T//0zM//9My///TMn//0zI//9Myf//TM3//03Q//9KuvL/RpO3/z9SW/86IRP/OiAS/zogEv86IBL/
OiAS/zogEv86IBL/OiMW/zkTAP9CcIj/TM7//0u++/9Lwf//S8H//0vB//9Lwf//S8H//0vB//9Kwf//bMr7/27a//9Bcor6PhYA
/zomGn4AAAAAAAAAADomGn4+FgD/QXKK+m7a//9syvv/SsH//0vB//9Lwf//S8H//0vB//9Lwf//S8H//0vB//9LwP7/S8P9/0u+
9f89QkX/ORcF/zojF/86IBH/OiIV/zodDv86Hg//Qml8/0q37f9My///S8X//0vB//9Lvvv/S735/0vB//9Lwf//S735/0vC/P9D
eJP/OzAq/zwwKf88Lyj/OiAS/zogEv86IBL/OiAS/zogEv86IBL/OiAS/zojFv85EwD/QnCI/0zO//9Lvvv/S8H//0vB//9Lwf//
S8H//0vB//9Lwf//SsH//2zK+/9u2v//QXKK+j4WAP86Jhp+AAAAAAAAAAA6Jhp+PhYA/0Fyivpu2v//bMr7/0rB//9Lwf//S8H/
/0vB//9Lwf//S8H//0vB//9Lwf//S7/9/0zJ//9BY3X/ORUB/zojF/86IBH/OiIV/zobC/87KSD/RpO6/0zM//9Lw///S777/0vA
/v9LwP7/S8P//0zI//9Ku/b/Srnz/03Q//9GlsD/ORcF/zkbC/86HA3/OhwM/zogEv86IBL/OiAS/zogEv86IBL/OiAS/zogEv86
Ixb/ORMA/0JwiP9Mzv//S777/0vB//9Lwf//S8H//0vB//9Lwf//S8H//0rB//9syvv/btr//0Fyivo+FgD/OiYafgAAAAAAAAAA
OiYafj4WAP9Bcor6btr//2zK+/9Kwf//S8H//0vB//9Lwf//S8H//0vB//9Lwf//S7/8/0zJ//9GlL7/ORsK/zohFP86IBL/OiEU
/zkcDP87LSX/SKTT/0zM//9Lvvv/S8D+/0vB//9LwP7/S8P+/0u+9/9CaX3/PC8o/zssJP9DdpD/QmuC/zkXBf86JRn/OiET/zoh
FP86IRP/OiET/zohE/86IRP/OiET/zohE/86IBP/OiQY/zkUAf9CcIf/TM7//0u++/9Lwf//S8H//0vB//9Lwf//S8H//0vB//9K
wf//bMr7/27a//9Bcor6PhYA/zomGn4AAAAAAAAAADomGn4+FgD/QXKK+m7a//9syvv/SsH//0vB//9Lwf//S8H//0vB//9Lwf//
S8H//0vB/v9LwPn/PT9A/zkZCP86IhX/OiET/zoeEP86Ixf/SJ7L/0zL//9Lvvv/S8H//0vB//9Lwf//S7/9/0zI//9CaX3/OA8A
/zoeD/85HAz/ORcF/z1AQv86IBL/ORoJ/zoeD/86HQ7/Oh4O/zoeDv86Hg7/Oh4O/zoeDv86HQ7/Oh4Q/zkbC/85FwX/RpS9/0zJ
//9Lv/z/S8H//0vB//9Lwf//S8H//0vB//9Lwf//SsH//2zK+/9u2v//QXKK+j4WAP86Jhp+AAAAAAAAAAA6Jhp+PhYA/0Fyivpu
2v//bMr7/0rB//9Lwf//S8H//0vB//9Lwf//S8H//0u+/P9My///RYmt/zkYBv86IhX/OiAT/zoiFf85Fwb/RH6d/0zN//9Lvfr/
S8H//0vB//9Lwf//S8D+/0vD//9Ku/b/PC8o/zoeD/86IhX/OiIU/zodDv88NTH/Q3SN/zwyK/87KB3/Oykf/zspH/87KR//Oykf
/zspH/87KR//Oykf/zsoHv87Lyn/Q3qW/0vF//9Lwf7/S8H//0vB//9Lwf//S8H//0vB//9Lwf//S8H//0rB//9syvv/btr//0Fy
ivo+FgD/OiYafgAAAAAAAAAAOiYafj4WAP9Bcor6btr//2zK+/9Kwf//S8H//0vB//9Lwf//S8H//0vB//9Lwf7/TMX+/z5ITP85
GAf/OiIV/zoiFf85GQf/P0hN/0zF/v9LwPz/S8D+/0vB//9Lwf//S8H//0vA/v9Lw///Srv2/zwvKP86Hg//OiIV/zoiFf86Hg//
Oy8p/0vB//9Lvvj/Srfx/0q58v9KuPL/Srjy/0q48v9KuPL/Srjy/0q58v9KuPL/Srz4/0zI//9Lwf//S8H//0vB//9Lwf//S8H/
/0vB//9Lwf//S8H//0vB//9Kwf//bMr7/27a//9Bcor6PhYA/zomGn4AAAAAAAAAADomGn4+FgD/QXKK+m7a//9syvv/SsH//0vB
//9Lwf//S8H//0vB//9LwP3/S8f//0ik1v86IhX/OiAR/zohE/86IRP/ORwM/0aXwv9Myf//S7/8/0vB//9Lwf//S8H//0vB//9L
wf//S7/9/0zI//9CaX3/OA8A/zodDv86HQ7/OA8A/0Joff9Lx/3/S8H//0vE//9Lw///S8P//0vD//9Lw///S8P//0vD//9Lw///
S8T//0vD//9Lv/3/S8H//0vB//9Lwf//S8H//0vB//9Lwf//S8H//0vB//9Lwf//SsH//2zK+/9u2v//QXKK+j4WAP86Jhp+AAAA
AAAAAAA6Jhp+PhYA/0Fyivpu2v//bMr7/0rB//9Lwf//S8H//0vB//9Lwf//S777/0zN//9DeZX/ORcE/zojFv86IhX/OhoJ/z1D
Rf9Lwv7/S8H+/0vB//9Lwf//S8H//0vB//9Lwf//S8H//0vA/v9Lw/7/S732/0Fnev88MSv/PDEr/0Fnev9Lvfb/S8P+/0vA/f9L
wP7/S8D+/0vA/v9LwP7/S8D+/0vA/v9LwP7/S8D+/0vA/v9LwP7/S8H//0vB//9Lwf//S8H//0vB//9Lwf//S8H//0vB//9Lwf//
S8H//0rB//9syvv/btr//0Fyivo+FgD/OiYafgAAAAAAAAAAOiYafj4WAP9Bcor6btr//2zK+/9Kwf//S8H//0vB//9Lwf//S8H/
/0u++/9Mzf//Q3qW/zkSAP86JRn/OiUZ/zkSAP9EdpL/TMz//0u/+/9Lwf//S8H//0vB//9Lwf//S8H//0vB//9Lwf//S8D+/0vE
//9Mz///SrXt/0q17f9Mz///S8T//0vA/v9Lwf//S8H//0vB//9Lwf//S8H//0vB//9Lwf//S8H//0vB//9Lwf//S8H//0vB//9L
wf//S8H//0vB//9Lwf//S8H//0vB//9Lwf//S8H//0vB//9Kwf//bMr7/27a//9Bcor6PhYA/zomGn4AAAAAAAAAADomGn4+FgD/
QXKK+m7a//9syvv/SsH//0vB//9Lwf//S8H//0vB//9Lwf7/S8T//0mz6f88OTf/OBMA/zgTAP88OTf/SrPp/0vE/v9LwP7/S8H/
/0vB//9Lwf//S8H//0vB//9Lwf//S8D+/0vD/v9Lvff/QWd6/zwxK/88MSv/QWd6/0u99/9Lw/7/S8D+/0vB//9Lwf//S8H//0vB
//9Lwf//S8H//0vB//9Lwf//S8H//0vB//9Lwf//S8H//0vB//9Lwf//S8H//0vB//9Lwf//S8H//0vB//9Lwf//SsH//2zK+/9u
2v//QXKK+j4WAP86Jhp+AAAAAAAAAAA6Jhp+PhYA/0Fyivpu2v//bMr7/0rB//9Lwf//S8H//0vB//9Lwf//S8H//0vA/v9Lxv//
SbPr/0N5lf9DeZX/SbPr/0vF//9LwP7/S8H//0vB//9Lwf//S8H//0vB//9Lwf//S8H//0u//f9LyP//Qmh9/zgPAP86HQ7/Oh0O
/zgPAP9CaH3/S8j//0u//f9Lwf//S8H//0vB//9Lwf//S8H//0vB//9Lwf//S8H//0vB//9Lwf//S8H//0vB//9Lwf//S8H//0vB
//9Lwf//S8H//0vB//9Lwf//S8H//0rB//9syvv/btr//0Fyivo+FgD/OiYafgAAAAAAAAAAOiYafj4WAP9Bcor6btr//2zK+/9K
wf//S8H//0vB//9Lwf//S8H//0vB//9Lwf//S8D+/0vE//9Mzf//TM3//0vE//9LwP7/S8H//0vB//9Lwf//S8H//0vB//9Lwf//
S8H//0vA/v9Lwv//Srv3/zsvKP86HQ//OiIV/zoiFf86HQ//Oy8o/0q79/9Lwv//S8D+/0vB//9Lwf//S8H//0vB//9Lwf//S8H/
/0vB//9Lwf//S8H//0vB//9Lwf//S8H//0vB//9Lwf//S8H//0vB//9Lwf//S8H//0vB//9Kwf//bMr7/27a//9Bcor6PhYA/zom
Gn4AAAAAAAAAADomGn4+FgD/QXKK+m7a//9syvv/SsH//0vB//9Lwf//S8H//0vB//9Lwf//S8H//0vB//9LwP7/S777/0u++/9L
wP7/S8H//0vB//9Lwf//S8H//0vB//9Lwf//S8H//0vB//9LwP7/S8P//0q48v87KR//Oh4O/zohE/86IRP/Oh4O/zspH/9KuPL/
S8P//0vA/v9Lwf//S8H//0vB//9Lwf//S8H//0vB//9Lwf//S8H//0vB//9Lwf//S8H//0vB//9Lwf//S8H//0vB//9Lwf//S8H/
/0vB//9Lwf//SsH//2zK+/9u2v//QXKK+j4WAP86Jhp+AAAAAAAAAAA6Jhp+PhYA/0Fyivpu2v//bMr7/0rB//9Lwf//S8H//0vB
//9Lwf//S8H//0vB//9Lwf//S8H//0vB//9Lwf//S8H//0vB//9Lwf//S8H//0vB//9Lwf//S8H//0vB//9Lwf//S8D+/0vD//9K
uPL/Oykf/zoeDv86IRP/OiET/zoeDv87KR//Srjy/0vD//9LwP7/S8H//0vB//9Lwf//S8H//0vB//9Lwf//S8H//0vB//9Lwf//
S8H//0vB//9Lwf//S8H//0vB//9Lwf//S8H//0vB//9Lwf//S8H//0rB//9syvv/btr//0Fyivo+FgD/OiYafgAAAAAAAAAAOiYa
fj4WAP9Bcor6btr//2zK+/9Kwf//S8H//0vB//9Lwf//S8H//0vB//9Lwf//S8H//0vB//9Lwf//S8H//0vB//9Lwf//S8H//0vB
//9Lwf//S8H//0vB//9Lwf//S8H//0vA/v9Lw///Srjy/zspH/86Hg7/OiET/zohE/86Hg7/Oykf/0q48v9Lw///S8D+/0vB//9L
wf//S8H//0vB//9Lwf//S8H//0vB//9Lwf//S8H//0vB//9Lwf//S8H//0vB//9Lwf//S8H//0vB//9Lwf//S8H//0vB//9Kwf//
bMr7/27a//9Bcor6PhYA/zomGn4AAAAAAAAAADomGn4+FgD/QXKK+m7a//9syvv/SsH//0vB//9Lwf//S8H//0vB//9Lwf//S8H/
/0vB//9Lwf//S8H//0vB//9Lwf//S8H//0vB//9Lwf//S8H//0vB//9Lwf//S8H//0vB//9LwP7/S8P//0q48v87KR//Oh4O/zoh
E/86IRP/Oh4O/zspH/9KuPL/S8P//0vA/v9Lwf//S8H//0vB//9Lwf//S8H//0vB//9Lwf//S8H//0vA/v9Lvvv/S777/0vA/v9L
wf//S8H//0vB//9Lwf//S8H//0vB//9Lwf//SsH//2zK+/9u2v//QXKK+j4WAP86Jhp+AAAAAAAAAAA6Jhp+PhYA/0Fyivpu2v//
bMr7/0rB//9Lwf//S8H//0vB//9Lwf//S8H//0vB//9Lwf//S8H//0vB//9Lwf//S8H//0vB//9Lwf//S8H//0vB//9Lwf//S8H/
/0vB//9Lwf//S8D+/0vD//9KuPL/Oykf/zoeDv86IRP/OiET/zoeDv87KR//Srjy/0vD//9LwP7/S8H//0vB//9Lwf//S8H//0vB
//9Lwf//S8H//0vA/v9LxP//TM3//0zN//9LxP//S8D+/0vB//9Lwf//S8H//0vB//9Lwf//S8H//0rB//9syvv/btr//0Fyivo+
FgD/OiYafgAAAAAAAAAAOiYafj4WAP9Bcor6btr//2zK+/9Kwf//S8H//0vB//9Lwf//S8H//0vB//9Lwf//S8H//0vB//9Lwf//
S8H//0vB//9Lwf//S8H//0vB//9Lwf//S8H//0vB//9Lwf//S8H//0vA/v9Lw///Srjy/zspH/86Hg7/OiET/zohE/86Hg7/Oykf
/0q48v9Lw///S8D+/0vB//9Lwf//S8H//0vB//9Lwf//S8H//0vA/v9Lxf//SbPr/0N5lf9DeZX/SbPr/0vG//9LwP7/S8H//0vB
//9Lwf//S8H//0vB//9Kwf//bMr7/27a//9Bcor6PhYA/zomGn4AAAAAAAAAADomGn4+FgD/QXKK+m7a//9syvv/SsH//0vB//9L
wf//S8H//0vB//9Lwf//S8H//0vB//9Lwf//S8H//0vB//9Lwf//S8H//0vB//9Lwf//S8H//0vB//9Lwf//S8H//0vB//9LwP7/
S8P//0q48v87KR//Oh4O/zohE/86IRP/Oh4O/zspH/9KuPL/S8P//0vA/v9Lwf//S8H//0vB//9Lwf//S8H//0vA/v9LxP7/SrPp
/zw5N/84EwD/OBMA/zw5N/9Js+n/S8T//0vB/v9Lwf//S8H//0vB//9Lwf//SsH//2zK+/9u2v//QXKK+j4WAP86Jhp+AAAAAAAA
AAA6Jhp+PhYA/0Fyivpu2v//bMr7/0rB//9Lwf//S8H//0vB//9Lwf//S8H//0vB//9Lwf//S8H//0vB//9Lwf//S8H//0vB//9L
wf//S8H//0vB//9Lwf//S8H//0vB//9Lwf//S8D+/0vD//9KuPL/Oykf/zoeDv86IRP/OiET/zoeDv87KR//Srjy/0vD//9LwP7/
S8H//0vB//9Lwf//S8H//0vB//9Lv/v/TMz//0R2kf85EgD/OiUZ/zolGf85EgD/Q3qW/0zN//9Lvvv/S8H//0vB//9Lwf//S8H/
/0rB//9syvv/btr//0Fyivo+FgD/OiYafgAAAAAAAAAAOiYafj4WAP9Bcor6btr//2zK+/9Kwf//S8H//0vB//9Lwf//S8H//0vB
//9Lwf//S8H//0vB//9Lwf//S8H//0vA/v9LwP7/S8D+/0vA/v9LwP7/S8D+/0vA/v9LwP7/S8D+/0u//f9Lwv7/Srjy/zspH/86
Hg7/OiET/zohE/86Hg7/Oykf/0q48v9Lw///S8D+/0vB//9Lwf//S8H//0vB//9Lwf//S8H+/0vC/v89Q0X/OhoJ/zoiFf86Ixb/
ORcE/0N5lf9Mzf//S777/0vB//9Lwf//S8H//0vB//9Kwf//bMr7/27a//9Bcor6PhYA/zomGn4AAAAAAAAAADomGn4+FgD/QXKK
+m7a//9syvv/SsH//0vB//9Lwf//S8H//0vB//9Lwf//S8H//0vB//9Lwf//S8H//0u//f9Lw///S8T//0vD//9Lw///S8P//0vD
//9Lw///S8P//0vD//9Lw///S8X//0q38P87KR//Oh4O/zohE/86IRP/Oh4O/zspH/9KuPL/S8P//0vA/v9Lwf//S8H//0vB//9L
wf//S7/8/0zJ//9GlsH/ORwM/zohE/86IRP/OiAR/zoiFf9IpNb/S8f//0vA/f9Lwf//S8H//0vB//9Lwf//SsH//2zK+/9u2v//
QXKK+j4WAP86Jhp+AAAAAAAAAAA6Jhp+PhYA/0Fyivpu2v//bMr7/0rB//9Lwf//S8H//0vB//9Lwf//S8H//0vB//9Lwf//S8H/
/0vB//9MyP//Srz4/0q48v9KufL/Srjy/0q48v9KuPL/Srjy/0q48v9KufL/Srfx/0u++P9Lv/z/Oyog/zoeDv86IRP/OiET/zoe
Dv87KR//Srjy/0vD//9LwP7/S8H//0vB//9Lwf//S8D+/0vA/P9LxP7/PkhM/zkZB/86IhX/OiIV/zkYB/8+SU3/TMX//0vB/v9L
wf//S8H//0vB//9Lwf//S8H//0rB//9syvv/btr//0Fyivo+FgD/OiYafgAAAAAAAAAAOiYafj4WAP9Bcor6btr//2zK+/9Kwf//
S8H//0vB//9Lwf//S8H//0vB//9Lwf//S8H//0vB/v9Lxf//Q3qW/zsvKf87KB7/Oykf/zspH/87KR//Oykf/zspH/87KR//Oykf
/zsoHf88Miz/QnCI/zsrIv86HQ7/OiAT/zohE/86Hg7/Oykf/0q48v9Lw///S8D+/0vB//9Lwf//S8H//0u9+v9Mzf//RH6d/zkX
Bv86IhX/OiAS/zoiFf85GAb/RYqu/0zL//9Lvvz/S8H//0vB//9Lwf//S8H//0vB//9Kwf//bMr7/27a//9Bcor6PhYA/zomGn4A
AAAAAAAAADomGn4+FgD/QXKK+m7a//9syvv/SsH//0vB//9Lwf//S8H//0vB//9Lwf//S8H//0u//P9Myf//RpS9/zkXBf85Gwv/
Oh4Q/zodDv86Hg7/Oh4O/zoeDv86Hg7/Oh4O/zodDv86Hg//ORsL/zkaCf86IRT/OiAS/zogEv86IRP/Oh4O/zspH/9KuPL/S8P/
/0vA/v9Lwf//S8H//0u++/9My///R57K/zojFv86HhD/OiET/zoiFf85GQj/PUBB/0vB+v9Lwf7/S8H//0vB//9Lwf//S8H//0vB
//9Lwf//SsH//2zK+/9u2v//QXKK+j4WAP86Jhp+AAAAAAAAAAA6Jhp+PhYA/0Fyivpu2v//bMr7/0rB//9Lwf//S8H//0vB//9L
wf//S8H//0vB//9Lvvv/TM7//0JwiP85FAH/OiQY/zogE/86IRP/OiET/zohE/86IRP/OiET/zohE/86IRT/OiET/zoiFv86IhX/
ORsL/zoiFf86IRP/OiIV/zodD/87Lyj/Srv3/0vC//9Lwf7/S8D+/0u++/9MzP//SKTT/zstJf85HAz/OiEU/zogEv86IRT/OhsL
/0eVvv9Lyf//S7/8/0vB//9Lwf//S8H//0vB//9Lwf//S8H//0rB//9syvv/btr//0Fyivo+FgD/OiYafgAAAAAAAAAAOiYafj4W
AP9Bcor6btr//2zK+/9Kwf//S8H//0vB//9Lwf//S8H//0vB//9Lwf//S777/0zO//9CcIj/ORMA/zojFv86IBL/OiAS/zogEv86
IBL/OiAS/zogEv86IBL/OhwM/zocDf85GQf/OiIV/z5HTf85FgP/OhwN/zoeD/84DwD/Qmh9/0vI//9Lvvv/S777/0vD//9MzP//
RpS7/zsqIf85Gwv/OiIV/zogEf86Ixf/ORUB/0Fjdv9Myv//S7/9/0vB//9Lwf//S8H//0vB//9Lwf//S8H//0vB//9Kwf//bMr7
/27a//9Bcor6PhYA/zomGn4AAAAAAAAAADomGn4+FgD/QXKK+m7a//9syvv/SsH//0vB//9Lwf//S8H//0vB//9Lwf//S8H//0u+
+/9Mzv//QnCI/zkTAP86Ixb/OiAS/zogEv86IBL/OiAS/zogEv86IBL/OiET/zwwKf88MCn/OzAq/0N5lP9LvfP/QWd5/zwtJf88
LSX/QWZ5/0u79P9Lw/7/S8T//0zL//9KuO3/Qml9/zodDv86HA3/OiIV/zogEf86Ixf/ORcE/z5DRv9LvvX/S8P9/0vA/v9Lwf//
S8H//0vB//9Lwf//S8H//0vB//9Lwf//SsH//2zK+/9u2v//QXKK+j4WAP86Jhp+AAAAAAAAAAA6Jhp+PhYA/0Fyivpu2v//bMr7
/0rB//9Lwf//S8H//0vB//9Lwf//S8H//0vB//9Lvvv/TM7//0JwiP85EwD/OiMW/zogEv86IBL/OiAS/zogEv86IBL/OiAS/zoi
FP8/VF//RpS5/0q78/9N0P//TM///03Q//9Lw///S8P//03T//9Mzv//S8P//0mt4P9CdY//PDIu/zkWBP86IBL/OiEU/zogEv86
Ixf/ORgF/zw2Mv9JsuX/TMb//0u//v9Lwf//S8H//0vB//9Lwf//S8H//0vB//9Lwf//S8H//0rB//9syvv/btr//0Fyivo+FgD/
OiYafgAAAAAAAAAAOyYafT4WAP9BcYn6bdn//23K+/9Kwf//S8H//0vB//9Lwf//S8H//0vB//9Lwf//S777/0zO//9CcIj/ORMA
/zojFv86IBL/OiAS/zohFP86IRT/OiAS/zogEv86IBL/ORkI/zohFP89Pj7/QWJz/0R9mv9FjbP/RpfC/0aTu/9Eg6L/QmyD/z5K
T/87Jhv/ORcE/zocDP86IhX/OiAS/zohE/86Ixb/ORYD/z05N/9JruD/TMf//0u//f9Lwf//S8H//0vB//9Lwf//S8H//0vB//9L
wf//S8H//0vB//9Kwf//bcr7/23Z//9BcYn6PhYA/zslGnwAAAAAAAAAADknHHM9FgH/PmmA+2rW//9xy/v/S8H//0vB//9Lwf//
S8H//0vB//9Lwf//S8H//0u++/9Mzv//QnCI/zkTAP86Ixb/OiAS/zohE/86Gwv/ORoJ/zoiFf86IRT/OiAS/zoiFP86HxH/ORoJ
/zkVAf85FwT/OhwM/zodDv86HA3/ORgH/zkUAP85GAf/Oh4Q/zoiFf86IRT/OiAT/zojFv86HxD/ORUC/z9MVP9Kt+r/TMf//0u/
/f9Lwf//S8H//0vB//9Lwf//S8H//0vB//9Lwf//S8H//0vB//9Lwf//S8H//3HM+/9p1v//Pml++z0WAv85JRxzAAAAAAAAAAA7
JRtePBgF/z1YZ/1izv//d8/+/07C//9Kwf//S8H//0vB//9Lwf//S8H//0vB//9Lvvv/TM7//0JwiP85EwD/OiMW/zohFP85GAj/
P1BZ/z5GS/85FAD/ORwM/zoiFf86IhX/OiET/zohFP86Ixb/OiIV/zohE/86IBL/OiAT/zoiFP86Ixb/OiIV/zohE/86IRT/OiIW
/zofEf85FgP/OiUa/0N1j/9MxP//S8X//0u//f9Lwf//S8H//0vB//9Lwf//S8H//0vB//9Lwf//S8H//0vB//9Lwf//SsH//07C
//93z/7/Ys7//zxXZv08GAX/OSYbXQAAAAAAAAAAOyQbODoaCv86PT3/VsP9/3nR//9Zxv7/SMD//0zB//9Lwf//S8H//0vB//9L
wf//S777/0zO//9CcIj/ORMA/zojFv86Ixb/ORIA/0N3kv9My/7/Q3aQ/zwxK/85FwX/ORgG/zoeEP86IRP/OiMW/zojFv86IhX/
OiIV/zoiFf86IhX/OiMW/zoiFP86HxH/ORoK/zkVAv86JBj/QFtn/0mo1/9My///S8H+/0vA/f9Lwf//S8H//0vB//9Lwf//S8H/
/0vB//9Lwf//S8H//0vB//9Lwf//TMH//0jA//9Zxv7/edH//1fE/f87PDz/OhsK/zwlGzcAAAAAAAAAACoqFQw5HhDnOyIW/0mo
2f101P7/acr9/0nA//9Mwf//S8H//0vB//9Lwf//S8H//0u++/9Mzv//QnCI/zkTAP86Ixb/OiMW/zkTAf9Cb4b/TM///0zI//9K
uPH/RIKj/z9LUf87Jxz/ORsL/zkUAf85FQP/ORgG/zkYB/85GAb/ORYE/zkUAP85GQf/OiIU/z08O/9CboT/SKjY/0zJ//9Mxv//
S7/8/0vB//9Lwf//S8H//0vB//9Lwf//S8H//0vB//9Lwf//S8H//0vB//9Lwf//S8H//0zB//9JwP//acr9/3TV/v9Jp9j9OyIV
/zkfEOUuLhcLAAAAAFUAAAMAAAAAOiQXoj4YBP5AcIr7YdP//3jO/P9TxP//ScD//0zB//9Lwf//S8H//0vB//9Lvvv/TM7//0Jw
h/85FAH/OiQY/zokGP85FAH/QnCH/0zO/v9LvPj/S8P//0zL//9Lxf//SbDl/0WNsv9CcYn/QF5t/z9RWv8+TFL/P09X/0BYZf9C
an//RIOj/0ik1f9Lv/v/TMv//0zH//9Lv/3/S8D9/0vB//9Lwf//S8H//0vB//9Lwf//S8H//0vB//9Lwf//S8H//0vB//9Lwf//
S8H//0zB//9JwP//VMT//3nO/P9i0///QG+J+z0YBP86IhehAAAAAFUAAANVAAADAAAAADwhGkQ7HQz/OzEr/U248f900f7/bsz9
/0rB//9Kwf//S8H//0vB//9Lwf//S7/8/0zJ//9GlL3/ORcF/zkcDP85HAz/ORcF/0aUvf9Myf//S7/8/0vA/v9Lv/z/S8D+/0vF
//9Myv//TM3//0zJ//9Lxf//S8P//0vE//9Mx///TMz//0zM//9Mx///S8L//0u//P9LwP3/S8H//0vB//9Lwf//S8H//0vB//9L
wf//S8H//0vB//9Lwf//S8H//0vB//9Lwf//S8H//0vB//9Kwf//SsH//27M/f900f7/TLfw/zswKv07HQ3/OSIaQwAAAABVAAAD
AAAAAP8AAAF/AAACOiIWwTwYBf8/aoD8WdD//3rO+/9lyv//ScD//0vB//9Mwf//S8H//0vB//9Lwf7/S8X//0N6lv87Lyj/Oy8o
/0N6lv9Lxf//S8H+/0vB//9Lwf//S8H//0vB//9LwP7/S7/8/0u++/9Lv/3/S8D+/0vB//9Lwf7/S8D9/0u++/9Lv/v/S8D9/0vB
/v9Lwf//S8H//0vB//9Lwf//S8H//0vB//9Lwf//S8H//0vB//9Lwf//S8H//0vB//9Lwf//S8H//0zB//9Lwf//ScD//2XK//96
z/v/WdD//z9ofvw9GAT/OSIWvwAAAAH/AAABAAAAAAAAAABVAAADAAAAADsfEjg7IBL7Oh4P/ESTvP5i0///e877/2XK//9Lwf//
ScD//0vB//9Mwf//S8H//0vB//9MyP//S7z3/0u89/9MyP//S8H//0vB//9Lwf//S8H//0vB//9Lwf//S8H//0vB//9Lwf//S8H/
/0vB//9Lwf//S8H//0vB//9Lwf//S8H//0vB//9Lwf//S8H//0vB//9Lwf//S8H//0vB//9Lwf//S8H//0vB//9Lwf//S8H//0vB
//9Lwf//TMH//0vB//9JwP//S8H//2XK//97zvv/YdT//0SSu/46Hg78OyAS+zwgEjcAAAAAfwAAAgAAAAAAAAAAAAAAAFUAAAMA
AAAAOCIUfj4fD/86KB77RqDN/2HT//96z/v/bsz+/1PE//9JwP//SMD//0rB//9Lwf//S7/9/0vD//9Lw///S7/9/0vB//9Lwf//
S8H//0vB//9Lwf//S8H//0vB//9Lwf//S8H//0vB//9Lwf//S8H//0vB//9Lwf//S8H//0vB//9Lwf//S8H//0vB//9Lwf//S8H/
/0vB//9Lwf//S8H//0vB//9Lwf//S8H//0vB//9Lwf//SsH//0jA//9JwP//U8T//27M/v96z/v/YdP//0afzf86KB77Ph8O/zki
Fn0AAAAAAAAAAwAAAAAAAAAAAAAAAAAAAAAAAAABVQAAAwAAAAE5IhWlPh4N/zooHvtDkrr+WtD//3TR//95zvv/acr9/1nF/v9O
wv//S8H//0rB//9KwP7/SsD+/0rB//9Kwf//SsH//0rB//9Kwf//SsH//0rB//9Kwf//SsH//0rB//9Kwf//SsH//0rB//9Kwf//
SsH//0rB//9Kwf//SsH//0rB//9Kwf//SsH//0rB//9Kwf//SsH//0rB//9Kwf//SsH//0rB//9Kwf//S8H//07C//9Zxf7/acr9
/3nO+/900f//WtD//0OSuf46KB77Ph4N/zkiFaQAAAABVQAAAwAAAAEAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAEAAAABKgAABjsj
FaQ+Hw7/Oh4P/j9pfvxMuO3/YtP//3TU//950f//d8/9/3HM+/9tyvv/bcr7/23K+/9tyvv/bcr7/23K+/9tyvv/bcr7/23K+/9t
yvv/bcr7/23K+/9tyvv/bcr7/23K+/9tyvv/bcr7/23K+/9tyvv/bcr7/23K+/9tyvv/bcr7/23K+/9tyvv/bcr7/23K+/9tyvv/
bcr7/23K+/9tyvv/bcr7/3HM+/93z/3/edH//3TU//9h0///TLjs/z5pffw6Hg/+Ph8O/zsiF6MqAAAGAAAAAQAAAAEAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAQAAAAAAAAAAOiIWfzogEv08GAX/OzEs/kBwivtJp9b+VsT7/mLO//9p1v//bNn//23a
//9t2v//bdr//23a//9t2v//bdr//23a//9t2v//bdr//23a//9t2v//bdr//23a//9t2v//bdr//23a//9t2v//bdr//23a//9t
2v//bdr//23a//9t2v//bdr//23a//9t2v//bdr//23a//9t2v//bdr//2zZ//9p1v//Ys7//1fD+/5Jptb+QHCK+zsxLP48GAX/
OiAS/DoiFn8AAAAAAAAAAAAAAAEAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAABfwAAAgAAAAA7IhU8OyMW
vTwdDf89GAX/OyIW/zs9PP88WGb9QGl++0FxifpBcYr6QXGK+kFxivpBcYr6QXGK+kFxivpBcYr6QXGK+kFxivpBcYr6QXGK+kFx
ivpBcYr6QXGK+kFxivpBcYr6QXGK+kFxivpBcYr6QXGK+kFxivpBcYr6QXGK+kFxivpBcYr6QXGK+kFxivpBcYr6QXGK+kFxivpB
cYn6QGmA+zxYZv07PDz/OyIV/z0YBf87HQ3/OyMXvDgiFTsAAAAAfwAAAgAAAAEAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAACAAAAAAAAAAA5IxlHOyQYnzofEOY7Gwr/PBgF/z0WAv8+FgD/PhYA/z4WAP8+FgD/PhYA
/z4WAP8+FgD/PhYA/z4WAP8+FgD/PhYA/z4WAP8+FgD/PhYA/z4WAP8+FgD/PhYA/z4WAP8+FgD/PhYA/z4WAP8+FgD/PhYA/z4W
AP8+FgD/PhYA/z4WAP8+FgD/PhYA/z4WAP8+FgD/PhYA/z0WAf88GAX/OhsK/zofEOY7JBifOiQZRgAAAAAAAAAAAAAAAgAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAH8AAAIAAAAAAAAAAAAAAAA6JxMN
PCUbNzslG145JRpzOyYafTomGn46Jhp+OiYafjomGn46Jhp+OiYafjomGn46Jhp+OiYafjomGn46Jhp+OiYafjomGn46Jhp+OiYa
fjomGn46Jhp+OiYafjomGn46Jhp+OiYafjomGn46Jhp+OiYafjomGn46Jhp+OiYafjomGn46Jhp+OiYafjsnGnw5JRpzOyUbXjwl
Gzc/KhUMAAAAAAAAAAAAAAAAfwAAAgAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAFUAAANVAAADAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAFUAAANVAAADAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAA==
'@

function New-EmbeddedIcon([string]$data) {
    $stream = [IO.MemoryStream]::new([Convert]::FromBase64String($data))
    try {
        $icon = [Drawing.Icon]::new($stream)
        try { return $icon.Clone() } finally { $icon.Dispose() }
    } finally { $stream.Dispose() }
}


function Get-WindowsTheme {
    if ([Windows.Forms.SystemInformation]::HighContrast) { return 'highcontrast' }
    try {
        $pref = Get-ItemProperty -LiteralPath 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize' -Name AppsUseLightTheme
        if ($pref.AppsUseLightTheme -eq 0) { return 'dark' }
    } catch {}
    return 'light'
}
function Enable-TrayDpiAwareness {
    try {
        if (-not ('GeminiDpi' -as [type])) {
            $dpiSource = @'
using System;
using System.Runtime.InteropServices;
public static class GeminiDpi {
    [DllImport("user32.dll")] static extern bool SetProcessDpiAwarenessContext(IntPtr value);
    [DllImport("user32.dll")] static extern IntPtr SetThreadDpiAwarenessContext(IntPtr value);
    public static void Enable() {
        try { SetProcessDpiAwarenessContext(new IntPtr(-4)); } catch {}
        try { SetThreadDpiAwarenessContext(new IntPtr(-4)); } catch {}
    }
}
'@
            Add-Type -TypeDefinition $dpiSource
        }
        [GeminiDpi]::Enable()
    } catch {}
}
function Apply-WindowTheme($control,[string]$theme = (Get-WindowsTheme)) {
    if ($theme -eq 'dark') { return }
    $high = $theme -eq 'highcontrast'
    $background = if ($high) {[Drawing.SystemColors]::Window} else {[Drawing.Color]::FromArgb(247,249,252)}
    $card = if ($high) {[Drawing.SystemColors]::Window} else {[Drawing.Color]::FromArgb(232,237,244)}
    $text = if ($high) {[Drawing.SystemColors]::WindowText} else {[Drawing.Color]::FromArgb(29,43,61)}
    $muted = if ($high) {$text} else {[Drawing.Color]::FromArgb(72,89,111)}
    if ($control -is [Windows.Forms.TabPage]) { $control.BackColor=$background; $control.ForeColor=$text }
    elseif ($control -is [Windows.Forms.ComboBox]) { $control.BackColor=$card; $control.ForeColor=$text }
    elseif ($control -is [Windows.Forms.Form]) { $control.BackColor=$background; $control.ForeColor=$text }
    elseif ($control -is [Windows.Forms.Button]) {
        $control.BackColor=$card; $control.ForeColor=$text
        $control.FlatAppearance.BorderColor=$muted; $control.FlatAppearance.MouseOverBackColor=[Drawing.SystemColors]::ControlLight
    } elseif ($control -is [Windows.Forms.ListBox] -or $control -is [Windows.Forms.TextBox]) { $control.BackColor=$card; $control.ForeColor=$text }
    elseif ($control -is [Windows.Forms.Label]) {
        $c=$control.ForeColor
        if ($high) { $control.ForeColor=$text }
        elseif ($c.G -gt 190 -and $c.R -lt 100) { $control.ForeColor=[Drawing.Color]::FromArgb(0,112,83) }
        elseif ($c.R -gt 230 -and $c.G -lt 210 -and $c.B -lt 120) { $control.ForeColor=[Drawing.Color]::FromArgb(144,82,0) }
        elseif ($c.B -gt 220 -and $c.R -lt 140) { $control.ForeColor=[Drawing.Color]::FromArgb(23,91,173) }
        elseif ($c.R -lt 200) { $control.ForeColor=$muted }
        else { $control.ForeColor=$text }
        if ($control.BackColor.ToArgb() -eq [Drawing.Color]::FromArgb(37,54,78).ToArgb()) { $control.BackColor=$card }
    } elseif ($control -is [Windows.Forms.Panel]) {
        # Preserve chart colors; restyle only card backgrounds.
        if ($control.BackColor.ToArgb() -eq [Drawing.Color]::FromArgb(24,34,49).ToArgb()) { $control.BackColor=$card }
    }
    foreach ($child in $control.Controls) { Apply-WindowTheme $child $theme }
}
function Refresh-MenuAppearance {
    $theme = Get-WindowsTheme
    if ($theme -eq $script:menuTheme) { return }
    Initialize-MenuStyle
    foreach ($item in $script:menu.Items) {
        $item.ForeColor = $script:menu.ForeColor
        if ($item -is [Windows.Forms.ToolStripMenuItem] -and $item.HasDropDownItems) {
            $item.DropDown.Renderer = $script:menu.Renderer
            $item.DropDown.BackColor = $script:menu.BackColor
            foreach ($sub in $item.DropDownItems) { $sub.ForeColor=$script:menu.ForeColor }
        }
    }
    $script:proxyInput.BackColor = if ($script:darkMenu) {[Drawing.Color]::FromArgb(34,45,63)} else {[Drawing.SystemColors]::Window}
    $script:proxyInput.ForeColor = $script:menu.ForeColor
    Refresh-AutoCheckbox
}

function Initialize-MenuStyle {
    $script:darkMenu = $false
    $script:menu.ShowImageMargin = $false
    $script:menu.ShowCheckMargin = $false
    $script:menu.ShowItemToolTips = $true
    $script:menu.Font = [Drawing.Font]::new('Segoe UI', 10)
    $script:menu.Padding = [Windows.Forms.Padding]::new(6,5,6,5)
    $script:menu.MinimumSize = [Drawing.Size]::new(292,0)
    $script:menuTheme = Get-WindowsTheme
    if ($script:menuTheme -ne 'dark') {
        $script:menu.RenderMode = [Windows.Forms.ToolStripRenderMode]::System
        $script:menu.BackColor = [Drawing.SystemColors]::Menu
        $script:menu.ForeColor = [Drawing.SystemColors]::MenuText
        return
    }
    try {
        if (-not ('GeminiMenuColors' -as [type])) {
            $rendererSource = @'
using System;
using System.Drawing;
using System.Windows.Forms;
public sealed class GeminiMenuColors : ProfessionalColorTable {
    static Color C(int r, int g, int b) { return Color.FromArgb(r,g,b); }
    public override Color ToolStripDropDownBackground { get { return C(18,25,38); } }
    public override Color MenuBorder { get { return C(57,69,87); } }
    public override Color MenuItemSelected { get { return C(42,56,78); } }
    public override Color MenuItemBorder { get { return C(42,56,78); } }
    public override Color MenuItemSelectedGradientBegin { get { return C(42,56,78); } }
    public override Color MenuItemSelectedGradientEnd { get { return C(42,56,78); } }
    public override Color SeparatorDark { get { return C(48,60,78); } }
    public override Color SeparatorLight { get { return C(18,25,38); } }
}
public sealed class GeminiMenuRenderer : ToolStripProfessionalRenderer {
    public GeminiMenuRenderer(ProfessionalColorTable table) : base(table) { }
    protected override void OnRenderMenuItemBackground(ToolStripItemRenderEventArgs e) {
        if (e.Item.Selected && e.Item.Enabled) {
            using (SolidBrush brush = new SolidBrush(Color.FromArgb(42,56,78))) {
                e.Graphics.FillRectangle(brush, new Rectangle(2, 1, Math.Max(0,e.Item.Width-4), Math.Max(0,e.Item.Height-2)));
            }
        }
    }
    private static void DrawAutoCheckbox(Graphics graphics, RectangleF box, bool isChecked) {
        var state = graphics.Save();
        try {
            graphics.SmoothingMode = System.Drawing.Drawing2D.SmoothingMode.AntiAlias;
            float stroke = Math.Max(1f, box.Width / 12f);
            Color border = isChecked ? Color.FromArgb(80,151,255) : Color.FromArgb(151,173,201);
            if (isChecked) {
                using (SolidBrush fill = new SolidBrush(border)) { graphics.FillRectangle(fill, box); }
            }
            using (Pen outline = new Pen(border, stroke)) {
                graphics.DrawRectangle(outline, box.X, box.Y, box.Width, box.Height);
            }
            if (isChecked) {
                using (Pen check = new Pen(Color.White, stroke * 1.65f)) {
                    check.StartCap = System.Drawing.Drawing2D.LineCap.Round;
                    check.EndCap = System.Drawing.Drawing2D.LineCap.Round;
                    check.LineJoin = System.Drawing.Drawing2D.LineJoin.Round;
                    graphics.DrawLines(check, new PointF[] {
                        new PointF(box.X + box.Width * .23f, box.Y + box.Height * .51f),
                        new PointF(box.X + box.Width * .43f, box.Y + box.Height * .70f),
                        new PointF(box.X + box.Width * .78f, box.Y + box.Height * .30f)
                    });
                }
            }
        } finally { graphics.Restore(state); }
    }
    protected override void OnRenderItemText(ToolStripItemTextRenderEventArgs e) {
        ToolStripMenuItem menuItem = e.Item as ToolStripMenuItem;
        if (menuItem != null && menuItem.Name == "GeminiAutoRecovery") {
            Rectangle text = e.TextRectangle;
            float scale = Math.Max(1f, e.Graphics.DpiX / 96f);
            int size = Math.Max(12, Math.Min((int)Math.Round(14f * scale), menuItem.Height - 8));
            int gap = Math.Max(6, (int)Math.Round(8f * scale));
            int offset = size + gap;
            RectangleF box = new RectangleF(text.Left + 1, text.Top + (text.Height - size) / 2f, size, size);
            DrawAutoCheckbox(e.Graphics, box, menuItem.Checked);
            // Keep the text origin exactly the same for both states, and use the reserved width.
            e.TextRectangle = new Rectangle(text.X + offset, text.Y,
                Math.Max(0, menuItem.Width - text.X - offset - 8), text.Height);
        }
        base.OnRenderItemText(e);
    }
}
'@
            Add-Type -ReferencedAssemblies 'System.Windows.Forms.dll','System.Drawing.dll' -TypeDefinition $rendererSource -ErrorAction Stop
        }
        $palette = New-Object GeminiMenuColors
        $palette.UseSystemColors = $false
        $renderer = [GeminiMenuRenderer]::new($palette)
        $renderer.RoundedEdges = $true
        $script:menu.Renderer = $renderer
        $script:menu.BackColor = [Drawing.Color]::FromArgb(18,25,38)
        $script:menu.ForeColor = [Drawing.Color]::FromArgb(235,240,248)
        $script:darkMenu = $true
    } catch {
        # Native rendering remains usable if the optional dark renderer cannot compile.
        $script:menu.RenderMode = [Windows.Forms.ToolStripRenderMode]::System
        $script:menu.BackColor = [Drawing.SystemColors]::Menu
        $script:menu.ForeColor = [Drawing.SystemColors]::MenuText
    }
}
function Add-TrayLabel([string]$text, [int]$fontSize, [bool]$bold, [string]$role) {
    $label = New-Object Windows.Forms.ToolStripLabel
    $label.Text = $text
    $label.Font = [Drawing.Font]::new('Segoe UI', [single]$fontSize, $(if ($bold) { [Drawing.FontStyle]::Bold } else { [Drawing.FontStyle]::Regular }))
    $label.TextAlign = [Drawing.ContentAlignment]::MiddleLeft
    $label.Padding = [Windows.Forms.Padding]::new(10,3,10,3)
    if ($script:darkMenu) {
        $label.ForeColor = if ($role -eq 'secondary') { [Drawing.Color]::FromArgb(157,171,192) } else { [Drawing.Color]::FromArgb(235,240,248) }
    }
    [void]$script:menu.Items.Add($label)
    return $label
}
function Add-TrayAction([string]$text) {
    $item = $script:menu.Items.Add($text)
    $item.Padding = [Windows.Forms.Padding]::new(10,5,12,5)
    if ($script:darkMenu) { $item.ForeColor = [Drawing.Color]::FromArgb(235,240,248) }
    return $item
}
function Set-TrayStatus([string]$message,[string]$state,[string]$detail = '') {
    $script:status.Tag = $state
    $script:status.Text = '●  ' + $message
    $script:status.ToolTipText = $detail
    if ($null -ne $script:statusDetail) {
        $script:statusDetail.ToolTipText = $detail
        $lines = @()
        foreach ($part in ($detail -split ';\s*')) {
            $line = ''
            foreach ($word in ($part -split '\s+')) {
                if ($line.Length -gt 0 -and ($line.Length + $word.Length + 1) -gt 39) {
                    $lines += $line
                    $line = $word
                } else {
                    $line = ($line + ' ' + $word).Trim()
                }
            }
            if ($line) { $lines += $line }
        }
        if ($lines.Count -gt 4) { $lines = @($lines[0],$lines[1],$lines[2],($lines[3]+'…')) }
        $script:statusDetail.Text = $lines -join [Environment]::NewLine
        $script:statusDetail.Visible = [bool]$detail
    }
    if ($script:darkMenu) {
        $script:status.ForeColor = switch ($state) {
            'ok' { [Drawing.Color]::FromArgb(73,228,164) }
            'warning' { [Drawing.Color]::FromArgb(255,195,81) }
            default { [Drawing.Color]::FromArgb(122,184,255) }
        }
    } elseif ($script:menuTheme -eq 'light') {
        $script:status.ForeColor = switch ($state) {'ok' {[Drawing.Color]::FromArgb(0,112,83)} 'warning' {[Drawing.Color]::FromArgb(144,82,0)} default {[Drawing.Color]::FromArgb(23,91,173)}}
    }
}

function Show-TrayResult([string]$message, [bool]$ok, [bool]$quiet = $true) {
    if ($ok) { Set-TrayStatus (Tr 'Последняя операция успешна' 'Last operation successful') 'ok' $message }
    else { Set-TrayStatus (Tr 'Требуется проверка' 'Attention required') 'warning' $message }
    $script:tray.Icon = if ($ok) { $script:iconOK } else { $script:iconWarning }
    $script:tray.BalloonTipTitle = $appName
    $script:tray.BalloonTipText = $message
    $script:tray.BalloonTipIcon = if ($ok) { [Windows.Forms.ToolTipIcon]::Info } else { [Windows.Forms.ToolTipIcon]::Warning }
    if (-not $quiet -and -not $script:menu.Visible) { $script:tray.ShowBalloonTip(4000) }
}
function Set-TrayBusy([bool]$busy) {
    $script:checkItem.Enabled = -not $busy
    $script:routeItem.Enabled = -not $busy
    $script:rollbackItem.Enabled = (-not $busy -and $null -eq $script:updateWorker)
    $script:recoverItem.Enabled = -not $busy
    $script:exitItem.Enabled = (-not $busy -and $null -eq $script:updateWorker)
    $script:disableItem.Enabled = -not $busy
    $script:languageItem.Enabled = -not $busy
    $script:proxyInput.Enabled = -not $busy
    $script:saveProxyItem.Enabled = -not $busy
    $script:profileItem.Enabled = -not $busy
}
function Update-NetworkCheck([long]$pending,[long]$now,[bool]$changed,[bool]$enabled,[bool]$busy) {
    if (-not $enabled) { return [pscustomobject]@{due=0; run=$false} }
    if ($changed) { $pending = $now + 5 }
    if ($pending -gt 0 -and $pending -le $now -and -not $busy) { return [pscustomobject]@{due=0; run=$true} }
    return [pscustomobject]@{due=$pending; run=$false}
}
function Initialize-NetworkWatcher {
    $networkSource = @'
using System;
using System.Net.NetworkInformation;
using System.Threading;
using Microsoft.Win32;
public static class GeminiNetworkWatcher {
    private static int pending;
    private static bool started;
    private static void Address(object sender, EventArgs e) { Interlocked.Exchange(ref pending, 1); }
    private static void Availability(object sender, NetworkAvailabilityEventArgs e) { Interlocked.Exchange(ref pending, 1); }
    private static void Power(object sender, PowerModeChangedEventArgs e) {
        if (e.Mode == PowerModes.Resume) Interlocked.Exchange(ref pending, 1);
    }
    public static void Start() {
        if (started) return;
        started = true;
        try { NetworkChange.NetworkAddressChanged += Address; } catch {}
        try { NetworkChange.NetworkAvailabilityChanged += Availability; } catch {}
        try { SystemEvents.PowerModeChanged += Power; } catch {}
    }
    public static bool Consume() { return Interlocked.Exchange(ref pending, 0) != 0; }
    public static void Stop() {
        if (!started) return;
        started = false;
        try { NetworkChange.NetworkAddressChanged -= Address; } catch {}
        try { NetworkChange.NetworkAvailabilityChanged -= Availability; } catch {}
        try { SystemEvents.PowerModeChanged -= Power; } catch {}
        Interlocked.Exchange(ref pending, 0);
    }
}
'@
    if (-not ('GeminiNetworkWatcher' -as [type])) { Add-Type -TypeDefinition $networkSource }
    [GeminiNetworkWatcher]::Start()
}
function Get-WorkerTimeoutAction([string]$action,[double]$elapsed) {
    if ($action -in @('Check','Route') -and $elapsed -ge 50) { return 'terminate_read_only' }
    if ($action -in @('Auto','Recover') -and $elapsed -ge 180) { return 'quarantine' }
    return 'wait'
}

function Start-TrayAction([string]$action) {
    if ($null -ne $script:worker) { return }
    if ($action -eq 'Auto' -and (-not $script:autoEnabled -or $null -ne $script:updateWorker)) { return }
    $script:workerAction = $action
    Set-TrayBusy $true
    if ($action -eq 'Route') { Set-TrayStatus (Tr 'Проверка IP и Google…' 'Checking IP and Google…') 'idle' } elseif ($action -in @('Check','Auto')) { Set-TrayStatus (Tr 'Проверка соединения…' 'Checking connection…') 'idle' (Tr 'Проверяю внешний и внутренний прокси.' 'Checking the upstream and local proxy.') } else { Set-TrayStatus (Tr 'Восстановление…' 'Restoring…') 'idle' (Tr 'Проверяю маршрут и параметры AI Unlocker.' 'Checking the route and AI Unlocker settings.') }
    $script:tray.Icon = $script:iconIdle
    $script:workerResult = Join-Path $env:TEMP ('AGUnlocker-recovery-' + [Guid]::NewGuid().ToString('N') + '.json')
    try {
        $argsLine = '-NoProfile -WindowStyle Hidden -File "' + $installedScript + '" -Mode ' + $action + ' -ResultFile "' + $script:workerResult + '"'
        $startInfo = [Diagnostics.ProcessStartInfo]::new()
        $startInfo.FileName = $windowsPS
        $startInfo.Arguments = $argsLine
        $startInfo.WorkingDirectory = $root
        $startInfo.UseShellExecute = $false
        $startInfo.CreateNoWindow = $true
        $script:workerStarted = [DateTimeOffset]::UtcNow
        $script:workerOvertime = $false
        $script:worker = [Diagnostics.Process]::Start($startInfo)
        if ($null -eq $script:worker) { throw (Tr 'Не удалось запустить операцию.' 'Could not start the operation.') }
        $script:timer.Start()
    } catch {
        $script:worker = $null
        Set-TrayBusy $false
        Show-TrayResult ((Tr 'Не удалось запустить операцию: ' 'Could not start the operation: ') + $_.Exception.Message) $false $true
    }
}

function Refresh-ProxyProfiles {
    $script:lastRouteResults=$null
    $script:profileItem.Text = (Tr 'Профиль прокси: ' 'Proxy profile: ') + $(switch ($script:proxyProfiles.active) { 'karing' {'Karing'} 'hoss' {'Hoss'} default {Tr 'Свой' 'Custom'} })
    foreach ($item in $script:profileItem.DropDownItems) {
        $id = [string]$item.Tag
        $name = switch ($id) { 'karing' {'Karing'} 'hoss' {'Hoss'} default {Tr 'Свой' 'Custom'} }
        $address = $script:proxyProfiles.profiles.$id
        $item.Text = $(if ($id -eq $script:proxyProfiles.active) {'●  '} else {'○  '}) + $name + '  ·  ' + $(if ($address) {$address} else {Tr 'Настроить…' 'Configure…'})
    }
    $script:proxyInput.Text = $upstream
}
function Select-ProxyProfile([string]$id) {
    if ($null -ne $script:worker -or $null -ne $script:updateWorker) { return }
    try {
        $address = $script:proxyProfiles.profiles.$id
        if (-not $address) {
            Add-Type -AssemblyName Microsoft.VisualBasic
            $address = [Microsoft.VisualBasic.Interaction]::InputBox((Tr 'Укажи локальный HTTP/mixed-прокси этого клиента (порт из настроек приложения).' 'Enter this client''s local HTTP/mixed proxy (port from its settings).'), 'Gemini Proxy Fix', '127.0.0.1:')
            if (-not $address) { return }
        }
        [void](Save-ProxyProfile $id $address)
        Refresh-ProxyProfiles
        if($script:dashboard -and -not $script:dashboard.IsDisposed){Update-DashboardRoute $script:dashboard.Tag.routePanel @();Refresh-OpenDashboard}
        Refresh-HealthSummary
        Set-TrayStatus (Tr 'Профиль выбран' 'Profile selected') 'idle' ((Tr 'Выбран ' 'Selected ') + $upstream + (Tr '; восстанови прокси для применения.' '; restore proxy to apply.'))
        $script:tray.Icon = $script:iconIdle
    } catch { Show-TrayResult $_.Exception.Message $false }
}
function Save-ProxyFromMenu {
    try {
        $selected = Save-ProxySelection ([string]$script:proxyInput.Text)
        Refresh-ProxyProfiles
        if($script:dashboard -and -not $script:dashboard.IsDisposed){Update-DashboardRoute $script:dashboard.Tag.routePanel @();Refresh-OpenDashboard}
        Refresh-HealthSummary
        Set-TrayStatus (Tr 'Прокси сохранён' 'Proxy saved') 'idle' ((Tr 'Выбран ' 'Selected ') + $selected + (Tr '; Нажми «Восстановить прокси» для применения.' '; Select Restore proxy to apply it.'))
        $script:tray.Icon = $script:iconIdle
        # Saving settings is a routine action; the menu status is sufficient.
    } catch { Show-TrayResult $_.Exception.Message $false }
}

function New-HelpLabel($parent,[string]$text,[int]$x,[int]$y,[int]$w,[int]$h,[int]$size,[bool]$bold,[Drawing.Color]$color) {
    $label = New-Object Windows.Forms.Label
    $label.Text = $text
    $label.Location = [Drawing.Point]::new($x,$y)
    $label.Size = [Drawing.Size]::new($w,$h)
    $style = if ($bold) { [Drawing.FontStyle]::Bold } else { [Drawing.FontStyle]::Regular }
    $label.Font = [Drawing.Font]::new('Segoe UI',[single]$size,$style)
    $label.ForeColor = $color
    $label.AutoEllipsis = $false
    $parent.Controls.Add($label)
    return $label
}
function New-HelpButton($parent,[string]$text,[int]$x,[int]$y,[int]$w,[int]$h) {
    $button = New-Object Windows.Forms.Button
    $button.Text = $text
    $button.Location = [Drawing.Point]::new($x,$y)
    $button.Size = [Drawing.Size]::new($w,$h)
    $button.Font = [Drawing.Font]::new('Segoe UI',[single]11,[Drawing.FontStyle]::Bold)
    $button.FlatStyle = [Windows.Forms.FlatStyle]::Flat
    $button.FlatAppearance.BorderColor = [Drawing.Color]::FromArgb(58,74,96)
    $button.FlatAppearance.BorderSize = 1
    $button.FlatAppearance.MouseOverBackColor = [Drawing.Color]::FromArgb(49,67,91)
    $button.UseVisualStyleBackColor = $false
    $button.BackColor = [Drawing.Color]::FromArgb(32,44,63)
    $button.ForeColor = [Drawing.Color]::FromArgb(235,240,248)
    $button.Cursor = [Windows.Forms.Cursors]::Hand
    $parent.Controls.Add($button)
    return $button
}
function Show-HelpWindow {
    $ink = [Drawing.Color]::FromArgb(235,240,248)
    $muted = [Drawing.Color]::FromArgb(168,183,204)
    $blue = [Drawing.Color]::FromArgb(104,163,255)
    $pane = [Drawing.Color]::FromArgb(24,34,49)
    $form = New-Object Windows.Forms.Form
    $form.Text = (Tr 'Gemini Proxy Fix | Инструкция' 'Gemini Proxy Fix | Guide')
    $form.Icon = $script:iconIdle
    $form.ClientSize = [Drawing.Size]::new(620,628)
    $form.StartPosition = [Windows.Forms.FormStartPosition]::CenterScreen
    $form.FormBorderStyle = [Windows.Forms.FormBorderStyle]::FixedDialog
    $form.AutoScaleDimensions = [Drawing.SizeF]::new(96,96)
    $form.AutoScaleMode = [Windows.Forms.AutoScaleMode]::Dpi
    $form.MaximizeBox = $false
    $form.MinimizeBox = $false
    $form.ShowInTaskbar = $false
    $form.BackColor = [Drawing.Color]::FromArgb(14,21,32)
    $form.ForeColor = $ink
    $form.AutoScroll = $true
    $pic = New-Object Windows.Forms.PictureBox
    $pic.Location = [Drawing.Point]::new(24,20)
    $pic.Size = [Drawing.Size]::new(48,48)
    $pic.SizeMode = [Windows.Forms.PictureBoxSizeMode]::Zoom
    $pic.Image = $script:iconIdle.ToBitmap()
    $form.Controls.Add($pic)
    [void](New-HelpLabel $form 'Gemini Proxy Fix' 84 19 510 31 18 $true $ink)
    [void](New-HelpLabel $form ((Tr 'ИНСТРУКЦИЯ  ·  ВЕРСИЯ ' 'GUIDE  ·  VERSION ') + $appVersion) 84 53 510 23 10 $false $muted)
    $karingButton = New-HelpButton $form 'Karing' 24 88 278 38
    $hossButton = New-HelpButton $form 'Hoss' 310 88 286 38
    $stepTitles = @()
    $stepBodies = @()
    for ($i=0; $i -lt 3; $i++) {
        $card = New-Object Windows.Forms.Panel
        $card.Location = [Drawing.Point]::new(24,(140 + $i * 90))
        $card.Size = [Drawing.Size]::new(572,82)
        $card.BackColor = $pane
        $form.Controls.Add($card)
        $badge = New-HelpLabel $card ([string]($i+1)) 14 13 34 34 14 $true $blue
        $badge.TextAlign = [Drawing.ContentAlignment]::MiddleCenter
        $badge.BackColor = [Drawing.Color]::FromArgb(37,54,78)
        $stepTitles += (New-HelpLabel $card '' 62 8 495 23 11 $true $ink)
        $stepBodies += (New-HelpLabel $card '' 62 32 495 48 10 $false $muted)
    }
    $common = New-Object Windows.Forms.Panel
    $common.Location = [Drawing.Point]::new(24,414)
    $common.Size = [Drawing.Size]::new(572,78)
    $common.BackColor = $pane
    $form.Controls.Add($common)
    [void](New-HelpLabel $common (Tr 'Проверка и восстановление' 'Check and restore') 16 8 538 23 11 $true $ink)
    [void](New-HelpLabel $common (Tr 'Запусти AI Unlocker → проверь соединение → при необходимости восстанови прокси вручную. HTTP 401 означает доступность API, но не вход в аккаунт.' 'Start AI Unlocker → check the connection → restore the proxy manually if needed. HTTP 401 confirms API reachability, not account sign-in.') 16 32 538 42 10 $false $muted)
    [void](New-HelpLabel $form (Tr '●  Ожидание' '●  Ready') 26 504 176 25 10 $true $blue)
    [void](New-HelpLabel $form (Tr '●  Успех' '●  Success') 211 504 168 25 10 $true ([Drawing.Color]::FromArgb(73,228,164)))
    [void](New-HelpLabel $form (Tr '●  Нужна проверка' '●  Attention required') 392 504 205 25 10 $true ([Drawing.Color]::FromArgb(255,195,81)))
    [void](New-HelpLabel $form (Tr 'Автозапуск при входе в Windows. Автопроверка — по желанию, также при смене сети.' 'Starts at Windows sign-in. Optional checks and repair, also after network changes.') 24 548 444 27 9 $false $muted)
    $upstreamLink = New-HelpButton $form (Tr 'AI Unlocker — GitHub' 'AI Unlocker — GitHub') 24 581 444 34
    $upstreamLink.Add_Click({ Start-Process 'https://github.com/confeden/Antigravity' })
    $close = New-HelpButton $form (Tr 'Закрыть' 'Close') 480 581 116 34
    $close.DialogResult = [Windows.Forms.DialogResult]::OK
    $form.AcceptButton = $close
    $form.CancelButton = $close
    $karingTitles = @((Tr 'Подключись в Karing' 'Connect Karing'), (Tr 'Найди HTTP-порт' 'Find the HTTP port'), (Tr 'Сохрани адрес в меню Fix' 'Save the address in the Fix menu'))
    $karingBodies = @((Tr 'Запусти клиент и включи VPN. Убедись, что локальный HTTP или mixed-прокси активен.' 'Open Karing, connect to the VPN, and make sure its local HTTP or mixed proxy is enabled.'), (Tr 'В твоей конфигурации Karing это 3067. Если порт изменён, используй фактическое значение из настроек.' 'This utility defaults to port 3067. Use the actual HTTP or mixed proxy port from the Karing settings.'), (Tr 'Выбери профиль Karing, укажи 127.0.0.1:3067 (или свой порт) и нажми «Сохранить прокси».' 'Select the Karing profile, enter 127.0.0.1:3067 (or your port), and select Save proxy.'))
    $hossTitles = @((Tr 'Подключись в Hoss' 'Connect Hoss'), (Tr 'Уточни фактический порт' 'Find the actual port'), (Tr 'Сохрани адрес в меню Fix' 'Save the address in the Fix menu'))
    $hossBodies = @((Tr 'Запусти Hoss и включи VPN. Найди настройки локального HTTP/mixed-прокси.' 'Open Hoss, connect to the VPN, and locate its local HTTP or mixed proxy settings.'), (Tr 'Номер порта зависит от Hoss. SOCKS-only или TUN без локального HTTP-прокси не подойдёт.' 'The port depends on the Hoss configuration. SOCKS-only or TUN mode without a local HTTP proxy is not supported.'), (Tr 'Выбери профиль Hoss, укажи его HTTP/mixed-порт и нажми «Сохранить прокси».' 'Select the Hoss profile, enter its actual HTTP/mixed port, and select Save proxy.'))
    $setClient = {
        param([string]$client)
        $active = [Drawing.Color]::FromArgb(48,112,210)
        $inactive = [Drawing.Color]::FromArgb(32,44,63)
        if ($client -eq 'Karing') {
            $karingButton.BackColor = $active; $hossButton.BackColor = $inactive
            $stepTitles[0].Text = $karingTitles[0]
            $stepBodies[0].Text = $karingBodies[0]
            $stepTitles[1].Text = $karingTitles[1]
            $stepBodies[1].Text = $karingBodies[1]
            $stepTitles[2].Text = $karingTitles[2]
            $stepBodies[2].Text = $karingBodies[2]
        } else {
            $hossButton.BackColor = $active; $karingButton.BackColor = $inactive
            $stepTitles[0].Text = $hossTitles[0]
            $stepBodies[0].Text = $hossBodies[0]
            $stepTitles[1].Text = $hossTitles[1]
            $stepBodies[1].Text = $hossBodies[1]
            $stepTitles[2].Text = $hossTitles[2]
            $stepBodies[2].Text = $hossBodies[2]
        }
    }.GetNewClosure()
    $karingButton.Add_Click({ & $setClient 'Karing' }.GetNewClosure())
    $hossButton.Add_Click({ & $setClient 'Hoss' }.GetNewClosure())
    & $setClient 'Karing'
    try { Apply-WindowTheme $form; [void]$form.ShowDialog() }
    finally { $pic.Image.Dispose(); $form.Dispose() }
}


function Format-HealthTime([long]$timestamp, [bool]$short = $false) {
    if ($timestamp -le 0) { return '—' }
    try {
        $date = [DateTimeOffset]::FromUnixTimeSeconds($timestamp).LocalDateTime
        if ($short) { return $date.ToString('HH:mm:ss') }
        return $date.ToString('dd.MM.yyyy HH:mm')
    } catch { return '—' }
}
function Format-ProbeDetails([int]$code, $ms) {
    if ($code -le 0) { return (Tr 'Нет ответа HTTP' 'No HTTP response') }
    $text = 'HTTP ' + $code
    if ($null -ne $ms) { $text += ('  ·  ' + $ms + ' ms') }
    return $text
}
function Refresh-HealthSummary {
    $health = Read-HealthState
    if ($health.lastCheckAt -gt 0 -and $health.lastDiagnostic.upstreamAddress -eq $upstream) {
        $script:lastCheckLabel.Text = (Tr 'Проверка: ' 'Last check: ') + (Format-HealthTime $health.lastCheckAt $true)
        if ($health.lastDiagnostic.googleOk -and $null -ne $health.lastDiagnostic.googleMs) {
            $script:lastCheckLabel.Text += ('  ·  ' + $health.lastDiagnostic.googleMs + ' ms')
        }
        $script:lastCheckLabel.Visible = $true
    } else { $script:lastCheckLabel.Visible = $false }
}
function Add-DiagnosticCard($form,[int]$y,[string]$title,[string]$detail,[string]$status,[string]$kind) {
    $panel = New-Object Windows.Forms.Panel
    $panel.Location = [Drawing.Point]::new(24,$y)
    $panel.Size = [Drawing.Size]::new(572,73)
    $panel.BackColor = [Drawing.Color]::FromArgb(24,34,49)
    $form.Controls.Add($panel)
    $ink = [Drawing.Color]::FromArgb(235,240,248)
    $muted = [Drawing.Color]::FromArgb(168,183,204)
    $color = switch ($kind) {
        'ok' { [Drawing.Color]::FromArgb(73,228,164) }
        'warning' { [Drawing.Color]::FromArgb(255,195,81) }
        default { $muted }
    }
    [void](New-HelpLabel $panel $title 16 9 388 24 11 $true $ink)
    [void](New-HelpLabel $panel ('●  ' + $status) 414 10 142 24 10 $true $color)
    [void](New-HelpLabel $panel $detail 16 34 540 34 10 $false $muted)
}
function Show-DiagnosticsWindow {
    $health = Read-HealthState
    $d = $health.lastDiagnostic
    $ink = [Drawing.Color]::FromArgb(235,240,248)
    $muted = [Drawing.Color]::FromArgb(168,183,204)
    $form = New-Object Windows.Forms.Form
    $form.Text = (Tr 'Gemini Proxy Fix | Диагностика' 'Gemini Proxy Fix | Diagnostics')
    $form.Icon = $script:iconIdle
    $form.ClientSize = [Drawing.Size]::new(620,705)
    $form.StartPosition = [Windows.Forms.FormStartPosition]::CenterScreen
    $form.FormBorderStyle = [Windows.Forms.FormBorderStyle]::FixedDialog
    $form.AutoScaleDimensions = [Drawing.SizeF]::new(96,96)
    $form.AutoScaleMode = [Windows.Forms.AutoScaleMode]::Dpi
    $form.MaximizeBox = $false; $form.MinimizeBox = $false
    $form.ShowInTaskbar = $false; $form.AutoScroll = $true
    $form.BackColor = [Drawing.Color]::FromArgb(14,21,32)
    $form.ForeColor = $ink
    [void](New-HelpLabel $form (Tr 'Диагностика и статистика' 'Diagnostics and statistics') 24 18 568 32 18 $true $ink)
    [void](New-HelpLabel $form ((Tr 'Снимок последней проверки: ' 'Latest check snapshot: ') + (Format-HealthTime $health.lastCheckAt)) 24 53 572 23 10 $false $muted)
    $notChecked = Tr 'Не проверено' 'Not checked'
    $okText = Tr 'Доступен' 'Reachable'
    $badText = Tr 'Нет связи' 'Unreachable'
    if ($d -and $d.state -ne 'config') {
        $externalDetail = $d.upstreamAddress + '  ·  ' + (Format-ProbeDetails $d.upstreamCode $d.upstreamMs)
        $externalDetail += if ($d.upstreamListener) { (Tr '  ·  порт слушает' '  ·  listening') } else { '' }
        Add-DiagnosticCard $form 83 (Tr 'Внешний HTTP-прокси (VPN)' 'Upstream HTTP proxy (VPN)') $externalDetail $(if ($d.upstreamOk) {$okText}else{$badText}) $(if ($d.upstreamOk){'ok'}else{'warning'})
        $service = switch ($d.serviceState) {
            'Running' { Tr 'служба запущена' 'service running' }
            'Ready' { Tr 'служба остановлена' 'service stopped' }
            'Missing' { Tr 'служба не найдена' 'service not found' }
            default { [string]$d.serviceState }
        }
        $agDetail = $service + (Tr '  ·  порт 53129: ' '  ·  port 53129: ') + $(if ($d.agListener) { Tr 'слушает' 'listening' } else { Tr 'не слушает' 'not listening' })
        if ($null -ne $d.configurationMatches -and -not $d.configurationMatches) { $agDetail += (Tr '  ·  другой маршрут' '  ·  route mismatch') }
        $agOk = $d.agListener -and ($d.configurationMatches -ne $false)
        Add-DiagnosticCard $form 163 'AI Unlocker DNS' $agDetail $(if ($agOk){Tr 'Готов' 'Ready'}else{Tr 'Проверить' 'Attention'}) $(if ($agOk){'ok'}else{'warning'})
        $apiDetail = if ($d.agListener) { Format-ProbeDetails $d.googleCode $d.googleMs } else { Tr 'Проверка пропущена: нет локального слушателя.' 'Skipped: no local listener.' }
        Add-DiagnosticCard $form 243 'Google Gemini API' $apiDetail $(if ($d.googleOk){$okText}elseif($d.agListener){$badText}else{$notChecked}) $(if($d.googleOk){'ok'}elseif($d.agListener){'warning'}else{'idle'})
    } else {
        Add-DiagnosticCard $form 83 (Tr 'Внешний HTTP-прокси (VPN)' 'Upstream HTTP proxy (VPN)') $upstream $notChecked 'idle'
        Add-DiagnosticCard $form 163 'AI Unlocker DNS' '127.0.0.1:53129' $notChecked 'idle'
        Add-DiagnosticCard $form 243 'Google Gemini API' (Tr 'Сначала проверь соединение.' 'Check the connection first.') $notChecked 'idle'
    }
    [void](New-HelpLabel $form (Tr 'Статистика на этом ПК' 'Statistics on this PC') 24 332 572 28 12 $true $ink)
    [void](New-HelpLabel $form ((Tr 'Проверок: ' 'Checks: ') + $health.checks) 24 366 278 26 11 $true $ink)
    [void](New-HelpLabel $form ((Tr 'Сбоев: ' 'Outages: ') + $health.outages) 312 366 284 26 11 $true $ink)
    [void](New-HelpLabel $form ((Tr 'Попыток восстановления: ' 'Repair attempts: ') + $health.repairAttempts) 24 396 278 25 10 $false $muted)
    [void](New-HelpLabel $form ((Tr 'Сбоев устранено: ' 'Outages repaired: ') + $health.successfulRecoveries) 312 396 284 25 10 $false $muted)
    [void](New-HelpLabel $form ((Tr 'Последний сбой: ' 'Last outage: ') + (Format-HealthTime $health.lastFailureAt)) 24 426 572 24 10 $false $muted)
    [void](New-HelpLabel $form ((Tr 'Последнее восстановление: ' 'Last repair: ') + (Format-HealthTime $health.lastRecoveryAt)) 24 450 572 24 10 $false $muted)
    $retry = if ($script:autoEnabled -and $health.nextRepairAt -gt [DateTimeOffset]::UtcNow.ToUnixTimeSeconds()) {
        (Tr 'Следующая попытка не ранее: ' 'Next repair no earlier than: ') + (Format-HealthTime $health.nextRepairAt)
    } elseif ($script:autoEnabled) { Tr 'Автопроверка каждую минуту; восстановление по необходимости.' 'Automatic checks every minute; repairs when needed.' }
    else { Tr 'Автопроверка выключена.' 'Automatic checks are off.' }
    [void](New-HelpLabel $form $retry 24 477 572 38 10 $false $muted)
    $compat = if ($d.compatibility -eq 'compatible') { Tr 'Совместимость: формат настроек подтверждён' 'Compatibility: settings schema recognized' } elseif ($d.compatibility -in @('unknown_schema','unreadable')) { Tr 'Совместимость: восстановление заблокировано' 'Compatibility: repair blocked' } else { Tr 'Совместимость: ещё не проверена' 'Compatibility: not yet checked' }
    [void](New-HelpLabel $form $compat 24 515 572 26 10 $true $ink)
    $owners = @($d.portOwners | Where-Object { $_ } | Select-Object -First 5 | ForEach-Object { "$($_.port): $($_.name) (PID $($_.pid))" }) -join '; '
    if (-not $owners) { $owners = Tr 'Нет сведений о слушателях.' 'No listener ownership data.' }
    [void](New-HelpLabel $form $owners 24 543 572 42 10 $false $muted)
    [void](New-HelpLabel $form ((Tr 'Что делать: ' 'Next step: ') + (Get-NextAction $d)) 24 590 572 54 10 $true $ink)
    [void](New-HelpLabel $form (Tr 'ms — время HTTP-запроса, не ICMP ping. 401 ≠ вход в аккаунт.' 'ms is HTTP request time, not ICMP ping. 401 does not prove sign-in.') 24 658 440 36 9 $false $muted)
    $close = New-HelpButton $form (Tr 'Закрыть' 'Close') 480 654 116 34
    $close.DialogResult = [Windows.Forms.DialogResult]::OK
    $form.AcceptButton = $close; $form.CancelButton = $close
    try { Apply-WindowTheme $form; [void]$form.ShowDialog() } finally { $form.Dispose() }
}

function Export-RedactedDiagnostics {
    $report = New-RedactedReport (Read-HealthState) $appVersion
    $dialog = New-Object Windows.Forms.SaveFileDialog
    $dialog.Filter = 'JSON (*.json)|*.json'
    $dialog.FileName = 'gemini-proxy-fix-diagnostics.json'
    $dialog.OverwritePrompt = $true
    try {
        if ($dialog.ShowDialog() -ne [Windows.Forms.DialogResult]::OK) { return }
        [IO.File]::WriteAllText($dialog.FileName,($report | ConvertTo-Json -Depth 5),$utf8)
        Set-TrayStatus (Tr 'Отчёт сохранён' 'Report saved') 'idle' (Tr 'Без IP, имён процессов, путей, журналов и токенов.' 'No IPs, process names, file paths, logs or tokens.')
    } finally { $dialog.Dispose() }
}
function New-RouteCopyButton($form,[string]$display,[string]$value,[string]$tip,[int]$x,[int]$y,[int]$w,[int]$h,$tooltip) {
    $button = New-HelpButton $form $display $x $y $w $h
    $button.Tag = $value
    $button.Enabled = [bool]$value
    $tooltip.SetToolTip($button,$tip)
    $button.Add_Click({param($sender,$e) if ($sender.Tag) { try { [Windows.Forms.Clipboard]::SetText([string]$sender.Tag) } catch { Show-Message (Tr 'Не удалось скопировать.' 'Could not copy.') $true } } })
    return $button
}
function New-CountryFlagImage([string]$code) {
    if ($code -notin @('US','FI','RU','DE','NL','FR','SE')) { return $null }
    $bmp = [Drawing.Bitmap]::new(48,30)
    $g=[Drawing.Graphics]::FromImage($bmp)
    $white=[Drawing.Brushes]::White; $red=[Drawing.Brushes]::Red; $blue=[Drawing.Brushes]::RoyalBlue
    try {
        $g.Clear([Drawing.Color]::White)
        switch ($code) {
            'US' {
                $r=[Drawing.SolidBrush]::new([Drawing.Color]::FromArgb(178,34,52))
                $b=[Drawing.SolidBrush]::new([Drawing.Color]::FromArgb(60,59,110))
                try {
                    for ($j=0;$j -lt 13;$j+=2) { $g.FillRectangle($r,0,[int][Math]::Round($j*30/13),48,[int]([Math]::Round(($j+1)*30/13)-[Math]::Round($j*30/13))) }
                    $g.FillRectangle($b,0,0,20,16)
                    for ($row=0;$row -lt 9;$row++) {
                        $n=if ($row%2 -eq 0) {6} else {5}
                        for ($col=0;$col -lt $n;$col++) { $g.FillEllipse($white,[single](1.5+$col*3.1+(6-$n)*1.5),[single](.6+$row*1.75),1.2,1.2) }
                    }
                } finally { $r.Dispose();$b.Dispose() }
            }
            'FI' { $g.FillRectangle($blue,14,0,8,30); $g.FillRectangle($blue,0,11,48,8) }
            'RU' { $g.FillRectangle($blue,0,10,48,10); $g.FillRectangle($red,0,20,48,10) }
            'DE' { $g.FillRectangle([Drawing.Brushes]::Black,0,0,48,10);$g.FillRectangle($red,0,10,48,10);$g.FillRectangle([Drawing.Brushes]::Gold,0,20,48,10) }
            'NL' { $g.FillRectangle($red,0,0,48,10);$g.FillRectangle($blue,0,20,48,10) }
            'FR' { $g.FillRectangle($blue,0,0,16,30);$g.FillRectangle($red,32,0,16,30) }
            'SE' { $g.Clear([Drawing.Color]::RoyalBlue);$g.FillRectangle([Drawing.Brushes]::Gold,14,0,7,30);$g.FillRectangle([Drawing.Brushes]::Gold,0,12,48,7) }
        }
        return $bmp
    } finally { $g.Dispose() }
}
function Show-RouteWindow($routes) {
    $form = New-Object Windows.Forms.Form
    $form.Text = Tr 'Gemini Proxy Fix | Маршрут' 'Gemini Proxy Fix | Route'
    $form.Icon=$script:iconIdle
    $form.ClientSize=[Drawing.Size]::new(620,360)
    $form.AutoScaleDimensions=[Drawing.SizeF]::new(96,96)
    $form.AutoScaleMode=[Windows.Forms.AutoScaleMode]::Dpi
    $form.StartPosition='CenterScreen'; $form.FormBorderStyle='FixedDialog'
    $form.MinimizeBox=$false; $form.MaximizeBox=$false; $form.AutoScroll=$true
    $form.ShowInTaskbar=$false; $form.BackColor=[Drawing.Color]::FromArgb(14,21,32)
    $ink=[Drawing.Color]::FromArgb(235,240,248); $muted=[Drawing.Color]::FromArgb(168,183,204)
    $form.ForeColor=$ink
    [void](New-HelpLabel $form (Tr 'IP, страна и задержка Google' 'IP, country and Google latency') 24 18 572 32 18 $true $ink)
    [void](New-HelpLabel $form (Tr 'Нажми IP или флаг, чтобы скопировать.' 'Click an IP or flag to copy it.') 24 54 572 22 10 $false $muted)
    $tooltip=New-Object Windows.Forms.ToolTip
    $i=0
    foreach ($row in $routes) {
        $y=82+$i*94; $i++
        $name=if ($row.name -eq 'upstream') { Tr 'Внешний HTTP-прокси' 'Upstream HTTP proxy' } else {'AI Unlocker'}
        [void](New-HelpLabel $form $name 24 $y 572 22 11 $true $ink)
        $country=Get-CountryName ([string]$row.country)
        $flag=Get-CountryFlag ([string]$row.country)
        $countryValue=if ($row.country) {$country} else {''}
        $flagButton=New-RouteCopyButton $form $flag $countryValue $country 24 ($y+25) 58 36 $tooltip
        $flagButton.Font=[Drawing.Font]::new('Segoe UI Emoji',14)
        $image=New-CountryFlagImage ([string]$row.country)
        if ($image) { $flagButton.Text=''; $flagButton.Image=$image; $flagButton.Add_Disposed({param($sender,$e) if($sender.Image){$sender.Image.Dispose()}}) }
        $ipText=if ($row.ip) {[string]$row.ip} else {Tr 'IP недоступен' 'IP unavailable'}
        $ipButton=New-RouteCopyButton $form $ipText ([string]$row.ip) (Tr 'Копировать IP' 'Copy IP') 90 ($y+25) 320 36 $tooltip
        $ipButton.Font=[Drawing.Font]::new('Segoe UI',9)
        $latency=if ($null -ne $row.googleMs) { "$($row.googleMs) ms · HTTP $($row.googleCode)" } else { Tr 'Google: нет ответа' 'Google: no response' }
        [void](New-HelpLabel $form $latency 422 ($y+30) 174 40 10 $true $ink)
    }
    [void](New-HelpLabel $form (Tr 'IP/страна — запрос Cloudflare, не доказательство маршрута Gemini при раздельной маршрутизации. Задержка — HTTP Google API, не ICMP ping.' 'IP/country comes from a Cloudflare request, not proof of Gemini routing with split tunneling. Latency is Google API HTTP time, not ICMP ping.') 24 274 572 44 9 $false $muted)
    $close=New-HelpButton $form (Tr 'Закрыть' 'Close') 480 320 116 32
    $close.DialogResult='OK'; $form.CancelButton=$close
    try { Apply-WindowTheme $form; [void]$form.ShowDialog() }
    finally { $tooltip.Dispose(); $form.Dispose() }
}

function Get-HistoryReason([string]$state) {
    switch ($state) {
        'upstream' { Tr 'VPN-прокси недоступен' 'Upstream unavailable' }
        'service' { Tr 'AI Unlocker недоступен' 'AI Unlocker unavailable' }
        'api' { Tr 'Gemini API недоступен' 'Gemini API unavailable' }
        'mismatch' { Tr 'Другой маршрут' 'Route mismatch' }
        'config' { Tr 'Настройки прокси' 'Proxy configuration' }
        'compatibility' { Tr 'Несовместимые настройки AI Unlocker' 'AI Unlocker settings incompatible' }
        'conflict' { Tr 'Конфликт порта' 'Port conflict' }
        'healthy' { Tr 'Доступно' 'Reachable' }
        default { Tr 'Не определено' 'Unknown' }
    }
}
function Add-HistoryBar($panel,$tooltip,[int]$x,[int]$width,[int]$height,[Drawing.Color]$color,[string]$detail) {
    $bar = New-Object Windows.Forms.Panel
    $bar.Location = [Drawing.Point]::new($x,($panel.Height-$height))
    $bar.Size = [Drawing.Size]::new($width,[Math]::Max(2,$height))
    $bar.BackColor = $color
    $panel.Controls.Add($bar)
    $tooltip.SetToolTip($bar,$detail)
}
function Update-HistoryView($form,[int]$hours) {
    $view = $form.Tag
    $now = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds()
    $samples = @(Read-HistorySamples $now $hours)
    $buckets = @(Get-HistoryBuckets $samples $now $hours)
    foreach ($panel in @($view.availability,$view.latency)) {
        foreach ($control in @($panel.Controls)) { $view.tooltip.SetToolTip($control,''); $control.Dispose() }
        $panel.Controls.Clear()
    }
    $green = [Drawing.Color]::FromArgb(73,228,164)
    $blue = [Drawing.Color]::FromArgb(111,178,255)
    $red = [Drawing.Color]::FromArgb(247,112,108)
    $gray = [Drawing.Color]::FromArgb(70,85,105)
    if ((Get-WindowsTheme) -ne 'dark') { $green=[Drawing.Color]::FromArgb(0,128,90);$red=[Drawing.Color]::FromArgb(185,45,50);$blue=[Drawing.Color]::FromArgb(35,105,195);$gray=[Drawing.Color]::FromArgb(157,165,178) }
    $maxMs = [double]100
    foreach ($b in $buckets) { if ($b.latency -gt $maxMs) { $maxMs = [double]$b.latency } }
    $maxMs = [Math]::Ceiling($maxMs/100)*100
    $step = [int][Math]::Floor($view.availability.Width/$buckets.Count)
    $width = [Math]::Max(4,$step-3)
    $total = 0; $healthy = 0
    for ($i=0;$i -lt $buckets.Count;$i++) {
        $b = $buckets[$i]
        $x = $i*$step
        $label = Format-HealthTime $b.at
        $total += $b.total; $healthy += $b.healthy
        if ($b.total) {
            $detail = "$label  |  $($b.availability)%  ($($b.healthy)/$($b.total))"
            Add-HistoryBar $view.availability $view.tooltip $x $width $view.availability.Height $red $detail
            if ($b.healthy) {
                $h = [int][Math]::Max(2,[Math]::Round($view.availability.Height*$b.availability/100))
                Add-HistoryBar $view.availability $view.tooltip $x $width $h $green $detail
                $view.availability.Controls[$view.availability.Controls.Count-1].BringToFront()
            }
        } else { Add-HistoryBar $view.availability $view.tooltip $x $width 3 $gray (Tr "Нет измерений: $label" "No samples: $label") }
        if ($null -ne $b.latency) {
            $h = [int][Math]::Max(2,[Math]::Round($view.latency.Height*$b.latency/$maxMs))
            Add-HistoryBar $view.latency $view.tooltip $x $width $h $blue "$label  |  $($b.latency) ms"
        } else { Add-HistoryBar $view.latency $view.tooltip $x $width 3 $gray (Tr "Нет измерений: $label" "No samples: $label") }
    }
    $view.summary.Text = if ($total) { (Tr 'Успешных проверок: ' 'Successful checks: ') + ('{0:0.0}% · {1}/{2}' -f (100.0*$healthy/$total),$healthy,$total) } else { Tr 'Нет данных за выбранный период. История собирается с версии 1.9.2.' 'No samples for this period. History starts in version 1.9.2.' }
    $view.scale.Text = (Tr 'Задержка успешных запросов · шкала 0–' 'Successful HTTP latency · scale 0–') + $maxMs + ' ms'
    $view.period.Text = (Format-HealthTime ($now-$hours*3600)) + '   →   ' + (Format-HealthTime $now)
    $view.reasons.Items.Clear()
    $failures = @($samples | Where-Object {$_.state -ne 'healthy'} | Sort-Object at -Descending)
    foreach ($f in @($failures | Select-Object -First 60)) {
        $line = (Format-HealthTime $f.at) + '  ·  ' + (Get-HistoryReason $f.state)
        if ($f.repaired) { $line += (Tr ' → восстановлено' ' → repaired') }
        elseif ($f.final -ne $f.state) { $line += ' → ' + (Get-HistoryReason $f.final) }
        [void]$view.reasons.Items.Add($line)
    }
    if (-not $failures.Count) { [void]$view.reasons.Items.Add((Tr 'Сбои не зафиксированы.' 'No recorded failures.')) }
    $view.reasonTitle.Text = (Tr 'Неуспешные проверки: ' 'Failed checks: ') + $failures.Count + (Tr ' · последние 60' ' · latest 60')
}
function Show-HistoryWindow {
    $form = New-Object Windows.Forms.Form
    $form.Text = Tr 'Gemini Proxy Fix | История стабильности' 'Gemini Proxy Fix | Stability history'
    $form.Icon = $script:iconIdle
    $form.ClientSize = [Drawing.Size]::new(700,600)
    $form.StartPosition = [Windows.Forms.FormStartPosition]::CenterScreen
    $form.FormBorderStyle = [Windows.Forms.FormBorderStyle]::FixedDialog
    $form.AutoScaleDimensions = [Drawing.SizeF]::new(96,96)
    $form.AutoScaleMode = [Windows.Forms.AutoScaleMode]::Dpi
    $form.MaximizeBox = $false; $form.MinimizeBox = $false
    $form.ShowInTaskbar = $false; $form.AutoScroll = $true
    $form.BackColor = [Drawing.Color]::FromArgb(14,21,32)
    $ink = [Drawing.Color]::FromArgb(235,240,248)
    $muted = [Drawing.Color]::FromArgb(168,183,204)
    $form.ForeColor = $ink
    [void](New-HelpLabel $form (Tr 'История стабильности' 'Stability history') 24 18 450 36 18 $true $ink)
    $dayButton = New-HelpButton $form (Tr '24 часа' '24 hours') 456 20 102 32
    $weekButton = New-HelpButton $form (Tr '7 дней' '7 days') 566 20 110 32
    $summary = New-HelpLabel $form '' 24 64 652 30 11 $true $ink
    $period = New-HelpLabel $form '' 24 96 652 24 10 $false $muted
    [void](New-HelpLabel $form (Tr 'Доступность по проверкам · зелёный / красный / нет данных' 'Availability by samples · green / red / no data') 24 124 652 24 10 $true $muted)
    $availability = New-Object Windows.Forms.Panel
    $availability.Location = [Drawing.Point]::new(24,152)
    $availability.Size = [Drawing.Size]::new(652,80)
    $availability.BackColor = [Drawing.Color]::FromArgb(24,34,49)
    $form.Controls.Add($availability)
    $scale = New-HelpLabel $form '' 24 246 652 24 10 $true $muted
    $latency = New-Object Windows.Forms.Panel
    $latency.Location = [Drawing.Point]::new(24,274)
    $latency.Size = [Drawing.Size]::new(652,80)
    $latency.BackColor = $availability.BackColor
    $form.Controls.Add($latency)
    $reasonTitle = New-HelpLabel $form '' 24 366 652 24 11 $true $ink
    $reasons = New-Object Windows.Forms.ListBox
    $reasons.Location = [Drawing.Point]::new(24,396)
    $reasons.Size = [Drawing.Size]::new(652,134)
    $reasons.BackColor = $availability.BackColor; $reasons.ForeColor = $ink
    $reasons.Font = [Drawing.Font]::new('Segoe UI',10)
    $form.Controls.Add($reasons)
    [void](New-HelpLabel $form (Tr 'Данные только на этом ПК. Пробелы — без измерений, не время простоя.' 'Local samples only. Gaps mean no checks, not downtime.') 24 544 510 40 9 $false $muted)
    $close = New-HelpButton $form (Tr 'Закрыть' 'Close') 566 544 110 34
    $close.DialogResult = [Windows.Forms.DialogResult]::OK
    $form.CancelButton = $close
    $tooltip = New-Object Windows.Forms.ToolTip
    $form.Tag = [pscustomobject]@{availability=$availability;latency=$latency;summary=$summary;scale=$scale;period=$period;reasons=$reasons;reasonTitle=$reasonTitle;tooltip=$tooltip}
    $dayButton.Add_Click({param($sender,$e) Update-HistoryView ($sender.FindForm()) 24})
    $weekButton.Add_Click({param($sender,$e) Update-HistoryView ($sender.FindForm()) 168})
    try { Update-HistoryView $form 24; Apply-WindowTheme $form; [void]$form.ShowDialog() }
    finally { $tooltip.Dispose(); $form.Dispose() }
}

function Initialize-DashboardHistory($form) {
    $ink = [Drawing.Color]::FromArgb(235,240,248)
    $muted = [Drawing.Color]::FromArgb(168,183,204)
    $form.ForeColor = $ink
    [void](New-HelpLabel $form (Tr 'История стабильности' 'Stability history') 24 18 450 36 18 $true $ink)
    $dayButton = New-HelpButton $form (Tr '24 часа' '24 hours') 456 20 102 32
    $weekButton = New-HelpButton $form (Tr '7 дней' '7 days') 566 20 110 32
    $summary = New-HelpLabel $form '' 24 64 652 30 11 $true $ink
    $period = New-HelpLabel $form '' 24 96 652 24 10 $false $muted
    [void](New-HelpLabel $form (Tr 'Доступность по проверкам · зелёный / красный / нет данных' 'Availability by samples · green / red / no data') 24 124 652 24 10 $true $muted)
    $availability = New-Object Windows.Forms.Panel
    $availability.Location = [Drawing.Point]::new(24,152)
    $availability.Size = [Drawing.Size]::new(652,80)
    $availability.BackColor = [Drawing.Color]::FromArgb(24,34,49)
    $form.Controls.Add($availability)
    $scale = New-HelpLabel $form '' 24 246 652 24 10 $true $muted
    $latency = New-Object Windows.Forms.Panel
    $latency.Location = [Drawing.Point]::new(24,274)
    $latency.Size = [Drawing.Size]::new(652,80)
    $latency.BackColor = $availability.BackColor
    $form.Controls.Add($latency)
    $reasonTitle = New-HelpLabel $form '' 24 366 652 24 11 $true $ink
    $reasons = New-Object Windows.Forms.ListBox
    $reasons.Location = [Drawing.Point]::new(24,396)
    $reasons.Size = [Drawing.Size]::new(652,134)
    $reasons.BackColor = $availability.BackColor; $reasons.ForeColor = $ink
    $reasons.Font = [Drawing.Font]::new('Segoe UI',10)
    $form.Controls.Add($reasons)
    [void](New-HelpLabel $form (Tr 'Данные только на этом ПК. Пробелы — без измерений, не время простоя.' 'Local samples only. Gaps mean no checks, not downtime.') 24 544 510 40 9 $false $muted)
    $tooltip = New-Object Windows.Forms.ToolTip
    $form.Tag = [pscustomobject]@{availability=$availability;latency=$latency;summary=$summary;scale=$scale;period=$period;reasons=$reasons;reasonTitle=$reasonTitle;tooltip=$tooltip;hours=24}
    $dayButton.Add_Click({param($sender,$e) $sender.Parent.Tag.hours=24; Update-HistoryView ($sender.Parent) 24})
    $weekButton.Add_Click({param($sender,$e) $sender.Parent.Tag.hours=168; Update-HistoryView ($sender.Parent) 168})
    $form.Add_Disposed({param($sender,$e) $sender.Tag.tooltip.Dispose()})
    Update-HistoryView $form 24
}

function Get-FilteredEvents([string]$kind) {
    $lines=@()
    foreach ($name in @('proxy-recovery.previous.log','proxy-recovery.log')) {
        $path=Join-Path $root $name
        if (Test-Path -LiteralPath $path) { $lines+=@(Get-Content -LiteralPath $path -Encoding UTF8 -Tail 250 -ErrorAction SilentlyContinue) }
    }
    for ($i=$lines.Count-1;$i -ge 0;$i--) {
        $line=[string]$lines[$i]
        $category=if ($line -match '\[(error|repair|check|update)\]') {$Matches[1]} elseif ($line -match 'Update:') {'update'} elseif ($line -match 'Recovery error:') {'error'} elseif ($line -match 'Recover:|Restarting DNS task|Restored local upstream') {'repair'} else {'check'}
        if ($kind -eq 'all' -or $kind -eq $category) { $line }
    }
}
function Format-Duration([long]$seconds) {
    if ($seconds -lt 0) { return '—' }
    $span=[TimeSpan]::FromSeconds([Math]::Min($seconds,315360000))
    return ('{0:0}h {1:00}m {2:00}s' -f [Math]::Floor($span.TotalHours),$span.Minutes,$span.Seconds)
}
function Update-DashboardStatus($page) {
    $health=Read-HealthState; $d=$health.lastDiagnostic
    $v=$page.Tag
    $v.status.Text= (Tr 'Состояние: ' 'Status: ')+(Get-HistoryReason ([string]$d.state))
    $v.check.Text=(Tr 'Последняя проверка: ' 'Last check: ')+(Format-HealthTime $health.lastCheckAt)
    $v.upstream.Text=(Tr 'Внешний прокси: ' 'Upstream: ')+$upstream+'  ·  '+$(if ($d) {Format-ProbeDetails $d.upstreamCode $d.upstreamMs} else {'—'})
    $v.service.Text='AI Unlocker: '+$(if($d){$d.serviceState+' · '+(Tr 'порт 53129: ' 'port 53129: ')+$d.agListener}else{'—'})
    $v.google.Text='Google API: '+$(if($d){Format-ProbeDetails $d.googleCode $d.googleMs}else{'—'})
    $v.recommendation.Text=(Tr 'Рекомендация: ' 'Next step: ')+(Get-NextAction $d)
    $v.compat.Text=(Tr 'Совместимость: ' 'Compatibility: ')+$(if($d.compatibility){$d.compatibility}else{'—'})
    $v.owners.Text=@($d.portOwners | Where-Object {$_} | Select-Object -First 5 | ForEach-Object {"$($_.port): $($_.name) (PID $($_.pid))"}) -join '; '
    $v.stats.Text=(Tr 'Проверок / сбоев / восстановлений: ' 'Checks / outages / recoveries: ')+"$($health.checks) / $($health.outages) / $($health.successfulRecoveries)"
    $v.duration.Text=if ($health.closedOutages) {(Tr 'Последний сбой (между измерениями): ' 'Last outage (observed interval): ')+(Format-Duration $health.lastOutageSeconds)} else {Tr 'Длительность: ещё нет подтверждённых интервалов.' 'Duration: no completed observed intervals yet.'}
    $v.current.Text=if ($health.outageStartedAt -gt 0) {(Tr 'Сбой обнаружен: ' 'Outage first observed: ')+(Format-HealthTime $health.outageStartedAt)} else {Tr 'Активный сбой не зафиксирован.' 'No active recorded outage.'}
    $count=@(Get-AutoRepairBudget $health.autoRepairTimes ([DateTimeOffset]::UtcNow.ToUnixTimeSeconds())).Count
    $v.budget.Text=(Tr 'Автовосстановления за час: ' 'Automatic repairs in last hour: ')+$count+'/3'
    $v.avg.Text=if($health.closedOutages){(Tr 'Средний наблюдаемый интервал: ' 'Mean observed interval: ')+(Format-Duration ([long]($health.totalOutageSeconds/$health.closedOutages)))}else{''}
}
function Update-DashboardRoute($panel,$routes) {
    foreach ($control in @($panel.Controls)) {$control.Dispose()}
    $panel.Controls.Clear()
    $ink=[Drawing.Color]::FromArgb(235,240,248);$muted=[Drawing.Color]::FromArgb(168,183,204)
    if (-not $routes) { [void](New-HelpLabel $panel (Tr 'Нажми «Проверить IP и Google». Проверка выполняется только по запросу.' 'Select Check IP and Google. This check runs on demand only.') 12 12 630 60 12 $false $ink); Apply-WindowTheme $panel; return }
    $i=0
    foreach ($row in $routes) {
        $y=12+$i*106;$i++
        $name=if($row.name -eq 'upstream'){Tr 'Внешний прокси' 'Upstream proxy'}else{'AI Unlocker'}
        [void](New-HelpLabel $panel $name 12 $y 630 24 13 $true $ink)
        $country=Get-CountryName ([string]$row.country)
        $flag=Get-CountryFlag ([string]$row.country)
        $flagButton=New-RouteCopyButton $panel $flag $(if($row.country){$country}else{''}) $country 12 ($y+32) 62 38 $panel.Tag
        $flagButton.Font=[Drawing.Font]::new('Segoe UI Emoji',14)
        $image=New-CountryFlagImage ([string]$row.country)
        if ($image) { $flagButton.Text='';$flagButton.Image=$image;$flagButton.Add_Disposed({param($sender,$e) if($sender.Image){$sender.Image.Dispose()}}) }
        $ipButton=New-RouteCopyButton $panel $(if($row.ip){$row.ip}else{Tr 'Нет IP' 'No IP'}) ([string]$row.ip) (Tr 'Копировать IP' 'Copy IP') 82 ($y+32) 330 38 $panel.Tag
        $ipButton.Font=[Drawing.Font]::new('Segoe UI',9)
        [void](New-HelpLabel $panel $(if($null -ne $row.googleMs){"$($row.googleMs) ms · HTTP $($row.googleCode)"}else{Tr 'Google: нет ответа' 'Google: no response'}) 424 ($y+38) 220 30 11 $true $ink)
    }
    [void](New-HelpLabel $panel (Tr 'IP и страна относятся к запросу Cloudflare; при split routing маршрут Google может отличаться. Задержка — время HTTP-запроса, не ICMP.' 'IP and country refer to the Cloudflare request; Google may use a different split route. Latency is HTTP request time, not ICMP.') 12 232 630 55 10 $false $muted)
    Apply-WindowTheme $panel
}
function Update-DashboardEvents($page) {
    $v=$page.Tag
    $filters=@('all','error','check','repair','update')
    $i=[Math]::Max(0,$v.filter.SelectedIndex)
    $v.list.BeginUpdate()
    try { $v.list.Items.Clear(); foreach ($line in @(Get-FilteredEvents $filters[$i])) { [void]$v.list.Items.Add($line) } } finally {$v.list.EndUpdate()}
}
function Update-DashboardIntegrity($page) {
    $checks=@(Get-InstallIntegrity)
    $lines=@()
    foreach ($check in $checks) {
        $title=switch($check.name){'files'{Tr 'Целостность файлов' 'File integrity'} 'versions'{Tr 'Версии компонентов' 'Component versions'} 'startup'{Tr 'Задача автозапуска' 'Startup task'} 'running'{Tr 'Трей запущен' 'Tray running'}}
        $lines+=($(if($check.ok){'✓'}else{'!'}))+'  '+$title
    }
    $page.Tag.Text=($lines -join [Environment]::NewLine)+( [Environment]::NewLine*2)+(Tr 'При проблеме переустанови проверенный релиз. AI Unlocker и его настройки не затрагиваются самопроверкой.' 'If a check fails, reinstall a verified release. Self-check does not touch AI Unlocker settings.')
}
function Refresh-OpenDashboard {
    if ($null -eq $script:dashboard -or $script:dashboard.IsDisposed) { return }
    $v=$script:dashboard.Tag
    Update-DashboardStatus $v.statusPage
    if ($v.tabs.SelectedTab -eq $v.historyPage) { Update-HistoryView $v.historyPage $v.historyPage.Tag.hours }
    if ($v.tabs.SelectedTab -eq $v.eventPage) { Update-DashboardEvents $v.eventPage }
}
function Show-Dashboard([string]$section='status') {
    if ($script:dashboard -and -not $script:dashboard.IsDisposed) {
        $v=$script:dashboard.Tag
        if ($section -eq 'route') {$v.tabs.SelectedTab=$v.routePage} elseif ($section -eq 'history') {$v.tabs.SelectedTab=$v.historyPage}
        $script:dashboard.Activate();Refresh-OpenDashboard;return
    }
    $form=New-Object Windows.Forms.Form
    $script:dashboard=$form
    $form.Text='Gemini Proxy Fix 2.0'
    $form.Icon=$script:iconIdle
    $form.ClientSize=[Drawing.Size]::new(750,700)
    $form.MinimumSize=[Drawing.Size]::new(680,500)
    $form.AutoScaleDimensions=[Drawing.SizeF]::new(96,96);$form.AutoScaleMode='Dpi'
    $form.StartPosition='CenterScreen';$form.BackColor=[Drawing.Color]::FromArgb(14,21,32)
    $ink=[Drawing.Color]::FromArgb(235,240,248);$muted=[Drawing.Color]::FromArgb(168,183,204)
    $form.ForeColor=$ink
    $tabs=New-Object Windows.Forms.TabControl;$tabs.Dock='Fill'
    $form.Controls.Add($tabs)
    $statusPage=New-Object Windows.Forms.TabPage;$statusPage.Text=Tr 'Состояние' 'Status'
    $routePage=New-Object Windows.Forms.TabPage;$routePage.Text=Tr 'IP и маршрут' 'IP & route'
    $historyPage=New-Object Windows.Forms.TabPage;$historyPage.Text=Tr 'История' 'History'
    $eventPage=New-Object Windows.Forms.TabPage;$eventPage.Text=Tr 'События' 'Events'
    $integrityPage=New-Object Windows.Forms.TabPage;$integrityPage.Text=Tr 'Самопроверка' 'Self-check'
    foreach($page in @($statusPage,$routePage,$historyPage,$eventPage,$integrityPage)) {$page.AutoScroll=$true;$page.BackColor=$form.BackColor;$page.ForeColor=$ink;[void]$tabs.TabPages.Add($page)}
    $status=New-HelpLabel $statusPage '' 24 20 670 39 18 $true $ink
    $check=New-HelpLabel $statusPage '' 24 62 680 27 10 $false $muted
    $checkButton=New-HelpButton $statusPage (Tr 'Проверить соединение' 'Check connection') 24 95 310 36
    $restoreButton=New-HelpButton $statusPage (Tr 'Восстановить прокси' 'Restore proxy') 350 95 310 36
    $checkButton.Add_Click({Start-TrayAction 'Check'});$restoreButton.Add_Click({Start-TrayAction 'Recover'})
    $up=New-HelpLabel $statusPage '' 24 148 680 32 12 $true $ink
    $ag=New-HelpLabel $statusPage '' 24 185 680 32 12 $true $ink
    $google=New-HelpLabel $statusPage '' 24 222 680 32 12 $true $ink
    $compat=New-HelpLabel $statusPage '' 24 262 680 27 10 $true $muted
    $owners=New-HelpLabel $statusPage '' 24 292 680 48 10 $false $muted
    $recommendation=New-HelpLabel $statusPage '' 24 346 680 60 11 $true $ink
    $stats=New-HelpLabel $statusPage '' 24 418 680 32 12 $true $ink
    $duration=New-HelpLabel $statusPage '' 24 455 680 28 10 $false $muted
    $avg=New-HelpLabel $statusPage '' 24 487 680 28 10 $false $muted
    $current=New-HelpLabel $statusPage '' 24 519 680 28 10 $false $muted
    $budget=New-HelpLabel $statusPage '' 24 551 680 28 10 $true $ink
    $statusPage.Tag=[pscustomobject]@{status=$status;check=$check;upstream=$up;service=$ag;google=$google;compat=$compat;owners=$owners;recommendation=$recommendation;stats=$stats;duration=$duration;avg=$avg;current=$current;budget=$budget}
    $routeButton=New-HelpButton $routePage (Tr 'Проверить IP и Google' 'Check IP and Google') 24 22 310 38
    $routeButton.Add_Click({Start-TrayAction 'Route'})
    $routePanel=New-Object Windows.Forms.Panel;$routePanel.Location=[Drawing.Point]::new(12,72);$routePanel.Size=[Drawing.Size]::new(690,410)
    $routePanel.Tag=New-Object Windows.Forms.ToolTip
    $routePanel.Add_Disposed({param($sender,$e) $sender.Tag.Dispose()})
    $routePage.Controls.Add($routePanel);Update-DashboardRoute $routePanel $script:lastRouteResults
    Initialize-DashboardHistory $historyPage
    $filter=New-Object Windows.Forms.ComboBox;$filter.DropDownStyle='DropDownList';$filter.Location=[Drawing.Point]::new(24,20);$filter.Size=[Drawing.Size]::new(300,30)
    foreach($label in @((Tr 'Все' 'All'),(Tr 'Ошибки' 'Errors'),(Tr 'Проверки' 'Checks'),(Tr 'Восстановления' 'Repairs'),(Tr 'Обновления' 'Updates'))){[void]$filter.Items.Add($label)}
    $eventPage.Controls.Add($filter)
    $eventRefresh=New-HelpButton $eventPage (Tr 'Обновить' 'Refresh') 350 18 140 34
    $eventList=New-Object Windows.Forms.ListBox;$eventList.Location=[Drawing.Point]::new(24,66);$eventList.Size=[Drawing.Size]::new(680,540);$eventList.HorizontalScrollbar=$true
    $eventList.BackColor=[Drawing.Color]::FromArgb(24,34,49);$eventList.ForeColor=$ink
    $eventPage.Controls.Add($eventList);$eventPage.Tag=[pscustomobject]@{filter=$filter;list=$eventList}
    $filter.Add_SelectedIndexChanged({param($sender,$e) Update-DashboardEvents $sender.Parent});$filter.SelectedIndex=0
    $eventRefresh.Add_Click({param($sender,$e) Update-DashboardEvents $sender.Parent})
    $integrityText=New-HelpLabel $integrityPage '' 24 80 680 260 12 $true $ink
    $integrityPage.Tag=$integrityText
    $verify=New-HelpButton $integrityPage (Tr 'Проверить компоненты' 'Verify components') 24 22 310 38
    $verify.Add_Click({param($sender,$e) Update-DashboardIntegrity $sender.Parent})
    $form.Tag=[pscustomobject]@{tabs=$tabs;statusPage=$statusPage;routePage=$routePage;routePanel=$routePanel;historyPage=$historyPage;eventPage=$eventPage;integrityPage=$integrityPage}
    $tabs.Add_SelectedIndexChanged({Refresh-OpenDashboard})
    $form.Add_FormClosed({$script:dashboard=$null})
    Update-DashboardStatus $statusPage;Update-DashboardIntegrity $integrityPage
    if ($section -eq 'route') {$tabs.SelectedTab=$routePage} elseif ($section -eq 'history') {$tabs.SelectedTab=$historyPage}
    Apply-WindowTheme $form
    $form.Show()
}
function Show-Onboarding {
    if ((Test-Path -LiteralPath $onboardingPath) -or (Test-Path -LiteralPath $configPath) -or (Test-Path -LiteralPath $healthPath)) { return }
    $form=New-Object Windows.Forms.Form
    $form.Text=Tr 'Первый запуск Gemini Proxy Fix' 'Welcome to Gemini Proxy Fix'
    $form.ClientSize=[Drawing.Size]::new(520,280);$form.StartPosition='CenterScreen';$form.FormBorderStyle='FixedDialog'
    $form.AutoScaleDimensions=[Drawing.SizeF]::new(96,96);$form.AutoScaleMode='Dpi';$form.BackColor=[Drawing.Color]::FromArgb(14,21,32)
    $ink=[Drawing.Color]::FromArgb(235,240,248);$muted=[Drawing.Color]::FromArgb(168,183,204)
    [void](New-HelpLabel $form (Tr 'Настрой подключение' 'Set up your connection') 24 20 472 35 18 $true $ink)
    [void](New-HelpLabel $form (Tr 'Подключи VPN, запусти AI Unlocker и выбери HTTP/mixed-прокси. Автовосстановление по умолчанию выключено.' 'Connect VPN, start AI Unlocker and select the HTTP/mixed proxy. Automatic repair is off by default.') 24 65 472 52 10 $false $muted)
    $profile=New-Object Windows.Forms.ComboBox;$profile.DropDownStyle='DropDownList';$profile.Location=[Drawing.Point]::new(24,128);$profile.Size=[Drawing.Size]::new(200,28)
    [void]$profile.Items.Add('Karing');[void]$profile.Items.Add('Hoss');[void]$profile.Items.Add((Tr 'Свой' 'Custom'));$form.Controls.Add($profile)
    $address=New-Object Windows.Forms.TextBox;$address.Location=[Drawing.Point]::new(240,128);$address.Size=[Drawing.Size]::new(256,28);$form.Controls.Add($address)
    $form.Tag=[pscustomobject]@{profile=$profile;address=$address}
    $profile.Add_SelectedIndexChanged({param($sender,$e) $sender.Parent.Tag.address.Text=if($sender.SelectedIndex -eq 0){'127.0.0.1:3067'}else{'127.0.0.1:'}})
    $profile.SelectedIndex=0
    $save=New-HelpButton $form (Tr 'Сохранить' 'Save') 24 190 228 42
    $later=New-HelpButton $form (Tr 'Позже' 'Later') 268 190 228 42;$later.DialogResult='Cancel'
    $save.Add_Click({param($sender,$e) try{$window=$sender.FindForm();$v=$window.Tag;$id=@('karing','hoss','custom')[$v.profile.SelectedIndex];[void](Save-ProxyProfile $id $v.address.Text);Refresh-ProxyProfiles;$window.DialogResult='OK';$window.Close()}catch{Show-Message $_.Exception.Message $true}})
    $form.CancelButton=$later
    try { Apply-WindowTheme $form; [void]$form.ShowDialog(); [IO.File]::WriteAllText($onboardingPath,'{"shown":true}',$utf8) }
    finally {$form.Dispose()}
}

function Find-NotepadPlusPlus {
    $candidates = @()
    # App Paths can point to a non-standard installed location.
    foreach ($key in @('HKCU:\Software\Microsoft\Windows\CurrentVersion\App Paths\notepad++.exe',
        'HKLM:\Software\Microsoft\Windows\CurrentVersion\App Paths\notepad++.exe',
        'HKLM:\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\App Paths\notepad++.exe')) {
        try {
            $entry = Get-Item -LiteralPath $key -ErrorAction Stop
            $value = [string]$entry.GetValue('')
            if ($value) { $candidates += [Environment]::ExpandEnvironmentVariables($value.Trim().Trim('"')) }
        } catch {}
    }
    foreach ($folder in @($env:ProgramFiles, ${env:ProgramFiles(x86)}, (Join-Path $env:LOCALAPPDATA 'Programs'))) {
        if ($folder) { $candidates += Join-Path $folder 'Notepad++\notepad++.exe' }
    }
    # Detect an executable on PATH or an already-running portable instance.
    $cmd = Get-Command 'notepad++.exe' -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($cmd -and $cmd.Path) { $candidates += $cmd.Path }
    foreach ($process in @(Get-Process -Name 'notepad++' -ErrorAction SilentlyContinue)) {
        try { if ($process.Path) { $candidates += $process.Path } } catch {}
    }
    foreach ($file in $candidates) {
        try {
            if ($file -match '(?i)(?:^|[\\/])notepad\+\+\.exe$' -and (Test-Path -LiteralPath $file -PathType Leaf)) {
                return $file
            }
        } catch {}
    }
    return $null
}
function Open-RecoveryLog {
    $path = Join-Path $root 'proxy-recovery.log'
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) {
        # Create the empty destination first so the editor can watch the next append.
        Write-RecoveryLog 'Log opened.'
    }
    $editor = Find-NotepadPlusPlus
    if ($editor) {
        try {
            $options = '-multiInst -nosession -monitor'
            $oldVersion = $false
            try {
                $v = [Diagnostics.FileVersionInfo]::GetVersionInfo($editor)
                if ($v.FileMajorPart -gt 0) {
                    $version = [version]::new($v.FileMajorPart,$v.FileMinorPart,$v.FileBuildPart)
                    $oldVersion = $version -lt [version]'8.4.1'
                }
            } catch {}
            if ($oldVersion) { $options = '-multiInst -nosession' }
            Start-Process -FilePath $editor -ArgumentList ($options + ' "' + $path + '"') -ErrorAction Stop
            if ($oldVersion) { Show-Message (Tr 'Эта версия Notepad++ старше 8.4.1. Включи мониторинг через Вид → Monitoring (tail -f).' 'This Notepad++ version is older than 8.4.1. Enable View → Monitoring (tail -f) manually.') }
            return
        } catch {
            # If launch is blocked or fails, continue to Windows Notepad.
        }
    }
    Start-Process -FilePath (Join-Path $env:WINDIR 'System32\notepad.exe') -ArgumentList ('"' + $path + '"') -ErrorAction Stop
}


function Normalize-GitHubRepository([string]$value) {
    $value = $value.Trim().TrimEnd('/') -replace '^https://github\.com/', '' -replace '\.git$', ''
    if ($value -notmatch '^[A-Za-z0-9][A-Za-z0-9-]{0,38}/[A-Za-z0-9_.-]{1,100}$' -or ($value.Split('/')[1] -in @('.','..'))) {
        throw (Tr 'Укажи GitHub-репозиторий в формате owner/repo.' 'Enter a GitHub repository in owner/repo format.')
    }
    return $value
}
function Read-GitHubRepository {
    if (-not (Test-Path -LiteralPath $githubConfigPath)) { return '' }
    $source = Get-Content -LiteralPath $githubConfigPath -Raw -Encoding UTF8 | ConvertFrom-Json
    if (-not $source.repository) { return '' }
    return (Normalize-GitHubRepository ([string]$source.repository))
}
function Configure-GitHubRepository {
    Add-Type -AssemblyName Microsoft.VisualBasic
    $current = ''
    try { $current = Read-GitHubRepository } catch {}
    $value = [Microsoft.VisualBasic.Interaction]::InputBox(
        (Tr 'Укажи ссылку на публичный GitHub-репозиторий или owner/repo. Чтобы отключить проверку, введи OFF.' 'Enter a public GitHub repository URL or owner/repo. Enter OFF to disable update checks.'),
        (Tr 'Gemini Proxy Fix | Источник обновлений' 'Gemini Proxy Fix | Update source'), $current)
    if (-not $value) { return }
    $repo = if ($value.Trim() -ieq 'OFF') { '' } else { Normalize-GitHubRepository $value }
    $temp = $githubConfigPath + '.tmp'
    [IO.File]::WriteAllText($temp, (@{repository=$repo} | ConvertTo-Json -Compress), $utf8)
    if (Test-Path -LiteralPath $githubConfigPath) {
        [IO.File]::Replace($temp,$githubConfigPath,($githubConfigPath+'.previous'))
    } else { [IO.File]::Move($temp,$githubConfigPath) }
    if ($repo) { Set-TrayStatus (Tr 'Источник обновлений сохранён' 'Update source saved') 'idle' $repo }
    else { Set-TrayStatus (Tr 'Проверка обновлений отключена' 'Update checks disabled') 'idle' }
}
function Start-GitHubUpdateCheck([bool]$manual,[bool]$rollback = $false) {
    if ($null -ne $script:updateWorker -or ($rollback -and $null -ne $script:worker)) { return }
    try {
        $repo = Read-GitHubRepository
        if (-not $repo) {
            if ($manual) { Set-TrayStatus (Tr 'Укажи источник обновлений' 'Set the update source') 'idle' (Tr 'Публичный GitHub-репозиторий в меню «Источник обновлений».' 'Choose a public GitHub repository in the Update source menu.') }
            return
        }
        $updater = Join-Path $root 'github-update.ps1'
        if (-not (Test-Path -LiteralPath $updater -PathType Leaf)) { throw (Tr 'Не найден модуль обновления.' 'Update module not found.') }
        $script:updateManual = $manual
        $script:updateResultFile = Join-Path $env:TEMP ('GeminiProxyFix-update-' + [Guid]::NewGuid().ToString('N') + '.json')
        $start = [Diagnostics.ProcessStartInfo]::new()
        $start.FileName = $windowsPS
        $updateMode = if ($rollback) {'Rollback'} else {'Check'}
        $start.Arguments = '-NoProfile -STA -File "' + $updater + '" -Mode ' + $updateMode + ' -Repository "' + $repo + '" -CurrentVersion "' + $appVersion + '" -ResultFile "' + $script:updateResultFile + '"'
        if ($manual) { $start.Arguments += ' -Manual' }
        $start.WorkingDirectory = $root; $start.UseShellExecute = $false; $start.CreateNoWindow = $true
        $script:updateWorker = [Diagnostics.Process]::Start($start)
        if ($null -eq $script:updateWorker) { throw (Tr 'Не удалось запустить проверку обновлений.' 'Could not start the update check.') }
        $script:checkUpdatesItem.Enabled = $false
        $script:rollbackItem.Enabled = $false
        $script:updateSourceItem.Enabled = $false
        $script:exitItem.Enabled = $false
        $script:updateTimer.Start()
    } catch {
        if ($manual) { Show-TrayResult $_.Exception.Message $false }
        else { try { Write-RecoveryLog ('Update check: ' + $_.Exception.Message) } catch {} }
    }
}
function Start-ApplyDownloadedUpdate([string]$id) {
    if ($id -notmatch '^[a-f0-9]{32}$') { throw (Tr 'Неизвестная сессия обновления.' 'Unknown update session.') }
    $updater = Join-Path $root 'github-update.ps1'
    $start = [Diagnostics.ProcessStartInfo]::new()
    $start.FileName = $windowsPS
    $start.Arguments = '-NoProfile -STA -File "' + $updater + '" -Mode Apply -StageId ' + $id + ' -ParentPid ' + $PID
    $start.WorkingDirectory = $root; $start.UseShellExecute = $false; $start.CreateNoWindow = $true
    $child = [Diagnostics.Process]::Start($start)
    if ($null -eq $child) { throw (Tr 'Не удалось запустить установщик обновления.' 'Could not start the update installer.') }
    $child.Dispose()
    # The helper waits for this tray and its scheduled task to exit before replacing files.
    $script:menu.Close()
    [Windows.Forms.Application]::Exit()
}


function Refresh-McpMenu {
    $prefs=Read-McpSettings
    $script:mcpEnableItem.Checked=$prefs.enabled
    $script:mcpRepairItem.Checked=$prefs.allowRepair
    $script:mcpRepairItem.Enabled=$prefs.enabled
    $script:mcpCopyItem.Enabled=$prefs.enabled
    $script:mcpPromptItem.Enabled=$prefs.enabled
    $script:mcpEnableItem.Text=$(if($prefs.enabled){'●  '}else{'○  '})+(Tr 'Разрешить MCP' 'Enable MCP')
    $script:mcpRepairItem.Text=$(if($prefs.allowRepair){'●  '}else{'○  '})+(Tr 'Разрешить восстановление' 'Allow repair')
    $script:mcpCopyItem.Text=Tr 'Копировать конфигурацию' 'Copy configuration'
    $script:mcpPromptItem.Text=Tr 'Копировать инструкцию для ИИ' 'Copy AI connection instructions'
    $script:mcpRotateItem.Text=Tr 'Перевыпустить ключ' 'Rotate local key'
}
function Copy-McpConfig([bool]$prompt=$false) {
    $state=Read-McpSettings
    if(-not $state.enabled){Set-TrayStatus (Tr 'Сначала включи MCP' 'Enable MCP first') 'warning';return}
    $key=Read-McpKey
    $mcpArgs=@('-NoProfile','-NonInteractive')
    if (Test-DefaultScopeConsent) { $mcpArgs+=@('-ExecutionPolicy','RemoteSigned') }
    $mcpArgs+=@('-File',$mcpAdapterPath)
    $config=@{mcpServers=@{'gemini-proxy-fix'=@{command=$windowsPS;args=$mcpArgs;env=@{GEMINI_PROXY_FIX_MCP_KEY=$key}}}}
    $json=$config|ConvertTo-Json -Depth 6
    if ($prompt) {
        # Copy instructions without secret; the actual config is separately copied when requested.
        [Windows.Forms.Clipboard]::SetText((Tr 'Подключи Gemini Proxy Fix к моему MCP-хосту. Используй локальный stdio-адаптер и конфигурацию, скопированную из меню MCP. Не печатай и не сохраняй ключ в журнале. Найди руководство MCP.md и SKILL.md в репозитории, указанном в разделе «Источник обновлений». Сначала проверь tools/list и proxy_status.' 'Connect Gemini Proxy Fix to my MCP host using its local stdio adapter and the configuration copied from its MCP menu. Never print or log the key. Read MCP.md and SKILL.md in the repository configured under Update source. Verify tools/list and proxy_status first.'))
    } else {
        [Windows.Forms.Clipboard]::SetText($json)
        Set-TrayStatus (Tr 'Конфигурация MCP скопирована' 'MCP configuration copied') 'idle' (Tr 'Содержит секретный ключ. Вставь только в доверенный MCP-хост.' 'Contains the secret key. Paste into a trusted MCP host only.')
    }
}

function Refresh-AutoCheckbox {
    # The dark renderer draws one fixed-size checkbox, independently of text glyphs.
    $script:autoItem.Checked = $script:autoEnabled
    $script:autoItem.Text = Tr 'Автопроверка и восстановление (1 мин)' 'Auto-check and repair (1 min)'
    if ($script:darkMenu) {
        $textWidth = [Windows.Forms.TextRenderer]::MeasureText($script:autoItem.Text, $script:menu.Font).Width
        $textHeight = [Windows.Forms.TextRenderer]::MeasureText($script:autoItem.Text, $script:menu.Font).Height
        $script:menu.MinimumSize = [Drawing.Size]::new([Math]::Max(292, ($textWidth + 3 * $textHeight + 20)), 0)
    } else {
        # High contrast and native fallback keep a system checkbox accessible.
        $script:menu.ShowCheckMargin = $true
    }
    $script:menu.Invalidate()
}
function Refresh-TrayLanguage {
    $script:checkItem.Text = Tr 'Проверить соединение' 'Check connection'
    $script:recoverItem.Text = Tr 'Восстановить прокси' 'Restore proxy'
    Refresh-AutoCheckbox
    $script:autoItem.ToolTipText = Tr 'Проверять каждую минуту и восстанавливать только при необходимости.' 'Check every minute and repair only when needed.'
    $script:proxyLabel.Text = Tr 'Локальный HTTP-прокси' 'Local HTTP proxy'
    $script:proxyInput.ToolTipText = Tr 'Например 127.0.0.1:3067. Укажи HTTP/mixed-порт своего VPN-клиента.' 'For example, 127.0.0.1:3067. Use the HTTP/mixed port from your VPN client.'
    $script:saveProxyItem.Text = Tr 'Сохранить прокси' 'Save proxy'
    $script:logItem.Text = Tr 'Открыть журнал' 'Open log'
    $script:diagnosticsItem.Text = Tr 'Панель диагностики' 'Diagnostics dashboard'
    $script:routeItem.Text = Tr 'IP, страна и задержка Google' 'IP, country and Google latency'
    $script:exportItem.Text = Tr 'Экспорт обезличенной диагностики…' 'Export redacted diagnostics…'
    $script:rollbackItem.Text = Tr 'Откатить версию…' 'Roll back version…'
    $script:historyItem.Text = Tr 'История стабильности' 'Stability history'
    Refresh-HealthSummary
    $script:infoItem.Text = Tr 'ⓘ О программе / инструкция' 'ⓘ About / guide'
    $script:checkUpdatesItem.Text = Tr 'Проверить обновления' 'Check for updates'
    $script:updateSourceItem.Text = Tr 'Источник обновлений…' 'Update source…'
    $script:disableItem.Text = Tr 'Отключить автозапуск' 'Disable startup'
    $script:exitItem.Text = Tr 'Выход' 'Exit'
    $script:languageItem.Text = Tr 'Язык / Language' 'Language / Язык'
    Refresh-McpMenu
    $script:langAutoItem.Checked = $script:languageChoice -eq 'auto'
    $script:langEnItem.Checked = $script:languageChoice -eq 'en'
    $script:langRuItem.Checked = $script:languageChoice -eq 'ru'
    $script:langAutoItem.Text = $(if ($script:langAutoItem.Checked) { '●  ' } else { '○  ' }) + (Tr 'Авто (Windows)' 'Auto (Windows)')
    $script:langEnItem.Text = $(if ($script:langEnItem.Checked) { '●  ' } else { '○  ' }) + 'English'
    $script:langRuItem.Text = $(if ($script:langRuItem.Checked) { '●  ' } else { '○  ' }) + 'Русский'
    $script:tray.Text = Tr 'Gemini Proxy Fix | HTTP-прокси + AI Unlocker' 'Gemini Proxy Fix | HTTP proxy + AI Unlocker'
    Read-ProxySelection
    Refresh-ProxyProfiles
    if ($script:configError) { Set-TrayStatus (Tr 'Укажи HTTP-прокси' 'Set the HTTP proxy') 'warning' $script:configError; $script:tray.Icon = $script:iconWarning }
    else { Set-TrayStatus (Tr 'Ожидание команды' 'Ready') 'idle'; $script:tray.Icon = $script:iconIdle }
}
function Set-LanguageChoice([ValidateSet('auto','en','ru')][string]$choice) {
    $temp = $languagePath + '.tmp'
    [IO.File]::WriteAllText($temp, (@{language=$choice} | ConvertTo-Json -Compress), $utf8)
    if (Test-Path -LiteralPath $languagePath) {
        [IO.File]::Replace($temp,$languagePath,($languagePath+'.previous'))
    } else { [IO.File]::Move($temp,$languagePath) }
    Read-UiLanguage
    Refresh-TrayLanguage
}

function Show-Tray {
    Enable-TrayDpiAwareness
    Add-Type -AssemblyName System.Windows.Forms
    Add-Type -AssemblyName System.Drawing
    $mutex = [Threading.Mutex]::new($false, ('Local\AGUnlockerProxyRecoveryTray-' + $ownerSid))
    $acquired = $false
    try { $acquired = $mutex.WaitOne(0) } catch [Threading.AbandonedMutexException] { $acquired = $true }
    if (-not $acquired) { $mutex.Dispose(); return }
    $script:shutdownEvent=[Threading.EventWaitHandle]::new($false,[Threading.EventResetMode]::AutoReset,('Local\GeminiProxyFixExit-'+$ownerSid))
    $script:exitRequested=$false
    $script:worker = $null
    $script:workerAction = ''
    $script:autoEnabled = Read-AutoRecoveryEnabled
    $script:workerResult = $null
    $script:updateWorker = $null
    $script:updateResultFile = $null
    $script:iconIdle = New-EmbeddedIcon $iconIdleData
    $script:iconOK = New-EmbeddedIcon $iconOKData
    $script:iconWarning = New-EmbeddedIcon $iconWarningData
    $script:tray = New-Object System.Windows.Forms.NotifyIcon
    $script:menu = New-Object Windows.Forms.ContextMenuStrip
    $script:tray.Text = $appTooltip
    $script:tray.Icon = $script:iconIdle
    $script:tray.ContextMenuStrip = $script:menu
    Initialize-MenuStyle
    [void](Add-TrayLabel 'Gemini Proxy Fix' 12 $true 'title')
    [void](Add-TrayLabel ('Karing → AI Unlocker / Hoss    ·    v' + $appVersion) 9 $false 'secondary')
    $script:status = Add-TrayLabel (Tr '●  Ожидание команды' '●  Ready') 10 $true 'status'
    $script:statusDetail = Add-TrayLabel '' 9 $false 'secondary'
    $script:lastCheckLabel = Add-TrayLabel '' 9 $false 'secondary'
    if ($script:configError) { Set-TrayStatus (Tr 'Укажи HTTP-прокси' 'Set the HTTP proxy') 'warning' $script:configError; $script:tray.Icon = $script:iconWarning }
    else { Set-TrayStatus (Tr 'Ожидание команды' 'Ready') 'idle' }
    [void]$script:menu.Items.Add((New-Object Windows.Forms.ToolStripSeparator))
    $script:checkItem = Add-TrayAction (Tr 'Проверить соединение' 'Check connection')
    $script:recoverItem = Add-TrayAction (Tr 'Восстановить прокси' 'Restore proxy')
    $script:autoItem = Add-TrayAction (Tr 'Автопроверка и восстановление (1 мин)' 'Auto-check and repair (1 min)')
    $script:autoItem.Name = 'GeminiAutoRecovery'
    $script:autoItem.CheckOnClick = $false
    $script:autoItem.Checked = $script:autoEnabled
    [void]$script:menu.Items.Add((New-Object Windows.Forms.ToolStripSeparator))
    $script:profileItem = Add-TrayAction (Tr 'Профиль прокси' 'Proxy profile')
    foreach ($id in @('karing','hoss','custom')) {
        $item = $script:profileItem.DropDownItems.Add($id)
        $item.Tag = $id
        $item.Add_Click({ param($sender,$e) Select-ProxyProfile ([string]$sender.Tag) })
    }
    $script:profileItem.DropDown.ShowCheckMargin = $false
    $script:profileItem.DropDown.ShowImageMargin = $false
    $script:profileItem.DropDown.Renderer = $script:menu.Renderer
    if ($script:darkMenu) {
        $script:profileItem.DropDown.BackColor = $script:menu.BackColor
        foreach ($item in $script:profileItem.DropDownItems) { $item.ForeColor = $script:menu.ForeColor }
    }
    $script:proxyLabel = Add-TrayLabel (Tr 'Локальный HTTP-прокси' 'Local HTTP proxy') 9 $true 'secondary'
    $script:proxyInput = New-Object Windows.Forms.ToolStripTextBox
    $script:proxyInput.Text = $upstream
    $script:proxyInput.AutoSize = $false
    $script:proxyInput.Width = 260
    $script:proxyInput.ToolTipText = (Tr 'Например 127.0.0.1:3067. Укажи HTTP/mixed-порт своего VPN-клиента.' 'For example, 127.0.0.1:3067. Use the HTTP/mixed port from your VPN client.')
    if ($script:darkMenu) {
        $script:proxyInput.BackColor = [Drawing.Color]::FromArgb(34,45,63)
        $script:proxyInput.ForeColor = [Drawing.Color]::FromArgb(235,240,248)
    }
    [void]$script:menu.Items.Add($script:proxyInput)
    $script:saveProxyItem = Add-TrayAction (Tr 'Сохранить прокси' 'Save proxy')
    [void]$script:menu.Items.Add((New-Object Windows.Forms.ToolStripSeparator))
    $script:diagnosticsItem = Add-TrayAction (Tr 'Диагностика и статистика' 'Diagnostics and statistics')
    $script:routeItem = Add-TrayAction (Tr 'IP, страна и задержка Google' 'IP, country and Google latency')
    $script:exportItem = Add-TrayAction (Tr 'Экспорт диагностики…' 'Export diagnostics…')
    $script:historyItem = Add-TrayAction (Tr 'История стабильности' 'Stability history')
    $script:logItem = Add-TrayAction (Tr 'Открыть журнал' 'Open log')
    $script:infoItem = Add-TrayAction (Tr 'ⓘ О программе / инструкция' 'ⓘ About / guide')
    $script:checkUpdatesItem = Add-TrayAction (Tr 'Проверить обновления' 'Check for updates')
    $script:rollbackItem = Add-TrayAction (Tr 'Откатить версию…' 'Roll back version…')
    $script:updateSourceItem = Add-TrayAction (Tr 'Источник обновлений…' 'Update source…')
    $script:mcpItem=Add-TrayAction 'MCP'
    $script:mcpEnableItem=$script:mcpItem.DropDownItems.Add('Enable MCP')
    $script:mcpRepairItem=$script:mcpItem.DropDownItems.Add('Allow repair')
    $script:mcpCopyItem=$script:mcpItem.DropDownItems.Add('Copy configuration')
    $script:mcpPromptItem=$script:mcpItem.DropDownItems.Add('Copy AI connection instructions')
    $script:mcpRotateItem=$script:mcpItem.DropDownItems.Add('Rotate local key')
    $script:mcpItem.DropDown.ShowImageMargin=$false;$script:mcpItem.DropDown.ShowCheckMargin=$false;$script:mcpItem.DropDown.Renderer=$script:menu.Renderer
    if($script:darkMenu){$script:mcpItem.DropDown.BackColor=$script:menu.BackColor;foreach($item in $script:mcpItem.DropDownItems){$item.ForeColor=$script:menu.ForeColor}}
    $script:mcpEnableItem.Add_Click({try{$v=Read-McpSettings;if(-not $v.enabled){try{[void](Read-McpKey)}catch{[void](New-McpKey)}};Write-McpSettings (-not $v.enabled) $false;Refresh-McpMenu}catch{Show-Message $_.Exception.Message $true}})
    $script:mcpRepairItem.Add_Click({try{$v=Read-McpSettings;if($v.enabled){$allow=-not $v.allowRepair;if($allow){$answer=[Windows.Forms.MessageBox]::Show((Tr 'Разрешить доверенному MCP-хосту восстанавливать прокси? Это может перезапускать службу AI Unlocker.' 'Allow a trusted MCP host to repair the proxy? This may restart AI Unlocker DNS.'),'Gemini Proxy Fix',[Windows.Forms.MessageBoxButtons]::YesNo,[Windows.Forms.MessageBoxIcon]::Question);if($answer -ne 'Yes'){return}};Write-McpSettings $true $allow;Refresh-McpMenu}}catch{Show-Message $_.Exception.Message $true}})
    $script:mcpCopyItem.Add_Click({try{Copy-McpConfig}catch{Show-Message $_.Exception.Message $true}})
    $script:mcpPromptItem.Add_Click({try{Copy-McpConfig $true}catch{Show-Message $_.Exception.Message $true}})
    $script:mcpRotateItem.Add_Click({try{[void](New-McpKey);$v=Read-McpSettings;Write-McpSettings $v.enabled $false;Refresh-McpMenu;Set-TrayStatus (Tr 'Ключ MCP заменён' 'MCP key rotated') 'idle' (Tr 'Переподключи доверенные клиенты.' 'Reconnect trusted clients.')}catch{Show-Message $_.Exception.Message $true}})
    $script:languageItem = Add-TrayAction (Tr 'Язык / Language' 'Language / Язык')
    $script:langAutoItem = $script:languageItem.DropDownItems.Add('Auto (Windows)')
    $script:langEnItem = $script:languageItem.DropDownItems.Add('English')
    $script:langRuItem = $script:languageItem.DropDownItems.Add('Русский')
    $script:languageItem.DropDown.ShowCheckMargin = $false
    $script:languageItem.DropDown.ShowImageMargin = $false
    $script:languageItem.DropDown.Renderer = $script:menu.Renderer
    if ($script:darkMenu) {
        $script:languageItem.DropDown.BackColor = $script:menu.BackColor
        foreach ($item in $script:languageItem.DropDownItems) { $item.ForeColor = $script:menu.ForeColor }
    }
    $script:langAutoItem.Add_Click({ try { Set-LanguageChoice 'auto' } catch { Show-TrayResult $_.Exception.Message $false } })
    $script:langEnItem.Add_Click({ try { Set-LanguageChoice 'en' } catch { Show-TrayResult $_.Exception.Message $false } })
    $script:langRuItem.Add_Click({ try { Set-LanguageChoice 'ru' } catch { Show-TrayResult $_.Exception.Message $false } })

    [void]$script:menu.Items.Add((New-Object Windows.Forms.ToolStripSeparator))
    $script:disableItem = Add-TrayAction (Tr 'Отключить автозапуск' 'Disable startup')
    $script:exitItem = Add-TrayAction (Tr 'Выход' 'Exit')
    Refresh-TrayLanguage
    # Menu actions deliberately stay open; clicks outside/Escape and explicit Close() still close it.
    $script:menu.Add_Opening({ Refresh-MenuAppearance; Refresh-AutoCheckbox })
    $script:menu.Add_Closing({
        param($sender,$eventArgs)
        if ($eventArgs.CloseReason -eq [Windows.Forms.ToolStripDropDownCloseReason]::ItemClicked) {
            $eventArgs.Cancel = $true
        }
    })
    # Right click is provided by NotifyIcon.ContextMenuStrip. Left click shows the same menu.
    $script:tray.Add_BalloonTipClicked({ Show-Dashboard })
    $script:tray.Add_MouseClick({
        param($sender, $eventArgs)
        if ($eventArgs.Button -eq [Windows.Forms.MouseButtons]::Left) {
            if ($script:menu.Visible) { $script:menu.Close() }
            else { $script:menu.Show([Windows.Forms.Cursor]::Position, [Windows.Forms.ToolStripDropDownDirection]::AboveLeft) }
        }
    })
    $script:timer = New-Object Windows.Forms.Timer
    # Polls the already-running worker without blocking the UI.
    $script:timer.Interval = 500
    $script:timer.Add_Tick({
        if ($null -eq $script:worker) { return }
        if (-not $script:worker.HasExited) {
            $decision=Get-WorkerTimeoutAction $script:workerAction (([DateTimeOffset]::UtcNow-$script:workerStarted).TotalSeconds)
            if ($decision -eq 'terminate_read_only') { try { $script:worker.Kill() } catch {} }
            elseif ($decision -eq 'quarantine' -and -not $script:workerOvertime) {
                $script:workerOvertime=$true
                Set-TrayStatus (Tr 'Операция задерживается' 'Operation taking too long') 'warning' (Tr 'Восстановление может менять настройки; дождись завершения. Новые операции не запустятся.' 'Repair may be changing settings; wait for completion. New operations are blocked.')
                try { Write-RecoveryLog '[error] Repair exceeded watchdog threshold; not terminated.' } catch {}
            }
            return
        }
        $script:timer.Stop()
        $exitCode = $script:worker.ExitCode
        $quiet = $true
        $routeResult = $null
        try {
            if (Test-Path -LiteralPath $script:workerResult) {
                $res = Get-Content -LiteralPath $script:workerResult -Raw -Encoding UTF8 | ConvertFrom-Json
                if ($script:workerAction -eq 'Auto' -and $res.notify -and -not $res.ok) { $quiet = $false }
                Refresh-HealthSummary
                if ($res.routes) { $routeResult = $res.routes; Show-TrayResult ([string]$res.message) $true $true }
                else {
                    $detail = [string]$res.message
                    if (-not $res.ok) { $detail += '; ' + (Get-NextAction $res.diagnostic) }
                    Show-TrayResult $detail ([bool]$res.ok -and $exitCode -eq 0) $quiet
                }
            } else {
                Show-TrayResult (Tr "Операция завершилась без результата (код $exitCode). Проверь журнал." "Operation ended without a result (code $exitCode). Check the log.") $false $quiet
            }
        } catch { Show-TrayResult ((Tr 'Ошибка чтения результата: ' 'Could not read the result: ') + $_.Exception.Message) $false $quiet }
        finally {
            Remove-Item -LiteralPath $script:workerResult -ErrorAction SilentlyContinue
            $script:worker.Dispose()
            $script:worker = $null
            Set-TrayBusy $false
        }
        if ($routeResult) { $script:lastRouteResults=$routeResult; $script:menu.Close(); try { Show-Dashboard 'route'; Update-DashboardRoute $script:dashboard.Tag.routePanel $routeResult } catch { Show-Message $_.Exception.Message $true } }
        Refresh-OpenDashboard
    })
    $script:networkDue = [long]0
    $script:networkLastTick = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds()
    $script:networkWatching = $false
    try { Initialize-NetworkWatcher; $script:networkWatching = $true } catch {}
    $script:networkTimer = New-Object Windows.Forms.Timer
    $script:networkTimer.Interval = 2000
    $script:networkTimer.Add_Tick({
        if ($script:shutdownEvent.WaitOne(0)) { $script:exitRequested=$true; $script:autoTimer.Stop() }
        if ($script:exitRequested) {
            if ($null -eq $script:worker -and $null -eq $script:updateWorker) { [Windows.Forms.Application]::Exit() }
            return
        }
        $now = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds()
        $changed = ($now - $script:networkLastTick -gt 15)
        $script:networkLastTick = $now
        if ($script:networkWatching -and [GeminiNetworkWatcher]::Consume()) { $changed = $true }
        $decision = Update-NetworkCheck $script:networkDue $now $changed $script:autoEnabled ($null -ne $script:worker -or $null -ne $script:updateWorker)
        $script:networkDue = $decision.due
        if ($decision.run) {
            $script:autoTimer.Stop(); $script:autoTimer.Start()
            Start-TrayAction 'Auto'
        }
    })
    $script:networkTimer.Start()
    $script:autoTimer = New-Object Windows.Forms.Timer
    $script:autoTimer.Interval = 60000
    $script:autoTimer.Add_Tick({
        if (-not $script:autoEnabled -or $null -ne $script:worker -or $null -ne $script:updateWorker) { return }
        $script:networkDue = [long]0
        Start-TrayAction 'Auto'
    })
    $script:autoItem.Add_Click({
        try { Set-AutoRecoveryEnabled (-not $script:autoEnabled) }
        catch { Show-TrayResult $_.Exception.Message $false }
    })
    $script:saveProxyItem.Add_Click({ Save-ProxyFromMenu })
    $script:proxyInput.Add_KeyDown({
        param($sender,$eventArgs)
        if ($eventArgs.KeyCode -eq [Windows.Forms.Keys]::Enter) {
            $eventArgs.Handled = $true
            $eventArgs.SuppressKeyPress = $true
            Save-ProxyFromMenu
            $script:menu.Close()
        }
    })
    $script:updateTimer = New-Object Windows.Forms.Timer
    $script:updateTimer.Interval = 700
    $script:updateTimer.Add_Tick({
        if ($null -eq $script:updateWorker -or -not $script:updateWorker.HasExited) { return }
        # Wait for any connection worker before applying a release.
        if ($null -ne $script:worker) { return }
        $script:updateTimer.Stop()
        $res = $null
        try {
            if (Test-Path -LiteralPath $script:updateResultFile) {
                $res = Get-Content -LiteralPath $script:updateResultFile -Raw -Encoding UTF8 | ConvertFrom-Json
            }
        } catch { $res = $null }
        finally {
            Remove-Item -LiteralPath $script:updateResultFile -ErrorAction SilentlyContinue
            $script:updateWorker.Dispose()
            $script:updateWorker = $null
            $script:checkUpdatesItem.Enabled = $true
            $script:updateSourceItem.Enabled = $true
            Set-TrayBusy $false
        }
        if ($res -and $res.ok -and $res.action -eq 'apply') {
            try { Start-ApplyDownloadedUpdate ([string]$res.stageId) }
            catch { Show-TrayResult $_.Exception.Message $false }
        } elseif ($script:updateManual) {
            if ($res) { Set-TrayStatus ([string]$res.message) $(if ($res.ok) { 'idle' } else { 'warning' }) }
            else { Set-TrayStatus (Tr 'Проверка обновлений не завершилась' 'Update check did not finish') 'warning' }
        }
    })
    $script:checkUpdatesItem.Add_Click({ Start-GitHubUpdateCheck $true })
    $script:updateSourceItem.Add_Click({ $script:menu.Close(); try { Configure-GitHubRepository } catch { Show-Message $_.Exception.Message $true } })
    $script:checkItem.Add_Click({ Start-TrayAction 'Check' })
    $script:recoverItem.Add_Click({ Start-TrayAction 'Recover' })
    $script:routeItem.Add_Click({ $script:menu.Close(); Show-Dashboard 'route'; Start-TrayAction 'Route' })
    $script:exportItem.Add_Click({ $script:menu.Close(); try { Export-RedactedDiagnostics } catch { Show-Message $_.Exception.Message $true } })
    $script:rollbackItem.Add_Click({ Start-GitHubUpdateCheck $true $true })
    $script:diagnosticsItem.Add_Click({ $script:menu.Close(); try { Show-Dashboard } catch { Show-Message $_.Exception.Message $true } })
    $script:historyItem.Add_Click({ $script:menu.Close(); try { Show-Dashboard 'history' } catch { Show-Message $_.Exception.Message $true } })
    $script:logItem.Add_Click({
        $script:menu.Close()
        try { Open-RecoveryLog } catch { Show-Message ((Tr 'Не удалось открыть журнал: ' 'Could not open the log: ') + $_.Exception.Message) $true }
    })
    $script:infoItem.Add_Click({ $script:menu.Close(); Show-HelpWindow })
    $script:disableItem.Add_Click({
        $script:menu.Close()
        try {
            Remove-TrayAutorun
            Show-Message (Tr 'Автозапуск отключён. Если иконка осталась, её можно закрыть через «Выход».' 'Startup disabled. If the tray icon is still visible, select Exit.')
        } catch { Show-Message $_.Exception.Message $true }
    })
    $script:exitItem.Add_Click({ $script:menu.Close(); [Windows.Forms.Application]::Exit() })
    $script:tray.Visible = $true
    [IO.File]::WriteAllText($readyPath,(@{version=$appVersion;pid=$PID;at=[DateTimeOffset]::UtcNow.ToUnixTimeSeconds()} | ConvertTo-Json -Compress),$utf8)
    try {
        Show-Onboarding
        if (-not $script:exitRequested) { Start-GitHubUpdateCheck $false }
        if ($script:autoEnabled -and -not $script:exitRequested) { $script:autoTimer.Start() }
        if (-not $script:exitRequested) { [Windows.Forms.Application]::Run() }
    }
    finally {
        $script:shutdownEvent.Dispose()
        Remove-Item -LiteralPath $readyPath -ErrorAction SilentlyContinue
        $script:networkTimer.Stop()
        $script:networkTimer.Dispose()
        if ($script:networkWatching) { [GeminiNetworkWatcher]::Stop() }
        $script:autoTimer.Stop()
        $script:autoTimer.Dispose()
        $script:timer.Stop()
        $script:timer.Dispose()
        $script:updateTimer.Stop()
        $script:updateTimer.Dispose()
        $script:tray.Visible = $false
        $script:tray.Dispose()
        $script:menu.Dispose()
        $script:iconIdle.Dispose()
        $script:iconOK.Dispose()
        $script:iconWarning.Dispose()
        $mutex.ReleaseMutex()
        $mutex.Dispose()
    }
}

try {
    switch ($Mode) {
        'Install' {
            $legacyDisabled = @(Install-Tray)
            $summary = (Tr 'Задача автозапуска зарегистрирована. Gemini Proxy Fix запускается при входе в Windows; автопроверка включается в меню.' 'Startup task registered. Gemini Proxy Fix starts when you sign in to Windows; enable automatic checks in the menu.')
            if ($legacyDisabled.Count) { $summary += ([Environment]::NewLine + (Tr 'Старые периодические задачи отключены: ' 'Previous recurring tasks disabled: ') + ($legacyDisabled -join ', ')) }
            Show-Message $summary
        }
        'Tray' { Read-ProxySelection; Show-Tray }
        'Check' { Read-ProxySelection; Invoke-Worker 'Check' }
        'Recover' { Read-ProxySelection; Invoke-Worker 'Recover' }
        'Auto' { Read-ProxySelection; Invoke-Worker 'Auto' }
        'Route' { Read-ProxySelection; Invoke-Worker 'Route' }
        'McpStatus' { if(-not(Test-McpAccess)){exit 1};if($ResultFile){[IO.File]::WriteAllText($ResultFile,(@{ok=$true;report=(New-RedactedReport (Read-HealthState) $appVersion)}|ConvertTo-Json -Depth 8 -Compress),$utf8)};exit 0 }
        'McpCheck' { if(-not(Test-McpAccess)){exit 1};$script:mcpCall=$true;Read-ProxySelection;Invoke-Worker 'Check' }
        'McpRecover' { if(-not(Test-McpAccess $true)){exit 1};$script:mcpCall=$true;Read-ProxySelection;Invoke-Worker 'Recover' }
        'Uninstall' {
            Request-TrayExit
            Remove-TrayAutorun
            Show-Message (Tr 'Автозапуск удалён. Если иконка уже запущена, выбери «Выход» в её меню.' 'Startup removed. If the tray app is running, select Exit in its menu.')
        }
    }
} catch {
    if ($Mode -eq 'Install' -or $Mode -eq 'Uninstall') { Show-Message $_.Exception.Message $true }
    else { Write-Error $_.Exception.Message -ErrorAction Continue }
    exit 1
}
