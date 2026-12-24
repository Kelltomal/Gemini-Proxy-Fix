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
[void](Get-Ast 'github-update.ps1')
Assert-True $true 'Both PowerShell scripts parse cleanly'
$names = @('Tr','Normalize-LocalProxy','New-Result','New-Diagnostic','Invoke-CheckOnly',
    'New-HealthState','Read-HealthState','Write-HealthState','Get-RepairDelaySeconds','Update-HealthState',
    'Invoke-RepairAndVerify','Invoke-AutoRecovery','Invoke-HealthOperation','Read-AutoRecoveryEnabled')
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
$utf8 = New-Object System.Text.UTF8Encoding($false)
$upstream = '127.0.0.1:3067'
$localProxy = 'http://127.0.0.1:53129'
$script:configError = ''
$script:explicitUpstream = $false
$script:probeUp = $true; $script:probeLocal = $true; $script:agListener = $true
$script:serviceState = 'Running'; $script:repairCalls = 0
$script:repairWorks = $false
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
    for ($i=1; $i -le 3; $i++) {
        $health = Read-HealthState; $health.nextRepairAt=0; Write-HealthState $health
        $result = Invoke-HealthOperation 'Auto'
        Assert-True ($result.notify -eq ($i -eq 3)) "New outage alert policy, attempt $i"
    }

    # Compile the actual C# WinForms renderer and exercise its type construction.
    $source = Get-Content -LiteralPath 'proxy-recovery-tray.ps1' -Raw -Encoding UTF8
    $match = [regex]::Match($source, '(?s)\$rendererSource = @''\r?\n(.*?)\r?\n''@')
    Assert-True $match.Success 'Renderer source found'
    Add-Type -AssemblyName System.Windows.Forms
    Add-Type -AssemblyName System.Drawing
    Add-Type -ReferencedAssemblies 'System.Windows.Forms.dll','System.Drawing.dll' -TypeDefinition $match.Groups[1].Value
    $renderer = [GeminiMenuRenderer]::new((New-Object GeminiMenuColors))
    Assert-True ($null -ne $renderer) 'Custom WinForms renderer compiles and constructs'
    Write-Host "Windows checks passed: $checks"
} finally { Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue }
