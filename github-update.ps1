[CmdletBinding()]
param(
    [ValidateSet('Check','Apply')][string]$Mode = 'Check',
    [string]$Repository = '',
    [string]$CurrentVersion = '1.8.0',
    [string]$ResultFile = '',
    [string]$StageId = '',
    [int]$ParentPid = 0
)
$ErrorActionPreference = 'Stop'
$root = Join-Path $env:LOCALAPPDATA 'AGUnlocker'
$updateRoot = Join-Path $root 'gemini-updates'
$taskName = 'AG Unlocker Proxy Recovery Tray'
$sourcePath = Join-Path $root 'proxy-recovery-tray.github.json'
$utf8 = [Text.UTF8Encoding]::new($false)
$windowsPS = Join-Path $env:WINDIR 'System32\WindowsPowerShell\v1.0\powershell.exe'
$launcherPath = Join-Path $root 'gemini-proxy-fix-launcher.exe'
$files = @('proxy-recovery-tray.ps1','github-update.ps1','version.json','update-source.json','Install.cmd','README.txt','launcher.cs')
function Normalize-Repository([string]$value) {
    $value = $value.Trim().TrimEnd('/')
    $value = $value -replace '^https://github\.com/', ''
    $value = $value -replace '\.git$', ''
    if ($value -notmatch '^[A-Za-z0-9][A-Za-z0-9-]{0,38}/[A-Za-z0-9_.-]{1,100}$' -or ($value.Split('/')[1] -in @('.','..'))) {
        throw 'Укажи GitHub-репозиторий в формате owner/repo.'
    }
    return $value
}
function Write-Result($value) {
    if ($ResultFile) { [IO.File]::WriteAllText($ResultFile, ($value | ConvertTo-Json -Depth 8 -Compress), $utf8) }
}
function Write-UpdateLog([string]$message) {
    try { Add-Content -LiteralPath (Join-Path $root 'proxy-recovery.log') -Value ('{0:yyyy-MM-dd HH:mm:ss} Update: {1}' -f (Get-Date), $message) -Encoding UTF8 } catch {}
}
function Get-LatestStableRelease([string]$repo) {
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    $headers = @{Accept='application/vnd.github+json';'User-Agent'='GeminiProxyFix-Update'}
    $release = Invoke-RestMethod -Uri "https://api.github.com/repos/$repo/releases/latest" -Headers $headers -TimeoutSec 15
    if ($release.draft -or $release.prerelease -or $release.tag_name -notmatch '^v(\d+\.\d+\.\d+)$') {
        throw 'Последний релиз не является стабильным semver-релизом.'
    }
    $releaseVersion = $Matches[1]
    $tag = 'v' + $releaseVersion
    $name = 'Gemini-Proxy-Fix-' + $tag + '.zip'
    $assets = @($release.assets | Where-Object { $_.name -ceq $name -and $_.state -eq 'uploaded' })
    if ($assets.Count -ne 1) { throw "В релизе отсутствует архив $name." }
    $asset = $assets[0]
    if ($asset.digest -notmatch '^sha256:([a-fA-F0-9]{64})$') { throw 'GitHub не предоставил контрольную сумму SHA-256 архива.' }
    $hash = $Matches[1].ToLowerInvariant()
    $expectedUrl = "https://github.com/$repo/releases/download/$tag/$name"
    if ($asset.browser_download_url -ne $expectedUrl -or [long]$asset.size -lt 1 -or [long]$asset.size -gt 20971520) {
        throw 'Некорректный адрес или размер обновления.'
    }
    return [pscustomobject]@{version=$releaseVersion;tag=$tag;name=$name;url=$expectedUrl;hash=$hash;size=[long]$asset.size;notes=[string]$release.body}
}
function Show-UpdatePrompt($release,[string]$repo) {
    Add-Type -AssemblyName System.Windows.Forms
    Add-Type -AssemblyName System.Drawing
    $form = New-Object Windows.Forms.Form
    $form.Text = 'Gemini Proxy Fix | Обновление'
    $form.ClientSize = [Drawing.Size]::new(490,290)
    $form.StartPosition = [Windows.Forms.FormStartPosition]::CenterScreen
    $form.FormBorderStyle = [Windows.Forms.FormBorderStyle]::FixedDialog
    $form.MinimizeBox = $false
    $form.MaximizeBox = $false
    $form.BackColor = [Drawing.Color]::FromArgb(18,25,38)
    $form.ForeColor = [Drawing.Color]::FromArgb(235,240,248)
    $form.TopMost = $true
    $form.Font = [Drawing.Font]::new('Segoe UI', [single]10)
    $title = New-Object Windows.Forms.Label
    $title.Text = 'Доступно обновление'
    $title.Font = [Drawing.Font]::new('Segoe UI',[single]18,[Drawing.FontStyle]::Bold)
    $title.Location = [Drawing.Point]::new(22,18); $title.Size = [Drawing.Size]::new(446,38)
    $form.Controls.Add($title)
    $version = New-Object Windows.Forms.Label
    $version.Text = "$CurrentVersion  →  $($release.version)"
    $version.ForeColor = [Drawing.Color]::FromArgb(104,163,255)
    $version.Location = [Drawing.Point]::new(22,60); $version.Size = [Drawing.Size]::new(446,30)
    $version.Font = [Drawing.Font]::new('Segoe UI',[single]13,[Drawing.FontStyle]::Bold)
    $form.Controls.Add($version)
    $notes = New-Object Windows.Forms.TextBox
    $notes.Multiline = $true; $notes.ReadOnly = $true
    $notes.ScrollBars = [Windows.Forms.ScrollBars]::Vertical
    $notes.BackColor = [Drawing.Color]::FromArgb(28,39,56)
    $notes.ForeColor = $form.ForeColor
    $notes.BorderStyle = [Windows.Forms.BorderStyle]::FixedSingle
    $notes.Location = [Drawing.Point]::new(22,98); $notes.Size = [Drawing.Size]::new(446,103)
    $body = $release.notes
    if ($body.Length -gt 1000) { $body = $body.Substring(0,1000) + '…' }
    $notes.Text = "Источник: github.com/$repo" + [Environment]::NewLine + [Environment]::NewLine + $body
    $form.Controls.Add($notes)
    $later = New-Object Windows.Forms.Button
    $later.Text = 'Позже'; $later.DialogResult = [Windows.Forms.DialogResult]::No
    $later.Location = [Drawing.Point]::new(22,228); $later.Size = [Drawing.Size]::new(216,42)
    $later.FlatStyle = [Windows.Forms.FlatStyle]::Flat
    $later.ForeColor = $form.ForeColor; $later.BackColor = [Drawing.Color]::FromArgb(39,53,75)
    $form.Controls.Add($later)
    $install = New-Object Windows.Forms.Button
    $install.Text = 'Обновить'; $install.DialogResult = [Windows.Forms.DialogResult]::Yes
    $install.Location = [Drawing.Point]::new(252,228); $install.Size = [Drawing.Size]::new(216,42)
    $install.FlatStyle = [Windows.Forms.FlatStyle]::Flat
    $install.ForeColor = [Drawing.Color]::White; $install.BackColor = [Drawing.Color]::FromArgb(48,112,210)
    $form.Controls.Add($install)
    $form.AcceptButton = $install; $form.CancelButton = $later
    try { return ($form.ShowDialog() -eq [Windows.Forms.DialogResult]::Yes) }
    finally { $form.Dispose() }
}
function Test-StageHash([string]$archive,[string]$expected) {
    return ((Get-FileHash -LiteralPath $archive -Algorithm SHA256).Hash -ieq $expected)
}
function Extract-Release([string]$archive,[string]$destination,[string]$version) {
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $zip = [IO.Compression.ZipFile]::OpenRead($archive)
    try {
        foreach ($name in $files) {
            $entries = @($zip.Entries | Where-Object { $_.FullName -ceq $name })
            if ($entries.Count -ne 1 -or $entries[0].Length -gt 5242880) { throw "Некорректное содержимое архива: $name." }
            [IO.Compression.ZipFileExtensions]::ExtractToFile($entries[0], (Join-Path $destination $name), $true)
        }
    } finally { $zip.Dispose() }
    $metadata = Get-Content -LiteralPath (Join-Path $destination 'version.json') -Raw -Encoding UTF8 | ConvertFrom-Json
    if ($metadata.version -cne $version) { throw 'Версия в архиве не совпадает с тегом GitHub.' }
    $scriptText = Get-Content -LiteralPath (Join-Path $destination 'proxy-recovery-tray.ps1') -Raw -Encoding UTF8
    $versionPattern = '(?m)^\$appVersion\s*=\s*''' + [regex]::Escape($version) + '''\s*$'
    if ($scriptText -notmatch $versionPattern) { throw 'Версия скрипта не совпадает с релизом.' }
    return (Join-Path $destination 'proxy-recovery-tray.ps1')
}
function Check-Update {
    $repo = Normalize-Repository $Repository
    $release = Get-LatestStableRelease $repo
    if ([version]$release.version -le [version]$CurrentVersion) {
        Write-Result @{ok=$true;action='none';message='Установлена актуальная версия.'}
        return
    }
    if (-not (Show-UpdatePrompt $release $repo)) {
        Write-Result @{ok=$true;action='none';message='Обновление отложено.'}
        return
    }
    # User explicitly chose Update in the dialog.
    $id = [Guid]::NewGuid().ToString('N')
    $stage = Join-Path $updateRoot $id
    New-Item -ItemType Directory -Path $stage -Force | Out-Null
    $archive = Join-Path $stage 'release.zip'
    Invoke-WebRequest -Uri $release.url -OutFile $archive -UseBasicParsing -TimeoutSec 90 -MaximumRedirection 5
    if ((Get-Item -LiteralPath $archive).Length -ne $release.size -or -not (Test-StageHash $archive $release.hash)) {
        throw 'Контрольная сумма SHA-256 или размер обновления не совпали. Установка отменена.'
    }
    [void](Extract-Release $archive $stage $release.version)
    [IO.File]::WriteAllText((Join-Path $stage 'stage.json'), (@{repo=$repo;version=$release.version;hash=$release.hash} | ConvertTo-Json -Compress), $utf8)
    Write-UpdateLog "Verified release $($release.tag) from $repo."
    Write-Result @{ok=$true;action='apply';stageId=$id;message="Обновление $($release.version) скачано и проверено."}
}
function Apply-Update {
    if ($StageId -notmatch '^[a-f0-9]{32}$' -or $ParentPid -le 0) { throw 'Некорректная сессия обновления.' }
    $stage = Join-Path $updateRoot $StageId
    $record = Get-Content -LiteralPath (Join-Path $stage 'stage.json') -Raw -Encoding UTF8 | ConvertFrom-Json
    $source = Get-Content -LiteralPath $sourcePath -Raw -Encoding UTF8 | ConvertFrom-Json
    if ((Normalize-Repository $source.repository) -ne (Normalize-Repository $record.repo) -or
        $record.version -notmatch '^\d+\.\d+\.\d+$' -or $record.hash -notmatch '^[a-fA-F0-9]{64}$') { throw 'Источник обновления изменился.' }
    $archive = Join-Path $stage 'release.zip'
    if (-not (Test-StageHash $archive $record.hash)) { throw 'Архив обновления был изменён.' }
    $newScript = Extract-Release $archive $stage $record.version
    $parent = Get-Process -Id $ParentPid -ErrorAction SilentlyContinue
    if ($parent -and -not $parent.WaitForExit(30000)) { throw 'Текущая версия не завершилась. Закрой её через «Выход».' }
    $deadline = (Get-Date).AddSeconds(30)
    do {
        $task = Get-ScheduledTask -TaskPath '\' -TaskName $taskName
        if (@($task.Actions).Count -ne 1 -or $task.Actions[0].Execute -ne $launcherPath) { throw 'Задача автозапуска не соответствует установленному лаунчеру.' }
        if ($task.State -ne 'Running') { break }
        Start-Sleep -Milliseconds 500
    } while ((Get-Date) -lt $deadline)
    if ($task.State -eq 'Running') { throw 'Задача предыдущей версии ещё работает.' }
    $before = Join-Path $stage 'rollback'
    New-Item -ItemType Directory -Path $before -Force | Out-Null
    $installed = @('proxy-recovery-tray.ps1','github-update.ps1','gemini-proxy-fix-launcher.exe')
    foreach ($name in $installed) {
        $path = Join-Path $root $name
        if (Test-Path -LiteralPath $path) { Copy-Item -LiteralPath $path -Destination (Join-Path $before $name) -Force }
    }
    try {
        $info = [Diagnostics.ProcessStartInfo]::new()
        $info.FileName = $windowsPS
        $info.Arguments = '-NoProfile -STA -File "' + $newScript + '" -Mode Install'
        $info.WorkingDirectory = $stage
        $info.UseShellExecute = $false; $info.CreateNoWindow = $true
        $installer = [Diagnostics.Process]::Start($info)
        $installer.WaitForExit()
        if ($installer.ExitCode -ne 0) { throw "Установщик вернул код $($installer.ExitCode)." }
        Write-UpdateLog "Installed $($record.version)."
    } catch {
        $task = Get-ScheduledTask -TaskPath '\' -TaskName $taskName -ErrorAction SilentlyContinue
        if ($task -and $task.State -ne 'Running' -and @($task.Actions).Count -eq 1 -and $task.Actions[0].Execute -eq $launcherPath) {
            foreach ($name in $installed) {
                if (Test-Path -LiteralPath (Join-Path $before $name)) {
                    Copy-Item -LiteralPath (Join-Path $before $name) -Destination (Join-Path $root $name) -Force
                }
            }
            Start-ScheduledTask -TaskPath '\' -TaskName $taskName
        }
        throw
    }
}
try {
    if ($Mode -eq 'Check') { Check-Update }
    else { Apply-Update }
} catch {
    Write-UpdateLog $_.Exception.Message
    if ($Mode -eq 'Check') { Write-Result @{ok=$false;action='none';message=$_.Exception.Message} }
    else {
        Add-Type -AssemblyName System.Windows.Forms
        [void][Windows.Forms.MessageBox]::Show("Обновление не завершено: " + $_.Exception.Message, 'Gemini Proxy Fix', [Windows.Forms.MessageBoxButtons]::OK, [Windows.Forms.MessageBoxIcon]::Error)
    }
    exit 1
}
