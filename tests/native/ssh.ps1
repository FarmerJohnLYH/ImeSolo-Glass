# Called by matrix.ps1 AFTER the ordinary VB-CABLE and original IME setup.
# Never run this on a workstation. A disposable remote Windows host is bound to loopback.
$ErrorActionPreference = 'Stop'
if ($env:RUNNER_ENVIRONMENT -ne 'github-hosted' -or !( [Environment]::UserInteractive ) -or
    $env:OS -ne 'Windows_NT' -or $env:USE_VENDOR -ne '1' -or (Get-Process ImeSolo -ErrorAction Ignore)) {
    throw 'Expected an idle disposable Windows desktop prepared by matrix.ps1'
}
$out = (Resolve-Path observations).Path
$root = Join-Path $env:RUNNER_TEMP ("ime-ssh-" + [guid]::NewGuid().ToString('N'))
$name = [guid]::NewGuid().ToString('N')+'.txt'
$doc = Join-Path "$root/remote" $name
$profileDir = "$root/profile"
$extensions = "$root/extensions"
$config = "$root/config"
$label = 'Code-SSH'
$log = "$root/active-editor.jsonl"
$ssh = "$env:WINDIR/System32/OpenSSH/ssh.exe"
$report = [ordered]@{pass=$false; domain='Windows WinMM VB-CABLE'; desktopInteractive=$true;
    os=[Environment]::OSVersion.VersionString; session=(Get-Process -Id $PID).SessionId;
    scope='Windows loopback Remote-SSH'; fixture=$name; stage='setup'}
$desk=$app=$ide=$server=$null
function Read-Remote {
    $b = & $ssh -n -T -F $config imeqa ime-read
    if ($LASTEXITCODE -ne 0) {throw "Independent OpenSSH read failed ($LASTEXITCODE)"}
    [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($b))
}
function Read-Observer {
    if (Test-Path $log) {
        foreach ($line in [IO.File]::ReadAllLines($log)) {
            if ($line -and $line.EndsWith('}')) { $line | ConvertFrom-Json }
        }
    }
}
try {
    if ((Test-Path $root) -or [IO.Path]::GetDirectoryName($root) -ne $env:RUNNER_TEMP.TrimEnd('\','/')) {
        throw 'Expected a fresh profile in the runner temp directory'
    }
    $null = New-Item -ItemType Directory -Path "$root/remote","$profileDir/User",$extensions -Force
    [IO.File]::WriteAllText($doc, 'AB')
    if (!(Test-Path $ssh)) {throw 'Native Windows OpenSSH client missing'}
    $report.client = (Get-Item $ssh).VersionInfo.ProductVersion
    $report.stage='editor'
    $editor = "$env:ProgramFiles/Microsoft VS Code/Code.exe"
    if (!(Test-Path $editor)) {
        Fetch 'https://update.code.visualstudio.com/latest/win32-x64-archive/stable' "$root/editor.zip"
        $null = New-Item "$root/editor" -ItemType Directory
        tar.exe -xf "$root/editor.zip" -C "$root/editor"
        if ($LASTEXITCODE) {throw 'VS Code extraction failed'}
        $editor = "$root/editor/Code.exe"
    }
    $editor=(Resolve-Path $editor).Path
    if ((Get-AuthenticodeSignature $editor).Status -ne 'Valid') {throw 'VS Code signature failed'}
    $report.editor=$editor
    $report.editorVersion=(Get-Item $editor).VersionInfo.ProductVersion
    $report.editorSHA256=(Get-FileHash $editor).Hash
    $cli=Join-Path (Split-Path $editor) 'bin/code.cmd'
    $report.stage='extension'
    # A read-only UI probe independently checks vscode.env.remoteName, the active
    # URI, document text, dirty bit and final selection. No SSH keys enter observations.
    $probe = "$extensions/imeqa.ssh-observe-1.0.0"
    $null=New-Item -ItemType Directory -Path $probe
    Copy-Item "$PSScriptRoot/ssh-observe.js" $probe
    @{publisher='imeqa';name='ssh-observe';version='1.0.0';engines=@{vscode='^1.90.0'};
      main='./ssh-observe.js';activationEvents=@('*');extensionKind=@('ui');
      capabilities=@{untrustedWorkspaces=@{supported=$true}}} | ConvertTo-Json -Depth 5 | Set-Content "$probe/package.json" -Encoding utf8NoBOM
    @{name=$name;log=$log} | ConvertTo-Json | Set-Content "$probe/test.json" -Encoding utf8NoBOM
    & $cli --user-data-dir $profileDir --extensions-dir $extensions --install-extension ms-vscode-remote.remote-ssh
    if ($LASTEXITCODE) {throw 'Could not install official Remote-SSH extension'}
    $ext=Get-ChildItem $extensions -Directory | Where-Object { $_.Name -like 'ms-vscode-remote.remote-ssh-[0-9]*' } | Select-Object -First 1
    if (!$ext) {throw 'Remote-SSH extension not found'}
    $report.extensionVersion=(Get-Content "$($ext.FullName)/package.json" -Raw | ConvertFrom-Json -AsHashtable).version
    $report.stage='endpoint'
    python -m venv "$root/venv"
    if ($LASTEXITCODE) {throw 'Python venv failed'}
    $py="$root/venv/Scripts/python.exe"
    & $py -m pip install --disable-pip-version-check '--only-binary=:all:' --no-cache-dir 'asyncssh==2.24.2'
    if ($LASTEXITCODE) {throw 'Failed to stage isolated SSH endpoint dependency'}
    if (Test-Path "$env:USERPROFILE/.vscode-server") {throw 'Existing VS Code Server left untouched'}
    # A fresh, disposable Windows target uses the official classic server for
    # this exact editor build. Stage the archive via native curl so the SSH
    # PowerShell bootstrap need not download it using legacy WebClient.
    # Current archive builds keep resources in a versioned subdirectory,
    # so prefer the commit reported by this same signed editor's CLI.
    $version=@(& $cli --user-data-dir $profileDir --extensions-dir $extensions --version)
    $commit=(@($version | ForEach-Object {$_.Trim()} | Where-Object {$_ -match '^[0-9a-f]{40}$'}))[0]
    $report.commitSource='code --version'
    if(!$commit){
        $editorDir=Split-Path $editor
        $products=@(Get-ChildItem -LiteralPath $editorDir -Depth 3 -Recurse -File -Filter product.json | Where-Object {
            $_.DirectoryName.Replace('\','/').EndsWith('/resources/app')
        })
        if($products.Count -ne 1){throw 'Editor product manifest missing or ambiguous'}
        $commit=(Get-Content -Raw -LiteralPath $products[0].FullName | ConvertFrom-Json -AsHashtable).commit
        $report.commitSource='resources/app/product.json'
    }
    if(!$commit -or $commit -notmatch '^[0-9a-f]{40}$'){throw 'Editor build commit missing'}
    $report.commit=$commit
    $report.stage='server-download'
    $base="$env:USERPROFILE/.vscode-server/bin/$commit"
    $serverZip="$root/server.zip"
    Fetch "https://update.code.visualstudio.com/commit:$commit/server-win32-x64/stable" $serverZip
    $report.serverArchiveSHA256=(Get-FileHash $serverZip).Hash
    $null=New-Item -Type Directory -Path "$root/expanded" -Force
    tar.exe -xf $serverZip -C "$root/expanded"
    if ($LASTEXITCODE) {throw 'VS Code Server extraction failed'}
    $modules=@(Get-ChildItem "$root/expanded" -Filter 'node.exe' -File -Recurse | Where-Object {Test-Path "$($_.DirectoryName)/out/server-main.js"})
    if($modules.Count -ne 1){throw 'Unexpected server archive structure'}
    $serverDir=$modules[0].DirectoryName
    $manifest=Get-Content -Raw "$serverDir/product.json" | ConvertFrom-Json -AsHashtable
    if($manifest.commit -ne $commit){throw 'Server and editor build differ'}
    $null=New-Item -ItemType Directory -Force -Path (Split-Path $base)
    Move-Item -LiteralPath $serverDir -Destination $base
    $report.serverPrepared=(Test-Path "$base/node.exe") -and (Test-Path "$base/out/server-main.js")
    if (!$report.serverPrepared) {throw 'Server binary or bootstrap script absent after staging'}
    $report.stage='endpoint'
    $server=Start-Process $py -ArgumentList ('-B "{0}/ssh-fixture.py" "{1}" "{2}"' -f $PSScriptRoot,$root,$doc) -PassThru -WindowStyle Hidden -RedirectStandardError "$root/endpoint.log"
    for ($i=0; $i -lt 160 -and !(Test-Path "$root/ready") -and !$server.HasExited; $i++) {Start-Sleep -Milliseconds 100}
    if (!(Test-Path "$root/ready")) {throw 'SSH test endpoint not ready'}
    $sid=[Security.Principal.WindowsIdentity]::GetCurrent().User.Value
    icacls.exe "$root/identity" /inheritance:r /grant:r ("*{0}:(R)" -f $sid) | Out-Null
    if ($LASTEXITCODE) {throw 'Could not scope ephemeral key to current test user'}
    $report.before=Read-Remote
    if ($report.before -cne 'AB') {throw 'Remote fixture was not initialized'}
    $cfg=@{
        # The only document is our own blank AB fixture in a unique disposable
        # profile. Remote-SSH cannot start its terminal in Restricted Mode.
        # Do not write this setting into a user's real VS Code installation.
        'security.workspace.trust.enabled'=$false;
        'workbench.startupEditor'='none';'workbench.welcomePage.walkthroughs.openOnInstall'=$false;
        'workbench.enableExperiments'=$false;'files.autoSave'='afterDelay';'files.autoSaveDelay'=100;
        'files.insertFinalNewline'=$false;'editor.formatOnSave'=$false;'editor.fontSize'=20;
        'editor.minimap.enabled'=$false;'update.mode'='none';'telemetry.telemetryLevel'='off';
        'extensions.autoUpdate'=$false;'extensions.autoCheckUpdates'=$false;
        'remote.SSH.path'=(Resolve-Path $ssh).Path;'remote.SSH.configFile'=(Resolve-Path $config).Path;
        'remote.SSH.remotePlatform'=@{imeqa='windows'};'remote.SSH.localServerDownload'='never';
        'remote.SSH.useLocalServer'=$false;'remote.SSH.showLoginTerminal'=$false;
        'remote.SSH.useExecServer'=$false;
        'remote.SSH.connectTimeout'=60
    }
    $cfg | ConvertTo-Json -Depth 6 | Set-Content "$profileDir/User/settings.json" -Encoding utf8NoBOM
    if (!('DictationDesktop' -as [type])) {Add-Type -Path "$PSScriptRoot/Desktop.cs"}
    $desk=New-Object DictationDesktop
    $desk.checkOrb=$true
    $desk.OpenAudio()
    $wav=(Resolve-Path speech.wav).Path
    $report.audioSHA256=(Get-FileHash $wav).Hash
    $report.expected='立法机关采纳了第二种意见。'*2
    $exe="$root/ImeSolo.exe"
    Copy-Item pack/ImeSolo/ImeSolo.exe $exe
    Copy-Item pack/ImeSolo/runtime $root -Recurse
    $report.exeSHA256=(Get-FileHash $exe).Hash
    $report.version=(Get-Item $exe).VersionInfo.FileVersion
    Set-Content "$root/ImeSolo.ini" -Value "[Keys]`r`nShortcut=369" -Encoding Ascii
    $app=Start-Process $exe -WorkingDirectory $root -PassThru
    $report.stage='connect'
    $uri='vscode-remote://ssh-remote+imeqa/'+$doc.Replace('\','/').Replace(' ','%20')
    $arg='--user-data-dir "{0}" --extensions-dir "{1}" --new-window --disable-gpu --skip-welcome --skip-release-notes --file-uri "{2}"' -f $profileDir,$extensions,$uri
    $ide=Start-Process $editor -ArgumentList $arg -PassThru
    $clock=[Diagnostics.Stopwatch]::StartNew()
    $until=[datetime]::UtcNow.AddSeconds(125)
    $report.startupScreenshot=$false
    do {
        Start-Sleep -Milliseconds 500
        if ($app.HasExited -or $server.HasExited) {throw 'ImeSolo or loopback endpoint exited'}
        $seen=Read-Observer | Select-Object -Last 1
        if (!$report.startupScreenshot -and $clock.Elapsed.TotalSeconds -gt 22 -and
            ([VendorProbe]::ForegroundPid() -eq $ide.Id)) {
            & "$PSScriptRoot/snapshot.ps1" "$label-setup"
            $report.startupScreenshot=$true
        }
        if ([datetime]::UtcNow -gt $until) {throw 'No active Remote-SSH document, check connection and first-run dialogs'}
    } until ($seen.focused -and !$seen.dirty -and $seen.text -ceq 'AB' -and [DictationDesktop]::ForegroundIs($editor,$name))
    $report.stage='dictation'
    $desk.PrepareReview($editor,$name)
    Start-Sleep 6
    $null=[VendorProbe]::Activate('{B722B5D7-0C4C-4933-A7B9-DF8C91F2C643}','{0C7479AF-F27F-488C-A46B-5BDA6BF43E50}')
    Start-Sleep -Milliseconds 800
    $report.tsf=[VendorProbe]::Active()
    $report.layout=[VendorProbe]::Layout()
    $report.runtime='installed'
    if ($report.tsf -notmatch 'b722b5d7' -or $report.layout -ne '08040804' -or
        ![DictationDesktop]::ForegroundIs($editor,$name)) {throw 'Editor or IME no longer active'}
    $desk.Run($doc,$wav,2,$report.expected,$app.Id)
    $report.bundledEngine=& "$PSScriptRoot/runtime.ps1" $app.Id $root
    $report.stage='readback'
    $report.after=Read-Remote
    # Allow the independent UI observer's next read-only sample to arrive.
    Start-Sleep -Milliseconds 240
    if ($report.after -cne ('A'+$report.expected+'7B')) {throw 'SSH read-back did not confirm final marker at caret'}
    $report.stage='pass'
    $report.pass=$true
} catch {
    $report.error=$_.Exception.GetBaseException().Message
    $report.line=$_.InvocationInfo.ScriptLineNumber
    if ($report.stage -in 'connect','dictation','readback') {& "$PSScriptRoot/snapshot.ps1" $label}
} finally {
    $report.active=@(Read-Observer)
    if ($report.serverPrepared) {
        $report.serverLogCount=@(Get-ChildItem "$env:USERPROFILE/.vscode-server" -Filter '*.log' -Force -File -Recurse -ErrorAction Ignore).Count
    }
    if (Test-Path "$log.status") {
        $report.uiSignals=@(Get-Content "$log.status" | Where-Object {$_ -match '^[a-z-]+$'} | Select-Object -Unique)
    }
    # Only stable categories leave the ephemeral profile. Never upload SSH or extension logs.
    if (!$report.pass -and (Test-Path "$profileDir/logs")) {
        $patterns=[ordered]@{
            resolver='SSH Resolver called|Resolving ssh-remote'
            started='Running script with connection command|Starting local server'
            denied='Permission denied|Bad permissions|Bad owner or permissions'
            hostKey='Host key verification failed'
            command='Failed to parse remote port|command not found|not recognized as the name'
            download='Downloading VS Code Server|Downloading with|Downloading VS Code CLI'
            downloadFailed='[Dd]ownload failed|failed to download|[Dd]ownloadError'
            install='Install and start server|Installing VS Code Server'
            forwarding='Forwarding server listening|Tunneled port|Opening exec server'
            connected='Resolved .+ssh-remote|resolveAuthority.+returned'
            observer='imeqa.ssh-observe'
            timeout='timed out|Timeout'
            restricted='restricted mode|[Uu]ntrusted workspace'
            reconnect='reconnect|Reconnecting'
            shell='Exit code|process exited'
            missingFile='[Ff]ile not found|[Ff]ile does not exist|ENOENT|not a directory'
            disconnected='connection refused|connection closed|failed to connect'
            activate='[Aa]ctivating extension.+failed'
        }
        $report.logSignals=@()
        $report.logsRead=0
        foreach ($f in (Get-ChildItem "$profileDir/logs","$env:USERPROFILE/.vscode-server" -Recurse -File -Force -ErrorAction Ignore | Where-Object { $_.Extension -in ".log",".txt" })) {
            try {
                $body=[IO.File]::ReadAllText($f.FullName)
                $report.logsRead++
                foreach ($signal in $patterns.Keys) {
                    if ($body -match $patterns[$signal] -and $signal -notin $report.logSignals) {
                        $report.logSignals+=$signal
                    }
                }
            } catch {continue}
        }
    }
    if (Test-Path "$root/events") {$report.events=@(Get-Content "$root/events")}
    if (Test-Path "$root/endpoint.log") {
        $report.endpointErrors=@(Get-Content "$root/endpoint.log" | Where-Object {$_ -match '^[a-zA-Z]+Error:'} | ForEach-Object {($_ -split ':')[0]})
    }
    if ($desk) {
        try {
            Add-Type -AssemblyName System.Drawing
            foreach($shot in $desk.ReviewFrames().GetEnumerator()){
                $image=[Drawing.Image]::FromHbitmap($shot.Value)
                try {$image.Save("$out/$label-$($shot.Key).png",[Drawing.Imaging.ImageFormat]::Png)}
                finally {$image.Dispose()}
            }
        } catch {$report.snapshotError=$_.Exception.Message}
        $desk.Dispose()
        $report.observations=$desk
    }
    if($app -and !$app.HasExited){
        if($desk){$desk.CloseTestApp($app.Id)}
        if(!$app.WaitForExit(2500)){$app.Kill();$null=$app.WaitForExit(3000)}
    }
    if ($ide -and !$ide.HasExited) {
        $null=$ide.CloseMainWindow()
        if (!$ide.WaitForExit(3500)) {$ide.Kill($true)}
    }
    if ($server -and !$server.HasExited) {
        $null=New-Item -Path "$root/stop" -ItemType File
        if (!$server.WaitForExit(2500)) {$server.Kill($true)}
    }
    Remove-Item -LiteralPath "$root/identity" -Force -ErrorAction SilentlyContinue
    Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue
    [IO.File]::WriteAllText("$out/$label.json",($report | ConvertTo-Json -Depth 8))
    Write-Host "Remote-SSH stage=$($report.stage) pass=$($report.pass) error=$($report.error)"
}
if (!$report.pass) {throw 'Remote-SSH desktop check incomplete'}
