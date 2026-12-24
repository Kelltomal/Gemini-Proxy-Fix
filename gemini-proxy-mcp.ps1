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
