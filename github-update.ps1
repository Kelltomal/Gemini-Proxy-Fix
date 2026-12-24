[CmdletBinding()]
param(
    [ValidateSet('Check','Apply','Rollback')][string]$Mode = 'Check',
    [string]$Repository = '',
    [string]$CurrentVersion = '1.8.1',
    [string]$ResultFile = '',
    [string]$StageId = '',
    [switch]$Manual,
    [int]$ParentPid = 0
)
$ErrorActionPreference = 'Stop'
$componentVersion = '2.0.0'
$root = Join-Path $env:LOCALAPPDATA 'AGUnlocker'
$updateRoot = Join-Path $root 'gemini-updates'
$taskName = 'AG Unlocker Proxy Recovery Tray'
$sourcePath = Join-Path $root 'proxy-recovery-tray.github.json'
$skipPath = Join-Path $root 'gemini-update-skip.json'
$utf8 = [Text.UTF8Encoding]::new($false)
$windowsPS = Join-Path $env:WINDIR 'System32\WindowsPowerShell\v1.0\powershell.exe'
$launcherPath = Join-Path $root 'gemini-proxy-fix-launcher.exe'
$files = @('proxy-recovery-tray.ps1','github-update.ps1','version.json','update-source.json','Install.cmd','README.txt','launcher.cs')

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

function Normalize-Repository([string]$value) {
    $value = $value.Trim().TrimEnd('/')
    $value = $value -replace '^https://github\.com/', ''
    $value = $value -replace '\.git$', ''
    if ($value -notmatch '^[A-Za-z0-9][A-Za-z0-9-]{0,38}/[A-Za-z0-9_.-]{1,100}$' -or ($value.Split('/')[1] -in @('.','..'))) {
        throw (Tr 'Укажи GitHub-репозиторий в формате owner/repo.' 'Enter a GitHub repository in owner/repo format.')
    }
    return $value
}
function Write-Result($value) {
    if ($ResultFile) { [IO.File]::WriteAllText($ResultFile, ($value | ConvertTo-Json -Depth 8 -Compress), $utf8) }
}
function Write-UpdateLog([string]$message) {
    try { Add-Content -LiteralPath (Join-Path $root 'proxy-recovery.log') -Value ('{0:yyyy-MM-dd HH:mm:ss} Update: {1}' -f (Get-Date), $message) -Encoding UTF8 } catch {}
}
function Convert-ReleaseMetadata($release,[string]$repo) {
    if ($release.draft -or $release.prerelease -or $release.tag_name -notmatch '^v(\d+\.\d+\.\d+)$') {
        throw (Tr 'Последний релиз не является стабильным semver-релизом.' 'The latest release is not a stable semantic version.')
    }
    $releaseVersion = $Matches[1]
    $tag = 'v' + $releaseVersion
    $name = 'Gemini-Proxy-Fix-' + $tag + '.zip'
    $assets = @($release.assets | Where-Object { $_.name -ceq $name -and $_.state -eq 'uploaded' })
    if ($assets.Count -ne 1) { throw (Tr "В релизе отсутствует архив $name." "Release archive $name is missing.") }
    $asset = $assets[0]
    if ($asset.digest -notmatch '^sha256:([a-fA-F0-9]{64})$') { throw (Tr 'GitHub не предоставил контрольную сумму SHA-256 архива.' 'GitHub did not provide the archive SHA-256 digest.') }
    $hash = $Matches[1].ToLowerInvariant()
    $expectedUrl = "https://github.com/$repo/releases/download/$tag/$name"
    if ($asset.browser_download_url -ne $expectedUrl -or [long]$asset.size -lt 1 -or [long]$asset.size -gt 20971520) {
        throw (Tr 'Некорректный адрес или размер обновления.' 'Invalid update URL or size.')
    }
    return [pscustomobject]@{version=$releaseVersion;tag=$tag;name=$name;url=$expectedUrl;hash=$hash;size=[long]$asset.size;notes=[string]$release.body}
}
function Get-LatestStableRelease([string]$repo) {
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    $headers = @{Accept='application/vnd.github+json';'User-Agent'='GeminiProxyFix-Update'}
    $release = Invoke-RestMethod -Uri "https://api.github.com/repos/$repo/releases/latest" -Headers $headers -TimeoutSec 15
    return (Convert-ReleaseMetadata $release $repo)
}
function Select-PreviousStableRelease($releases,[string]$version,[string]$repo) {
    $candidates = @()
    foreach ($release in $releases) {
        if ($release.draft -or $release.prerelease -or $release.tag_name -notmatch '^v(\d+\.\d+\.\d+)$') { continue }
        if ([version]$Matches[1] -ge [version]$version) { continue }
        # Only archives with a verified release digest are eligible.
        try { $candidates += Convert-ReleaseMetadata $release $repo } catch {}
    }
    return ($candidates | Sort-Object @{Expression={[version]$_.version};Descending=$true} | Select-Object -First 1)
}
function Get-PreviousStableRelease([string]$repo) {
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    $headers = @{Accept='application/vnd.github+json';'User-Agent'='GeminiProxyFix-Update'}
    $releases = Invoke-RestMethod -Uri "https://api.github.com/repos/$repo/releases?per_page=30" -Headers $headers -TimeoutSec 15
    $release = Select-PreviousStableRelease $releases $CurrentVersion $repo
    if (-not $release) { throw (Tr 'Предыдущий проверяемый релиз не найден.' 'No previous verifiable release was found.') }
    return $release
}
function Test-SkippedVersion([string]$version,[bool]$manual) {
    if ($manual) { return $false }
    try {
        $saved=Get-Content -LiteralPath $skipPath -Raw -Encoding UTF8 | ConvertFrom-Json
        return ($saved.version -ceq $version)
    } catch { return $false }
}
function Save-SkippedVersion([string]$version) {
    if ($version -notmatch '^\d+\.\d+\.\d+$') { throw 'Invalid version.' }
    $temp=$skipPath+'.tmp'
    [IO.File]::WriteAllText($temp,(@{version=$version}|ConvertTo-Json -Compress),$utf8)
    if (Test-Path -LiteralPath $skipPath) {[IO.File]::Replace($temp,$skipPath,$null)}else{[IO.File]::Move($temp,$skipPath)}
}
function Show-UpdatePrompt($release,[string]$repo,[bool]$rollback=$false) {
    Add-Type -AssemblyName System.Windows.Forms
    Add-Type -AssemblyName System.Drawing
    $form = New-Object Windows.Forms.Form
    $form.Text = if ($rollback) { Tr 'Gemini Proxy Fix | Откат' 'Gemini Proxy Fix | Rollback' } else { Tr 'Gemini Proxy Fix | Обновление' 'Gemini Proxy Fix | Update' }
    $form.ClientSize = [Drawing.Size]::new(490,290)
    $form.AutoScaleDimensions=[Drawing.SizeF]::new(96,96)
    $form.AutoScaleMode=[Windows.Forms.AutoScaleMode]::Dpi
    $form.AutoScroll=$true
    $form.StartPosition = [Windows.Forms.FormStartPosition]::CenterScreen
    $form.FormBorderStyle = [Windows.Forms.FormBorderStyle]::FixedDialog
    $form.MinimizeBox = $false
    $form.MaximizeBox = $false
    $form.BackColor = [Drawing.Color]::FromArgb(18,25,38)
    $form.ForeColor = [Drawing.Color]::FromArgb(235,240,248)
    $form.TopMost = $true
    $form.Font = [Drawing.Font]::new('Segoe UI', [single]10)
    $title = New-Object Windows.Forms.Label
    $title.Text = if ($rollback) { Tr 'Вернуться к прошлой версии?' 'Roll back to previous version?' } else { Tr 'Доступно обновление' 'Update available' }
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
    $body = if ($rollback) { (Tr 'Настройки сохранятся. После отката выбери «Позже», если старая версия предложит обновиться. ' 'Settings are preserved. After rollback, choose Later if the prior version offers an update. ') + $release.notes } else { $release.notes }
    if ($body.Length -gt 1000) { $body = $body.Substring(0,1000) + '…' }
    $notes.Text = (Tr "Источник: github.com/$repo" "Source: github.com/$repo") + [Environment]::NewLine + [Environment]::NewLine + $body
    $form.Controls.Add($notes)
    $later = New-Object Windows.Forms.Button
    $later.Text = (Tr 'Позже' 'Later'); $later.DialogResult = [Windows.Forms.DialogResult]::No
    $later.Location = [Drawing.Point]::new(22,228); $later.Size = [Drawing.Size]::new(216,42)
    $later.FlatStyle = [Windows.Forms.FlatStyle]::Flat
    $later.ForeColor = $form.ForeColor; $later.BackColor = [Drawing.Color]::FromArgb(39,53,75)
    $form.Controls.Add($later)
    $install = New-Object Windows.Forms.Button
    $install.Text = if ($rollback) { Tr 'Откатить' 'Roll back' } else { Tr 'Обновить' 'Update' }; $install.DialogResult = [Windows.Forms.DialogResult]::Yes
    $install.Location = [Drawing.Point]::new(252,228); $install.Size = [Drawing.Size]::new(216,42)
    $install.FlatStyle = [Windows.Forms.FlatStyle]::Flat
    $install.ForeColor = [Drawing.Color]::White; $install.BackColor = [Drawing.Color]::FromArgb(48,112,210)
    $form.Controls.Add($install)
    if (-not $rollback) {
        $later.Size=[Drawing.Size]::new(138,42)
        $install.Location=[Drawing.Point]::new(326,228);$install.Size=[Drawing.Size]::new(142,42)
        $skip=New-Object Windows.Forms.Button;$skip.Text=Tr 'Пропустить версию' 'Skip this version'
        $skip.Location=[Drawing.Point]::new(170,228);$skip.Size=[Drawing.Size]::new(146,42)
        $skip.DialogResult=[Windows.Forms.DialogResult]::Ignore
        $form.Controls.Add($skip)
    }
    $form.AcceptButton = $install; $form.CancelButton = $later
    $light=$true
    try { $light = ((Get-ItemProperty -LiteralPath 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize' -Name AppsUseLightTheme).AppsUseLightTheme -ne 0) } catch {}
    if ($light -or [Windows.Forms.SystemInformation]::HighContrast) {
        $form.BackColor=[Drawing.SystemColors]::Window; $form.ForeColor=[Drawing.SystemColors]::WindowText
        $notes.BackColor=[Drawing.SystemColors]::Window; $notes.ForeColor=$form.ForeColor
        $version.ForeColor=[Drawing.SystemColors]::WindowText
        $later.BackColor=[Drawing.SystemColors]::Control; $later.ForeColor=[Drawing.SystemColors]::ControlText
        $install.BackColor=[Drawing.SystemColors]::Highlight; $install.ForeColor=[Drawing.SystemColors]::HighlightText
    }
    try { return [string]$form.ShowDialog() }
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
            if ($entries.Count -ne 1 -or $entries[0].Length -gt 5242880) { throw (Tr "Некорректное содержимое архива: $name." "Invalid archive contents: $name.") }
            [IO.Compression.ZipFileExtensions]::ExtractToFile($entries[0], (Join-Path $destination $name), $true)
        }
    } finally { $zip.Dispose() }
    $metadata = Get-Content -LiteralPath (Join-Path $destination 'version.json') -Raw -Encoding UTF8 | ConvertFrom-Json
    if ($metadata.version -cne $version) { throw (Tr 'Версия в архиве не совпадает с тегом GitHub.' 'The archive version does not match the GitHub tag.') }
    $scriptText = Get-Content -LiteralPath (Join-Path $destination 'proxy-recovery-tray.ps1') -Raw -Encoding UTF8
    $versionPattern = '(?m)^\$appVersion\s*=\s*''' + [regex]::Escape($version) + '''\s*$'
    if ($scriptText -notmatch $versionPattern) { throw (Tr 'Версия скрипта не совпадает с релизом.' 'The script version does not match the release.') }
    return (Join-Path $destination 'proxy-recovery-tray.ps1')
}
function Check-Update([bool]$rollback=$false) {
    $repo = Normalize-Repository $Repository
    $release = if ($rollback) { Get-PreviousStableRelease $repo } else { Get-LatestStableRelease $repo }
    if (-not $rollback -and [version]$release.version -le [version]$CurrentVersion) {
        Write-Result @{ok=$true;action='none';message=(Tr 'Установлена актуальная версия.' 'You have the latest version.')}
        return
    }
    if (-not $rollback -and (Test-SkippedVersion $release.version ([bool]$Manual))) {
        Write-Result @{ok=$true;action='none';message=(Tr 'Эта версия пропущена.' 'This version is skipped.')}
        return
    }
    $choice=Show-UpdatePrompt $release $repo $rollback
    if ($choice -eq 'Ignore' -and -not $rollback) { Save-SkippedVersion $release.version; Write-Result @{ok=$true;action='none';message=(Tr 'Версия пропущена.' 'Version skipped.')}; return }
    if ($choice -ne 'Yes') {
        Write-Result @{ok=$true;action='none';message=(Tr 'Обновление отложено.' 'Update postponed.')}
        return
    }
    # User explicitly chose Update in the dialog.
    $id = [Guid]::NewGuid().ToString('N')
    $stage = Join-Path $updateRoot $id
    New-Item -ItemType Directory -Path $stage -Force | Out-Null
    $archive = Join-Path $stage 'release.zip'
    Invoke-WebRequest -Uri $release.url -OutFile $archive -UseBasicParsing -TimeoutSec 90 -MaximumRedirection 5
    if ((Get-Item -LiteralPath $archive).Length -ne $release.size -or -not (Test-StageHash $archive $release.hash)) {
        throw (Tr 'Контрольная сумма SHA-256 или размер обновления не совпали. Установка отменена.' 'Update SHA-256 digest or size mismatch. Installation cancelled.')
    }
    [void](Extract-Release $archive $stage $release.version)
    [IO.File]::WriteAllText((Join-Path $stage 'stage.json'), (@{repo=$repo;version=$release.version;hash=$release.hash} | ConvertTo-Json -Compress), $utf8)
    Write-UpdateLog "Verified release $($release.tag) from $repo."
    Write-Result @{ok=$true;action='apply';stageId=$id;message=(Tr "Обновление $($release.version) скачано и проверено." "Update $($release.version) downloaded and verified.")}
}
function Apply-Update {
    if ($StageId -notmatch '^[a-f0-9]{32}$' -or $ParentPid -le 0) { throw (Tr 'Некорректная сессия обновления.' 'Invalid update session.') }
    $stage = Join-Path $updateRoot $StageId
    $record = Get-Content -LiteralPath (Join-Path $stage 'stage.json') -Raw -Encoding UTF8 | ConvertFrom-Json
    $source = Get-Content -LiteralPath $sourcePath -Raw -Encoding UTF8 | ConvertFrom-Json
    if ((Normalize-Repository $source.repository) -ne (Normalize-Repository $record.repo) -or
        $record.version -notmatch '^\d+\.\d+\.\d+$' -or $record.hash -notmatch '^[a-fA-F0-9]{64}$') { throw (Tr 'Источник обновления изменился.' 'The update source changed.') }
    $archive = Join-Path $stage 'release.zip'
    if (-not (Test-StageHash $archive $record.hash)) { throw (Tr 'Архив обновления был изменён.' 'The update archive has changed.') }
    $newScript = Extract-Release $archive $stage $record.version
    $parent = Get-Process -Id $ParentPid -ErrorAction SilentlyContinue
    if ($parent -and -not $parent.WaitForExit(30000)) { throw (Tr 'Текущая версия не завершилась. Закрой её через «Выход».' 'The existing version did not exit. Close it using Exit.') }
    $deadline = (Get-Date).AddSeconds(30)
    do {
        $task = Get-ScheduledTask -TaskPath '\' -TaskName $taskName
        if (@($task.Actions).Count -ne 1 -or $task.Actions[0].Execute -ne $launcherPath) { throw (Tr 'Задача автозапуска не соответствует установленному лаунчеру.' 'The startup task does not match the installed launcher.') }
        if ($task.State -ne 'Running') { break }
        Start-Sleep -Milliseconds 500
    } while ((Get-Date) -lt $deadline)
    if ($task.State -eq 'Running') { throw (Tr 'Задача предыдущей версии ещё работает.' 'The previous version startup task is still running.') }
    $before = Join-Path $stage 'rollback'
    New-Item -ItemType Directory -Path $before -Force | Out-Null
    $installed = @('proxy-recovery-tray.ps1','github-update.ps1','gemini-proxy-fix-launcher.exe','gemini-install-manifest.json','gemini-proxy-mcp.ps1')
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
        if ($installer.ExitCode -ne 0) { throw (Tr "Установщик вернул код $($installer.ExitCode)." "Installer returned exit code $($installer.ExitCode).") }
        Write-UpdateLog "Installed $($record.version)."
    } catch {
        $task = Get-ScheduledTask -TaskPath '\' -TaskName $taskName -ErrorAction SilentlyContinue
        if ($task -and $task.State -eq 'Running' -and @($task.Actions).Count -eq 1 -and $task.Actions[0].Execute -eq $launcherPath) {
            try {
                $sid=[Security.Principal.WindowsIdentity]::GetCurrent().User.Value
                $event=[Threading.EventWaitHandle]::OpenExisting('Local\GeminiProxyFixExit-'+$sid)
                try {[void]$event.Set()}finally{$event.Dispose()}
                $timeout=(Get-Date).AddSeconds(45)
                do {Start-Sleep -Milliseconds 350;$task=Get-ScheduledTask -TaskPath '\' -TaskName $taskName} while($task.State -eq 'Running' -and (Get-Date) -lt $timeout)
            } catch {}
        }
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
    elseif ($Mode -eq 'Rollback') { Check-Update $true }
    else { Apply-Update }
} catch {
    Write-UpdateLog $_.Exception.Message
    if ($Mode -in @('Check','Rollback')) { Write-Result @{ok=$false;action='none';message=$_.Exception.Message} }
    else {
        Add-Type -AssemblyName System.Windows.Forms
        [void][Windows.Forms.MessageBox]::Show((Tr "Обновление не завершено: " "Update did not complete: ") + $_.Exception.Message, 'Gemini Proxy Fix', [Windows.Forms.MessageBoxButtons]::OK, [Windows.Forms.MessageBoxIcon]::Error)
    }
    exit 1
}
