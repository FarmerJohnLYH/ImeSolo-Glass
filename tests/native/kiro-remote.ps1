# Run only after the ordinary vendor/VB-CABLE setup in matrix.ps1. No personal
# accounts or existing projects. The only target is a new loopback SSH host.
$ErrorActionPreference='Stop'
if ($env:RUNNER_ENVIRONMENT -ne 'github-hosted' -or $env:OS -ne 'Windows_NT' -or
    ![Environment]::UserInteractive -or $env:USE_VENDOR -ne '1' -or
    (Get-Process Kiro,ImeSolo -ErrorAction Ignore)) {throw 'Expected unused isolated Windows desktop'}
. "$PSScriptRoot/kiro-wsl.ps1"
. "$PSScriptRoot/kiro-file.ps1"
. "$PSScriptRoot/kiro-term.ps1"
$nonce=[guid]::NewGuid().ToString('N')
$distro='Imeqa'+$nonce.Substring(0,10)
$root="C:\imeqa-$nonce"
$name="$nonce.txt"
$port=Get-Random -Minimum 36000 -Maximum 48000
$ssh="$env:WINDIR\System32\OpenSSH\ssh.exe"
$conf="$root\config"
$profileDir="$root\profile"
$ext="$root\extensions"
$editor="$root\Kiro\Kiro.exe"
$linux='\\wsl$\'+$distro+'\home\imeqa\fixture'
$log="$root\fixture.jsonl"
$events="$root\events"
$authority='kiro-ssh+config-'+[Convert]::ToHexString([Text.Encoding]::UTF8.GetBytes('imeqa')).ToLowerInvariant()
$out=(Resolve-Path observations).Path
$report=[ordered]@{scope='Kiro built-in Remote SSH, Windows 2022 to Ubuntu 22.04 WSL1 loopback';stage='setup';
    pass=$false;voice='Native=1';shortcut='Alt+F2';chat='not tested, no Kiro account';doc=$name;authority=$authority}
$ide=$app=$watch=$null
$null=New-Item -ItemType Directory -Path $root
function Progress-Stage([string]$stage) {
    $report.stage=$stage
    Write-Host "Kiro Remote SSH: $stage"
}
function Read-KiroRemote([string]$leaf) {
    if($leaf -notin $name,'terminal.txt'){throw 'Unexpected SSH target'}
    $data=& $ssh -nT -F $conf imeqa "base64 -w0 /home/imeqa/fixture/$leaf"
    if($LASTEXITCODE){throw "OpenSSH read failed ($LASTEXITCODE)"}
    [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String([string]$data))
}
function Read-Probe {
    if(Test-Path $log){
        foreach($line in (Get-Content $log -Encoding utf8)){
            if($line.EndsWith('}')){$line | ConvertFrom-Json}
        }
    }
}
try {
    $wav=(Resolve-Path speech.wav).Path
    $report.audioSHA256=(Get-FileHash $wav).Hash
    if ($report.audioSHA256 -ne 'aacdc76fc8b37bc2bdd1c05a4bfd42a5ac3333a53c06088abe9814fb1e5e0912') {throw 'Wrong Mandarin fixture'}
    Progress-Stage 'linux'
    Start-KiroLinux $distro $root $port $name
    Progress-Stage 'openssh'
    $path=$root.Replace('\','/')
    @"
Host imeqa
  HostName 127.0.0.1
  Port $port
  User imeqa
  IdentityFile $path/identity
  UserKnownHostsFile $path/known_hosts
  StrictHostKeyChecking yes
  IdentitiesOnly yes
  ForwardAgent no
  BatchMode yes
  ConnectTimeout 10
"@ | Set-Content $conf -Encoding ascii
    $report.before=Read-KiroRemote $name
    if($report.before -cne 'AB'){throw 'Unexpected SSH input document'}
    if([IO.File]::ReadAllText("$linux\$name") -cne 'AB'){throw 'WSL read-back mismatch'}
    Progress-Stage 'install-editor'
    $installer="$root\KiroSetup.exe"
    $url='https://prod.download.desktop.kiro.dev/releases/stable/win32-x64/signed/1.7.61/kiro-ide-1.7.61-stable-win32-x64.exe'
    curl.exe -fsSL --retry 2 --max-time 160 -o $installer $url
    if ($LASTEXITCODE -or (Get-AuthenticodeSignature $installer).Status -ne 'Valid'){throw 'Kiro installer verification failed'}
    $setup=Start-Process $installer -ArgumentList "/VERYSILENT /SUPPRESSMSGBOXES /NORESTART /MERGETASKS=!runcode /DIR=`"$root\Kiro`"" -PassThru
    if(!$setup.WaitForExit(100000) -or $setup.ExitCode -ne 0 -or (Get-AuthenticodeSignature $editor).Status -ne 'Valid'){throw 'Kiro setup failed'}
    $report.editorVersion=(Get-Item $editor).VersionInfo.ProductVersion
    $report.editorSHA256=(Get-FileHash $editor).Hash
    $manifest=Get-ChildItem "$root\Kiro" -File -Recurse -Filter package.json |
        Where-Object {$_.FullName -like '*\resources\app\extensions\kiro-remote\package.json'} | Select-Object -First 1
    if(!$manifest){throw 'Built-in Kiro Remote extension missing'}
    $meta=Get-Content -Raw $manifest.FullName|ConvertFrom-Json -AsHashtable
    if('onResolveRemoteAuthority:kiro-ssh' -notin $meta.activationEvents){throw 'Kiro Remote SSH resolver missing'}
    $report.remoteVersion=$meta.version
    $probe="$ext\imeqa.kiro-observe-1.0.0"
    $null=New-Item -ItemType Directory "$profileDir\User",$probe -Force
    Copy-Item "$PSScriptRoot\kiro-observe.js" $probe
    @{name='kiro-observe';publisher='imeqa';version='1.0.0';engines=@{vscode='^1.90.0'};main='./kiro-observe.js';
      activationEvents=@('*');extensionKind=@('ui');capabilities=@{untrustedWorkspaces=@{supported=$true}}} |
        ConvertTo-Json -Depth 5 | Set-Content "$probe\package.json" -Encoding utf8NoBOM
    @{name=$name;authority=$authority;log=$log;events=$events;request="$root\request-terminal"} |
        ConvertTo-Json | Set-Content "$probe\fixture.json" -Encoding utf8NoBOM
    @{'kiroRemote.sshConfigFile'=$conf;'window.title'='${activeEditorShort} - Kiro';'workbench.startupEditor'='none';
      'files.autoSave'='afterDelay';'files.autoSaveDelay'=100;'files.insertFinalNewline'=$false;'editor.formatOnSave'=$false;
      'update.mode'='none';'telemetry.telemetryLevel'='off';'extensions.autoUpdate'=$false;'extensions.autoCheckUpdates'=$false;
      'terminal.integrated.shellIntegration.enabled'=$false;'git.enabled'=$false} |
        ConvertTo-Json | Set-Content "$profileDir\User\settings.json" -Encoding utf8NoBOM
    Progress-Stage 'connect'
    $uri="vscode-remote://$authority/home/imeqa/fixture/$name"
    $arg='--user-data-dir "{0}" --extensions-dir "{1}" --new-window --disable-gpu --force-renderer-accessibility --locale=en --file-uri "{2}"' -f $profileDir,$ext,$uri
    $ide=Start-Process $editor -ArgumentList $arg -PassThru
    $watch=Start-Process powershell.exe -ArgumentList ('-NoProfile -NonInteractive -File "{0}\kiro-dialog.ps1" -KiroId {1} -Root "{2}" -Alias imeqa' -f $PSScriptRoot,$ide.Id,$root) -PassThru -WindowStyle Hidden
    if(!('DictationDesktop' -as [type])){Add-Type -Path "$PSScriptRoot/Desktop.cs"}
    $deadline=[datetime]::UtcNow.AddSeconds(120)
    do {
        Start-Sleep -Milliseconds 600
        if((Test-Path "$root\dialogs") -and ('login-offered' -in (Get-Content "$root\dialogs")) -and
           !(Test-Path $events) -and [datetime]::UtcNow -gt $deadline.AddSeconds(-75)){
            throw 'Kiro login required before the remote document was available'
        }
        $last=Read-Probe | Select-Object -Last 1
        if([datetime]::UtcNow -gt $deadline){throw 'No active authenticated Kiro SSH document'}
    } until($last.focused -and !$last.dirty -and $last.text -ceq 'AB' -and [DictationDesktop]::ForegroundIs($editor,$name))
    $null=New-Item -Type File "$root\stop-ui"
    Progress-Stage 'ime'
    $exe="$root\ImeSolo.exe"
    Copy-Item pack/ImeSolo/ImeSolo.exe $exe
    Copy-Item pack/ImeSolo/runtime $root -Recurse
    $report.exeSHA256=(Get-FileHash $exe).Hash
    Set-Content "$root\ImeSolo.ini" -Value "[Keys]`r`nShortcut=369`r`n[Voice]`r`nNative=1" -Encoding Ascii
    $app=Start-Process $exe -WorkingDirectory $root -ArgumentList '--background' -PassThru
    Start-Sleep 4
    $null=[VendorProbe]::Activate('{B722B5D7-0C4C-4933-A7B9-DF8C91F2C643}','{0C7479AF-F27F-488C-A46B-5BDA6BF43E50}')
    Start-Sleep -Milliseconds 1000
    $report.tsf=[VendorProbe]::Active()
    $report.layout=[VendorProbe]::Layout()
    if ($report.tsf -notmatch 'b722b5d7' -or $report.layout -ne '08040804' -or $app.HasExited){throw 'Wrong input method or process'}
    Progress-Stage 'file'
    $report.file=Invoke-KiroFile $editor $name $app $wav "$linux\$name"
    $report.after=Read-KiroRemote $name
    $last=Read-Probe|Select-Object -Last 1
    $report.remoteConfirmed=$report.after -ceq $report.file.actual -and $last.text -ceq $report.after -and
        $last.focused -and !$last.dirty -and $last.empty -and $last.caret -eq ($last.text.Length-1)
    Progress-Stage 'terminal'
    $null=New-Item -Type File "$root\request-terminal"
    $deadline=[datetime]::UtcNow.AddSeconds(35)
    do{
        Start-Sleep -Milliseconds 500
        if([datetime]::UtcNow -gt $deadline){throw 'No active Linux terminal sink'}
    }until((Test-Path "$linux\terminal.txt") -and ('terminal-active' -in (Get-Content $events)))
    Start-Sleep 1
    $report.terminal=Invoke-KiroTerminal $null $editor $name $app $wav "$linux\terminal.txt"
    $report.terminalSSH=Read-KiroRemote 'terminal.txt'
    $report.pass=$report.file.pass -and $report.remoteConfirmed -and $report.terminal.pass -and ($report.terminal.actual -ceq $report.terminalSSH)
    Progress-Stage 'complete'
} catch {
    $report.error=$_.Exception.GetBaseException().Message
    $report.line=$_.InvocationInfo.ScriptLineNumber
} finally {
    $report.active=@(Read-Probe)
    foreach($file in 'dialogs','events'){
        if(Test-Path "$root\$file"){$report[$file]=@(Get-Content "$root\$file" | Where-Object {$_ -match '^[a-z-]+$'})}
    }
    if(Test-Path "$root\sshd.log"){
        $report.authenticated=@(Select-String -Path "$root\sshd.log" -SimpleMatch 'Accepted publickey for imeqa').Count
    }
    # Only categorical diagnostics, never raw logs or login screenshots.
    if(Test-Path "$profileDir\logs"){
        $signals=[ordered]@{resolver='kiro-ssh|kiro-remote';authority='noncanonical|invalid authority|invalid remote authority';
            trust='trust this host|untrusted';key='host key verification|host key mismatch';permission='permission denied';
            rejected='connection refused';timeout='timeout|timed out';remoteSetup='installing.+server|installing.+remote';
            disk='no space left|not enough disk';network='download failed|failed to download|TLS error';
            login='sign in to Kiro|login required';probe='imeqa.kiro-observe';error='resolveAuthority.*(failed|error)'}
        $signals['kernel']='kernel.+(old|unsupported|required)|unsupported kernel|glibc|GLIBCXX'
        $signals['dependency']='command not found|no such file or directory|cannot execute|cannot find module'
        $signals['archive']='tar.+error|unexpected end of file|corrupt archive|verification failed'
        $signals['connect']='connection error|failed to connect|could not connect|failed to start|server terminated'
        $signals['proxy']='proxy error|certificate|ENOTFOUND|getaddrinfo|ECONNRESET'
        $signals['http']='403 Forbidden|404 Not Found|HTTP 4[0-9][0-9]|HTTP 5[0-9][0-9]'
        $report.signals=@()
        foreach($f in (Get-ChildItem "$profileDir\logs" -File -Recurse -ErrorAction Ignore|Where-Object Extension -eq '.log')){
            try{$text=[IO.File]::ReadAllText($f.FullName)}catch{continue}
            foreach($key in $signals.Keys){
                if($text -match $signals[$key] -and $key -notin $report.signals){$report.signals+=$key}
            }
        }
    }
    # Only categorical Linux server diagnostics. No log bodies, host keys, tokens or auth screens.
    if($report.before -ceq 'AB'){
        $diag=@'
set -u
for cmd in wget curl tar bash uname gzip ps ss; do command -v "$cmd" >/dev/null || echo "missing-$cmd"; done
if [ "$(uname -r | cut -d. -f1)" -lt 5 ]; then echo older-kernel; fi
if [ -d "$HOME/.kiro-server" ]; then echo server-dir; fi
if find "$HOME" -type f -name node -print -quit | grep -q .; then echo node-present; fi
if find "$HOME" -type f -iname "*kiro*" -print -quit | grep -q .; then echo kiro-present; fi
if ps -u imeqa -o comm= | grep -Eq 'node|kiro'; then echo server-running; fi
for log in $(find "$HOME" -maxdepth 6 -type f -name '*.log' -size -2M); do
    grep -Eqi 'fatal|exception|error|unsupported' "$log" && echo server-error
    grep -Eqi 'kernel|glibc|GLIBCXX|library not found' "$log" && echo server-requirements
    grep -Eqi 'listening on|extension host agent started' "$log" && echo server-listening
done
exit 0
'@
        try{
            $report.remoteSignals=@($diag.Replace("`r","")| & $ssh -T -F $conf imeqa 'bash -s' 2>$null |
                Where-Object {$_ -match '^(missing-(wget|curl|tar|bash|uname|gzip|ps|ss)|older-kernel|node-present|kiro-present|server-(dir|running|error|requirements|listening))$'} | Sort-Object -Unique)
        }catch{$report.remoteSignals=@('unavailable')}
    }
    [IO.File]::WriteAllText("$out\Kiro-SSH.json",($report | ConvertTo-Json -Depth 9))
    foreach($p in $watch,$ide,$app){if($p -and !$p.HasExited){try{$p.Kill($true)}catch{}}}
    Stop-KiroLinux $distro $root
    Remove-Item -Force -Recurse -LiteralPath $root -ErrorAction Ignore
    Write-Host "Kiro stage=$($report.stage) pass=$($report.pass), file=$($report.file.pass), terminal=$($report.terminal.pass), line=$($report.line)"
}
if(!$report.pass){throw 'Kiro remote validation incomplete. See observations/Kiro-SSH.json'}
