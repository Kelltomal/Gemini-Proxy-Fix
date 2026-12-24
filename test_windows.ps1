# Execute bounded, isolated Windows PowerShell 5.1 tests. No network, scheduled tasks or real user settings.
$ErrorActionPreference = 'Stop'
Set-Location $PSScriptRoot
$checks = 0
function Assert-True([bool]$condition,[string]$message) {
    if (-not $condition) { throw "FAILED: $message" }
    $script:checks++
    Write-Host "PASS: $message"
}
function Get-Ast([string]$name) {
    $tokens = $null; $errors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path $PSScriptRoot $name),[ref]$tokens,[ref]$errors)
    if ($errors.Count -gt 0) { throw ($name + ": " + (($errors | ForEach-Object { $_.Message }) -join '; ')) }
    return $ast
}
$ast = Get-Ast 'proxy-recovery-tray.ps1'
$updaterAst = Get-Ast 'github-update.ps1'
Assert-True $true 'Both PowerShell scripts parse cleanly'
$names = @('Tr','Normalize-LocalProxy','New-Result','New-Diagnostic','Invoke-CheckOnly',
    'New-HealthState','Read-HealthState','Write-HealthState','Get-RepairDelaySeconds','Update-HealthState',
    'Invoke-RepairAndVerify','Invoke-AutoRecovery','Invoke-HealthOperation','Read-AutoRecoveryEnabled',
    'New-ProxyProfiles','Read-ProxyProfiles','Read-ProxySelection','Save-ProxyProfile','Save-ProxySelection',
    'New-HistorySample','Write-HistorySample','Read-HistorySamples','Get-HistoryBuckets','Update-NetworkCheck',
    'Get-HistoryReason','Format-HealthTime','Add-HistoryBar','Update-HistoryView',
    'Test-SettingsSchema','Get-NextAction','Convert-TraceResponse','Get-CountryName','Get-CountryFlag','New-CountryFlagImage',
    'New-RedactedReport','Get-ReportNumber','Get-WindowsTheme','Apply-WindowTheme',
    'Get-AutoRepairBudget','Update-OutageDuration','Get-WorkerTimeoutAction','Get-FilteredEvents','Get-ComponentHashes','Write-InstallManifest','Get-InstallIntegrity',
    'Read-McpSettings','Write-McpSettings','New-McpKey','Read-McpKey','Test-McpAccess','Install-McpAdapter','Wait-TrayReady')
foreach ($name in $names) {
    $definition = @($ast.FindAll({param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq $name}, $true))
    Assert-True ($definition.Count -eq 1) "Found production function $name"
    # All function definitions are from the repository's parsed local source; the application entry point is not executed.
    Invoke-Expression $definition[0].Extent.Text
}

$script:uiLanguage = 'en'
$root = Join-Path ([IO.Path]::GetTempPath()) ('GeminiProxyFix-tests-' + [Guid]::NewGuid().ToString('N'))
[void](New-Item -ItemType Directory -Path $root)
$healthPath = Join-Path $root 'health.json'
$autoPath = Join-Path $root 'auto.json'
$configPath = Join-Path $root 'proxy.json'
$historyPath = Join-Path $root 'history'
$mcpSettingsPath=Join-Path $root 'gemini-mcp.json'
$mcpKeyPath=Join-Path $root 'gemini-mcp.key'
$mcpAdapterPath=Join-Path $root 'gemini-proxy-mcp.ps1'
$installManifestPath=Join-Path $root 'gemini-install-manifest.json'
$readyPath=Join-Path $root 'gemini-tray-ready.json'
$launcherPath=Join-Path $root 'gemini-proxy-fix-launcher.exe'
$appVersion='2.0.0';$script:mcpCall=$false
function Get-OwnedTrayTask { [pscustomobject]@{State='Running'} }
$utf8 = New-Object System.Text.UTF8Encoding($false)
$upstream = '127.0.0.1:3067'
$localProxy = 'http://127.0.0.1:53129'
$script:configError = ''
$script:explicitUpstream = $false
$script:probeUp = $true; $script:probeLocal = $true; $script:agListener = $true
$script:serviceState = 'Running'; $script:repairCalls = 0
$script:repairWorks = $false
$script:compatibility = 'compatible'; $script:foreignListener = $false
function Get-CompatibilityStatus { return $script:compatibility }
function Get-PortOwners([int]$port) { if ($script:foreignListener -and $port -eq 53129) { [pscustomobject]@{port=53129;pid=1234;name='other_process'} } }
# Only external I/O boundaries are replaced. All decisions use the production functions.
function Get-ProxyProbe([string]$proxy) {
    $ok = if ($proxy -eq $localProxy) { $script:probeLocal } else { $script:probeUp }
    return [pscustomobject]@{ok=$ok; code=$(if($ok){401}else{502}); ms=123}
}
function Test-UpstreamListener([int]$port) { return $true }
function Test-Port([int]$port) { return $script:agListener }
function Get-DnsTaskState { return $script:serviceState }
function Write-RecoveryLog([string]$message) {}
function Invoke-Recovery {
    $script:repairCalls++
    if ($script:repairWorks) {
        $script:probeLocal = $true
        return (New-Result $true 'Test repair succeeded')
    }
    return (New-Result $false 'Test repair failed')
}
try {
    Assert-True (-not (Read-AutoRecoveryEnabled)) 'Auto mode is off on a clean installation'
    $result = Invoke-HealthOperation 'Check'
    Assert-True ($result.ok -and $result.diagnostic.state -eq 'healthy' -and $result.diagnostic.googleMs -eq 123) 'Healthy route includes stage diagnostics and latency'
    Assert-True ($script:repairCalls -eq 0) 'Manual check never repairs'
    Assert-True (-not $result.notify) 'First healthy check is not a notification'
    Assert-True ((Read-HealthState).checks -eq 1) 'Check count persists'
    [IO.File]::WriteAllText($autoPath,'{"enabled":true}',$utf8)
    $script:probeUp = $false
    $result = Invoke-HealthOperation 'Auto'
    Assert-True (-not $result.ok -and $result.diagnostic.state -eq 'upstream' -and $script:repairCalls -eq 0) 'Unavailable upstream never triggers repair'
    Assert-True (-not $result.notify) 'A routine outage remains silent'
    $result = Invoke-HealthOperation 'Auto'
    Assert-True (-not $result.notify -and (Read-HealthState).outages -eq 1) 'Repeated outage does not notify or count again'
    $script:probeUp = $true; $script:probeLocal = $false; $script:serviceState = 'Ready'; $script:agListener = $false
    $result = Invoke-HealthOperation 'Auto'
    Assert-True ($result.diagnostic.state -eq 'service' -and $script:repairCalls -eq 0 -and -not $result.notify) 'Stopped AI Unlocker is not restarted by auto mode'
    $script:serviceState = 'Running'; $script:agListener = $true
    $result = Invoke-HealthOperation 'Auto'
    $health = Read-HealthState
    Assert-True ($result.diagnostic.state -eq 'api' -and $script:repairCalls -eq 1 -and $health.failedRepairCount -eq 1 -and $health.nextRepairAt -gt [DateTimeOffset]::UtcNow.ToUnixTimeSeconds() -and -not $result.notify) 'First failed repair persists a retry delay and stays silent'
    $result = Invoke-HealthOperation 'Auto'
    Assert-True ($script:repairCalls -eq 1 -and -not $result.notify) 'Cooldown suppresses repeated repair while checks continue'
    $health.nextRepairAt = 0; Write-HealthState $health
    $result = Invoke-HealthOperation 'Auto'
    $health = Read-HealthState
    Assert-True ($script:repairCalls -eq 2 -and $health.failedRepairCount -eq 2 -and -not $result.notify) 'Second failed repair increases the cooldown and stays silent'
    Assert-True ((Get-RepairDelaySeconds 1) -eq 120 -and (Get-RepairDelaySeconds 2) -eq 240 -and (Get-RepairDelaySeconds 3) -eq 480 -and (Get-RepairDelaySeconds 4) -eq 900) 'Backoff is bounded at 15 minutes'
    $health.nextRepairAt = 0; Write-HealthState $health
    $result = Invoke-HealthOperation 'Auto'
    $health = Read-HealthState
    Assert-True ($result.notify -and $health.failedRepairCount -eq 3 -and $health.criticalNotified -and $script:repairCalls -eq 3) 'Third failed repair triggers a single persistent critical alert'
    $result = Invoke-HealthOperation 'Auto'
    Assert-True (-not $result.notify -and $script:repairCalls -eq 3) 'No duplicate critical alert during cooldown'
    $health.nextRepairAt = 0; Write-HealthState $health
    $result = Invoke-HealthOperation 'Auto'
    Assert-True ($script:repairCalls -eq 3 -and -not $result.notify) 'Three automatic repair opportunities per hour cap further attempts'
    $health=Read-HealthState; $health.autoRepairTimes=@(); $health.nextRepairAt=0; Write-HealthState $health
    $result = Invoke-HealthOperation 'Auto'
    $health = Read-HealthState
    Assert-True (-not $result.notify -and $health.criticalNotified -and $script:repairCalls -eq 4) 'No duplicate critical alert after subsequent failed repair'
    $health.nextRepairAt = 0; Write-HealthState $health
    $script:repairWorks = $true
    $result = Invoke-HealthOperation 'Auto'
    $health = Read-HealthState
    Assert-True ($result.ok -and -not $result.notify -and $health.successfulRecoveries -eq 1 -and $health.repairAttempts -eq 5) 'Verified recovery increments statistics silently'
    Assert-True ($health.nextRepairAt -eq 0 -and $health.failedRepairCount -eq 0 -and -not $health.criticalNotified) 'Healthy route clears backoff and allows future critical alerts'
    $result = Invoke-HealthOperation 'Auto'
    Assert-True (-not $result.notify -and $script:repairCalls -eq 5) 'Healthy repeat is quiet and does not repair'
    [IO.File]::WriteAllText($autoPath,'{"enabled":false}',$utf8)
    $script:probeLocal = $false
    $result = Invoke-HealthOperation 'Auto'
    Assert-True ($script:repairCalls -eq 5 -and -not $result.diagnostic) 'Disabled automatic repair performs no checks'
    $result = Invoke-HealthOperation 'Recover'
    Assert-True ($result.ok -and $script:repairCalls -eq 6 -and -not $result.notify) 'Manual repair remains available and quiet with autowork disabled'
    Assert-True ((Read-HealthState).successfulRecoveries -eq 2) 'Manual recovery of an outage is recorded'
    [IO.File]::WriteAllText($autoPath,'{"enabled":true}',$utf8)
    $script:repairWorks = $false; $script:probeLocal = $false
    $health=Read-HealthState;$health.autoRepairTimes=@();Write-HealthState $health
    for ($i=1; $i -le 3; $i++) {
        $health = Read-HealthState; $health.nextRepairAt=0; Write-HealthState $health
        $result = Invoke-HealthOperation 'Auto'
        Assert-True ($result.notify -eq ($i -eq 3)) "New outage alert policy, attempt $i"
    }

    # The default preserves the existing non-explicit Karing setting.
    Read-ProxySelection
    Assert-True ($script:proxyProfiles.active -eq 'karing' -and -not $script:explicitUpstream -and -not $script:proxyProfiles.profiles.hoss) 'Clean installation leaves unknown Hoss port unset'
    [IO.File]::WriteAllText($configPath,'{"upstream":"127.0.0.1:4321"}',$utf8)
    Read-ProxySelection
    Assert-True ($script:proxyProfiles.active -eq 'custom' -and $upstream -eq '127.0.0.1:4321' -and $script:explicitUpstream) 'Legacy custom proxy selection migrates unchanged'
    [void](Save-ProxyProfile 'hoss' '8080')
    [void](Save-ProxyProfile 'karing' '3068')
    $profiles = Read-ProxyProfiles
    Assert-True ($profiles.active -eq 'karing' -and $profiles.upstream -eq '127.0.0.1:3068' -and $profiles.profiles.hoss -eq '127.0.0.1:8080' -and $profiles.profiles.custom -eq '127.0.0.1:4321') 'Profile switching preserves the other saved endpoints'
    $rejected = $false
    try { [void](Save-ProxyProfile 'hoss' '53129') } catch { $rejected = $true }
    Assert-True ($rejected -and (Read-ProxyProfiles).active -eq 'karing') 'Invalid reserved port does not change the active profile'
    [void](Save-ProxyProfile 'hoss' $profiles.profiles.hoss)
    Assert-True ((Read-ProxyProfiles).upstream -eq '127.0.0.1:8080') 'Switching to saved Hoss persists its address'
    $decision = Update-NetworkCheck 0 100 $true $false $false
    Assert-True (-not $decision.run -and $decision.due -eq 0) 'Network change never schedules auto work while disabled'
    $decision = Update-NetworkCheck 0 100 $true $true $false
    Assert-True (-not $decision.run -and $decision.due -eq 105) 'Network event is debounced'
    $decision = Update-NetworkCheck $decision.due 104 $true $true $false
    Assert-True ($decision.due -eq 109 -and -not $decision.run) 'Repeated event extends debounce'
    $decision = Update-NetworkCheck $decision.due 110 $false $true $true
    Assert-True ($decision.due -eq 109 -and -not $decision.run) 'Pending event waits for running worker or updater'
    $decision = Update-NetworkCheck $decision.due 111 $false $true $false
    Assert-True ($decision.run -and $decision.due -eq 0) 'Coalesced check runs once when idle'
    $decision = Update-NetworkCheck 0 112 $false $true $false
    Assert-True (-not $decision.run) 'No duplicate event check'
    $now = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds()
    $samples = @(Read-HistorySamples $now 24)
    Assert-True ($samples.Count -gt 5 -and @($samples | Where-Object {$_.repaired -and $_.state -ne 'healthy' -and $_.final -eq 'healthy'}).Count -gt 0) 'History records the original reason even after successful recovery'
    $fixture = @(
        [pscustomobject]@{at=$now-10;state='healthy';ms=100},
        [pscustomobject]@{at=$now-20;state='api';ms=$null},
        [pscustomobject]@{at=$now-30;state='healthy';ms=200},
        [pscustomobject]@{at=$now-25*3600;state='healthy';ms=350},
        [pscustomobject]@{at=$now-8*86400;state='healthy';ms=400}
    )
    $buckets = @(Get-HistoryBuckets $fixture $now 24)
    Assert-True ($buckets.Count -eq 24 -and $buckets[-1].total -eq 3 -and $buckets[-1].availability -eq 66.7 -and $buckets[-1].latency -eq 150) '24-hour view uses actual sample success and latency'
    Assert-True ($null -eq $buckets[0].availability -and $null -eq $buckets[0].latency) 'Missing samples are not counted as outages or zero latency'
    $week = @(Get-HistoryBuckets $fixture $now 168)
    Assert-True ($week.Count -eq 28 -and ($week | Measure-Object total -Sum).Sum -eq 4) 'Seven-day history excludes old samples'
    $oldDate = [DateTimeOffset]::FromUnixTimeSeconds($now-10*86400).UtcDateTime.ToString('yyyy-MM-dd')
    $oldPath = Join-Path $historyPath ($oldDate+'.jsonl')
    [IO.File]::WriteAllText($oldPath,'{}',$utf8)
    Write-HistorySample $result $now
    Assert-True (-not (Test-Path -LiteralPath $oldPath)) 'Daily history outside the retention window is pruned'

    Assert-True (Test-SettingsSchema ([pscustomobject]@{own_proxy='127.0.0.1:3067';own_proxy_enabled=$true;custom_dns='9.9.9.9';own_proxy_at=[long]123})) 'Known AI Unlocker schema accepted'
    Assert-True (-not (Test-SettingsSchema ([pscustomobject]@{own_proxy=@{port=3067};own_proxy_enabled='true';custom_dns='9.9.9.9'}))) 'Changed AI Unlocker schema rejected'
    Assert-True (-not (Test-SettingsSchema ([pscustomobject]@{own_proxy='';own_proxy_enabled=$false}))) 'Missing known fields rejected'
    $script:probeUp=$true;$script:probeLocal=$false;$script:serviceState='Running';$script:agListener=$true
    $script:configError='';$script:explicitUpstream=$false
    $beforeCalls=$script:repairCalls
    $script:compatibility='unknown_schema'
    $result=Invoke-HealthOperation 'Auto'
    Assert-True ($result.diagnostic.state -eq 'compatibility' -and $script:repairCalls -eq $beforeCalls -and -not $result.notify) 'Incompatible settings block automatic repair'
    $result=Invoke-HealthOperation 'Recover'
    Assert-True ($result.diagnostic.state -eq 'compatibility' -and $script:repairCalls -eq $beforeCalls) 'Incompatible settings block manual repair'
    $script:compatibility='compatible'; $script:foreignListener=$true
    $result=Invoke-HealthOperation 'Auto'
    Assert-True ($result.diagnostic.state -eq 'conflict' -and $result.diagnostic.conflicts[0].pid -eq 1234 -and $script:repairCalls -eq $beforeCalls) 'Foreign listener is identified without terminating or restarting'
    $result=Invoke-HealthOperation 'Recover'
    Assert-True ($result.diagnostic.state -eq 'conflict' -and $script:repairCalls -eq $beforeCalls) 'Conflict also blocks manual repair'
    Assert-True ((Get-NextAction $result.diagnostic) -match 'release the port') 'Conflict recommends a concrete non-destructive action'
    $trace=Convert-TraceResponse @('ip=203.0.113.42','loc=FI','uag=secret-user-agent','colo=HEL')
    Assert-True ($trace.ip -eq '203.0.113.42' -and $trace.country -eq 'FI') 'Cloudflare trace extracts only validated IP and country'
    $trace=Convert-TraceResponse @('ip=invalid','loc=US')
    Assert-True (-not $trace.ip -and -not $trace.country) 'Invalid IP cannot produce a country result'
    $trace=Convert-TraceResponse @('ip=2001:db8::1','loc=US')
    Assert-True ($trace.ip -eq '2001:db8::1' -and (Get-CountryFlag 'US').Length -eq 4 -and (Get-CountryName 'US') -eq 'United States') 'IPv6, country name and flag supported'
    $health=Read-HealthState
    $health.lastDiagnostic | Add-Member -NotePropertyName upstreamAddress -NotePropertyValue 'private-IP-123' -Force
    $health.lastDiagnostic | Add-Member -NotePropertyName googleMs -NotePropertyValue 'secret-token-456' -Force
    $report=New-RedactedReport $health '1.9.3' | ConvertTo-Json -Depth 5
    Assert-True ($report -notmatch 'private-IP-123|secret-token-456|other_process|1234|upstreamAddress' -and $report -match 'conflictCount') 'Export report excludes IPs, raw fields, process names and PIDs'
    foreach ($name in @('Convert-ReleaseMetadata','Select-PreviousStableRelease','Test-SkippedVersion','Save-SkippedVersion')) {
        $definition=@($updaterAst.FindAll({param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq $name},$true))
        Assert-True ($definition.Count -eq 1) "Found updater function $name"
        Invoke-Expression $definition[0].Extent.Text
    }
    function TestRelease([string]$v,[bool]$pre=$false,[bool]$bad=$false) {
        $name='Gemini-Proxy-Fix-v'+$v+'.zip'
        return [pscustomobject]@{tag_name="v$v";draft=$false;prerelease=$pre;body='Test';assets=@([pscustomobject]@{name=$name;state='uploaded';size=123;digest=$(if($bad){'missing'}else{'sha256:'+('a'*64)});browser_download_url="https://github.com/owner/repo/releases/download/v$v/$name"})}
    }
    $previous=Select-PreviousStableRelease @((TestRelease '1.9.0'),(TestRelease '1.9.2'),(TestRelease '1.9.3'),(TestRelease '1.9.4'),(TestRelease '1.9.2' $true),(TestRelease '1.9.2' $false $true)) '1.9.3' 'owner/repo'
    Assert-True ($previous.version -eq '1.9.2' -and $previous.hash -eq ('a'*64)) 'Rollback chooses latest older verified stable package, never current or newer'
    $skipPath=Join-Path $root 'skip.json'
    Save-SkippedVersion '2.0.0'
    Assert-True ((Test-SkippedVersion '2.0.0' $false) -and -not (Test-SkippedVersion '2.0.1' $false) -and -not (Test-SkippedVersion '2.0.0' $true)) 'Skip suppresses only that version during automatic checks'
    $budget=@(Get-AutoRepairBudget @(4999,5000,5001,8000,8600,8700) 8600)
    Assert-True ($budget.Count -eq 3 -and $budget[0] -eq 5001) 'Rolling one-hour budget excludes expired and future timestamps'
    $duration=New-HealthState
    Update-OutageDuration $duration ([pscustomobject]@{diagnostic=@{state='api'}}) 1000
    Update-OutageDuration $duration ([pscustomobject]@{diagnostic=@{state='api'}}) 1040
    Update-OutageDuration $duration ([pscustomobject]@{diagnostic=@{state='healthy'}}) 1080
    Assert-True ($duration.lastOutageSeconds -eq 80 -and $duration.closedOutages -eq 1 -and $duration.outageStartedAt -eq 0) 'Observed outage interval is measured once'
    Assert-True ((Get-WorkerTimeoutAction 'Route' 51) -eq 'terminate_read_only' -and (Get-WorkerTimeoutAction 'Recover' 181) -eq 'quarantine' -and (Get-WorkerTimeoutAction 'Check' 30) -eq 'wait') 'Watchdog never kills potentially mutating repairs'
    [IO.File]::WriteAllText((Join-Path $root 'proxy-recovery.log'),"[error] example failure`n[check] check completed`nUpdate: applied",$utf8)
    Assert-True (@(Get-FilteredEvents 'error').Count -eq 1 -and @(Get-FilteredEvents 'update').Count -eq 1 -and @(Get-FilteredEvents 'all').Count -eq 3) 'Log filters separate structured and legacy event categories'
    $mcpKey=New-McpKey
    Assert-True ($mcpKey -cmatch '^[a-f0-9]{64}$' -and ([IO.File]::ReadAllText($mcpKeyPath) -notmatch [regex]::Escape($mcpKey))) 'MCP key is random hex and encrypted on disk'
    $oldEnv=$env:GEMINI_PROXY_FIX_MCP_KEY
    try {
        $env:GEMINI_PROXY_FIX_MCP_KEY=$mcpKey
        Assert-True (-not (Test-McpAccess)) 'MCP disabled by default even with valid key'
        Write-McpSettings $true $false
        Assert-True ((Test-McpAccess) -and -not (Test-McpAccess $true)) 'Verified key permits diagnostics but not repair'
        Write-McpSettings $true $true
        Assert-True (Test-McpAccess $true) 'Repair requires separate permission'
        [void](New-McpKey)
        Assert-True (-not (Test-McpAccess)) 'Rotating key immediately revokes old clients'
        Install-McpAdapter
        Assert-True (Test-Path -LiteralPath $mcpAdapterPath) 'MCP adapter is installed from embedded source'
        [void](Get-Ast 'gemini-proxy-mcp.ps1')
        $embedded=Get-Content -LiteralPath $mcpAdapterPath -Raw -Encoding UTF8
        $standalone=Get-Content -LiteralPath (Join-Path $PSScriptRoot 'gemini-proxy-mcp.ps1') -Raw -Encoding UTF8
        Assert-True (($embedded.TrimEnd() -replace '\r') -eq ($standalone.TrimEnd() -replace '\r')) 'Embedded adapter matches reviewed source'
        # Run stdio protocol in an isolated local-app-data directory to test discovery and key rejection.
        $isolated=Join-Path $root 'mcp-test';$isolatedRoot=Join-Path $isolated 'AGUnlocker'
        [void](New-Item -ItemType Directory -Path $isolatedRoot -Force)
        Copy-Item -LiteralPath $mcpSettingsPath,$mcpKeyPath -Destination $isolatedRoot
        $info=[Diagnostics.ProcessStartInfo]::new()
        $info.FileName=Join-Path $env:WINDIR 'System32\WindowsPowerShell\v1.0\powershell.exe'
        $info.Arguments='-NoProfile -NonInteractive -File "'+$mcpAdapterPath+'"'
        $info.UseShellExecute=$false;$info.RedirectStandardInput=$true;$info.RedirectStandardOutput=$true;$info.RedirectStandardError=$true;$info.CreateNoWindow=$true
        $info.EnvironmentVariables['LOCALAPPDATA']=$isolated
        $info.EnvironmentVariables['GEMINI_PROXY_FIX_MCP_KEY']=(Read-McpKey)
        $process=[Diagnostics.Process]::Start($info)
        try {
            $process.StandardInput.WriteLine('{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-11-25"}}')
            $process.StandardInput.WriteLine('{"jsonrpc":"2.0","id":2,"method":"tools/list"}')
            $process.StandardInput.WriteLine('{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"proxy_recover","arguments":{}}}')
            $process.StandardInput.Close()
            $output=$process.StandardOutput.ReadToEndAsync();$errors=$process.StandardError.ReadToEndAsync()
            if(-not $process.WaitForExit(20000)){ $process.Kill();throw 'MCP protocol test timed out' }
            $responses=@($output.Result -split '\r?\n' | Where-Object {$_} | ForEach-Object {$_|ConvertFrom-Json})
            Write-Host ('MCP test: exit='+$process.ExitCode+' responses='+$responses.Count+' handshake='+$responses[0].result.protocolVersion+' tools='+@($responses[1].result.tools).Count+' denied='+$responses[2].result.isError+' rpcErrors='+(@($responses | ForEach-Object {$_.error.code}) -join ','))
            Assert-True ($responses.Count -eq 3 -and $responses[0].result.protocolVersion -eq '2025-11-25' -and @($responses[1].result.tools).Count -eq 3 -and $responses[2].result.isError) 'MCP stdio handshake and tool list work; repair without confirmation is denied'
        }finally{$process.Dispose()}
    }finally{$env:GEMINI_PROXY_FIX_MCP_KEY=$oldEnv}
    # Compile the actual C# WinForms renderer and exercise its type construction.
    $source = Get-Content -LiteralPath 'proxy-recovery-tray.ps1' -Raw -Encoding UTF8
    $match = [regex]::Match($source, '(?s)\$rendererSource = @''\r?\n(.*?)\r?\n''@')
    Assert-True $match.Success 'Renderer source found'
    Add-Type -AssemblyName System.Windows.Forms
    Add-Type -AssemblyName System.Drawing
    Add-Type -ReferencedAssemblies 'System.Windows.Forms.dll','System.Drawing.dll' -TypeDefinition $match.Groups[1].Value
    $renderer = [GeminiMenuRenderer]::new((New-Object GeminiMenuColors))
    Assert-True ($null -ne $renderer) 'Custom WinForms renderer compiles and constructs'
    $networkMatch = [regex]::Match($source, '(?s)\$networkSource = @''\r?\n(.*?)\r?\n''@')
    Assert-True $networkMatch.Success 'Network watcher source found'
    Add-Type -TypeDefinition $networkMatch.Groups[1].Value
    Assert-True (-not [GeminiNetworkWatcher]::Consume()) 'Network watcher compiles and starts with no pending signal'
    $watcherType = [GeminiNetworkWatcher]
    $addressHandler = $watcherType.GetMethod('Address',[Reflection.BindingFlags]'Static,NonPublic')
    [void]$addressHandler.Invoke($null,@($null,[EventArgs]::Empty))
    Assert-True ([GeminiNetworkWatcher]::Consume() -and -not [GeminiNetworkWatcher]::Consume()) 'Actual event callback emits one consumable signal'
    $dpiMatch=[regex]::Match($source,'(?s)\$dpiSource = @''\r?\n(.*?)\r?\n''@')
    Assert-True $dpiMatch.Success 'DPI awareness source found'
    Add-Type -TypeDefinition $dpiMatch.Groups[1].Value
    $flagImage=New-CountryFlagImage 'FI'
    Assert-True ($flagImage.Width -eq 48 -and $flagImage.Height -eq 30) 'Native flag bitmap renders even without Windows flag emoji support'
    $flagImage.Dispose()
    Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'proxy-recovery-tray.ps1'),(Join-Path $PSScriptRoot 'github-update.ps1') -Destination $root
    $launcherSource=Get-Content -LiteralPath (Join-Path $PSScriptRoot 'launcher.cs') -Raw
    Add-Type -TypeDefinition $launcherSource -Language CSharp -ReferencedAssemblies 'System.dll','System.Windows.Forms.dll' -OutputAssembly $launcherPath -OutputType WindowsApplication | Out-Null
    Write-InstallManifest
    Assert-True (@(Get-InstallIntegrity | Where-Object {-not $_.ok}).Count -eq 0) 'Installed component hash, version and owned task checks pass'
    Add-Content -LiteralPath (Join-Path $root 'github-update.ps1') '# simulated modification'
    Assert-True (@(Get-InstallIntegrity | Where-Object {$_.name -eq 'files' -and -not $_.ok}).Count -eq 1) 'Self-check detects changed installed file'

    # Exercise history rendering against native WinForms controls without showing a window.
    $form = New-Object Windows.Forms.Form
    $a = New-Object Windows.Forms.Panel; $a.Size = [Drawing.Size]::new(652,80)
    $l = New-Object Windows.Forms.Panel; $l.Size = [Drawing.Size]::new(652,80)
    $tooltip = New-Object Windows.Forms.ToolTip
    $form.Tag = [pscustomobject]@{availability=$a;latency=$l;summary=(New-Object Windows.Forms.Label);scale=(New-Object Windows.Forms.Label);period=(New-Object Windows.Forms.Label);reasonTitle=(New-Object Windows.Forms.Label);reasons=(New-Object Windows.Forms.ListBox);tooltip=$tooltip}
    try {
        $form.BackColor=[Drawing.Color]::FromArgb(14,21,32)
        Apply-WindowTheme $form 'light'
        Assert-True ($form.BackColor.R -gt 220 -and $form.ForeColor.R -lt 60) 'Light theme uses readable foreground and background'
        Update-HistoryView $form 24
        Assert-True ($a.Controls.Count -ge 24 -and $l.Controls.Count -eq 24 -and $form.Tag.reasons.Items.Count -gt 0) '24-hour native chart renders bars and failure reasons'
        Update-HistoryView $form 168
        Assert-True ($a.Controls.Count -ge 28 -and $l.Controls.Count -eq 28) 'Seven-day chart refreshes rather than appending stale bars'
    } finally { $tooltip.Dispose(); $a.Dispose(); $l.Dispose(); $form.Dispose() }
    Write-Host "Windows checks passed: $checks"
} finally { Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue }
