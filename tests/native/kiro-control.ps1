# Control only. Kiro opens the Linux fixture through the WSL UNC share.
# Its real local integrated terminal runs native OpenSSH to the same Linux.
# Do not treat this as built-in Kiro Remote SSH, login or chat coverage.
$ErrorActionPreference='Stop'
if ($env:RUNNER_ENVIRONMENT -ne 'github-hosted' -or $env:OS -ne 'Windows_NT' -or
    ![Environment]::UserInteractive -or $env:USE_VENDOR -ne '1' -or
    (Get-Process Kiro,ImeSolo,iFlyVoice -ErrorAction Ignore)) {throw 'Expected unused isolated Windows desktop'}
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
$out=(Resolve-Path observations).Path
$report=[ordered]@{scope='Kiro WSL UNC and local integrated OpenSSH to Ubuntu WSL1 loopback';stage='setup';
    builtInRemoteSSH=$false;authenticatedUiVerified=$false;chat='not tested';input='offline';
    pass=$false;shortcut='Alt+F2';doc=$name}
$ide=$app=$null
$null=New-Item -ItemType Directory -Path $root
function Progress-Stage([string]$stage) {
    $report.stage=$stage
    Write-Host "Kiro UNC + OpenSSH: $stage"
}
function Read-KiroRemote([string]$leaf) {
    if($leaf -notin $name,'terminal.txt'){throw 'Unexpected SSH target'}
    $data=& $ssh -nT -F $conf imeqa "base64 -w0 /home/imeqa/fixture/$leaf"
    if($LASTEXITCODE){throw "OpenSSH read failed ($LASTEXITCODE)"}
    [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String([string]$data))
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
Host imeqa-sink
  RemoteCommand stty -icanon min 1 time 0 && exec cat > /home/imeqa/fixture/terminal.txt
Host imeqa imeqa-sink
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
    # One-purpose test profile. A real shortcut opens the terminal. There is
    # no extension, shell input API or programmatic text entry in this test.
    $null=New-Item -ItemType Directory "$profileDir\User",$ext -Force
    # The sole user build task launches OpenSSH directly in a focused terminal.
    # No workspace task, autorun, account or trust change. A prompt stops the test.
    $task=@{
        label='ImeSolo SSH fixture'; type='process'; command=$ssh
        args=@('-tt','-F',$conf,'imeqa-sink'); options=@{cwd=$root}
        group=@{kind='build';isDefault=$true}; problemMatcher=@()
        presentation=@{reveal='always';focus=$true;panel='dedicated';echo=$false;showReuseMessage=$false}
    }
    @{version='2.0.0';tasks=@($task)} | ConvertTo-Json -Depth 8 |
        Set-Content "$profileDir\User\tasks.json" -Encoding utf8NoBOM
    @{'security.allowedUNCHosts'=@('wsl$');'window.title'='${activeEditorShort} - Kiro';
      'workbench.startupEditor'='none';'files.autoSave'='afterDelay';'files.autoSaveDelay'=100;
      'files.insertFinalNewline'=$false;'editor.formatOnSave'=$false;'git.enabled'=$false;
      'update.mode'='none';'telemetry.telemetryLevel'='off';
      'terminal.integrated.cwd'=$root;'terminal.integrated.enablePersistentSessions'=$false;
      'terminal.integrated.shellIntegration.enabled'=$false} |
          ConvertTo-Json -Depth 8 | Set-Content "$profileDir\User\settings.json" -Encoding utf8NoBOM
    Progress-Stage 'open-unc'
    $arg='--user-data-dir "{0}" --extensions-dir "{1}" --new-window --disable-extensions --disable-gpu --skip-welcome --skip-release-notes "{2}"' -f $profileDir,$ext,"$linux\$name"
    $ide=Start-Process $editor -ArgumentList $arg -PassThru
    if(!('DictationDesktop' -as [type])){Add-Type -Path "$PSScriptRoot/Desktop.cs"}
    $deadline=[datetime]::UtcNow.AddSeconds(80)
    do{
        Start-Sleep -Milliseconds 450
        if([datetime]::UtcNow -gt $deadline){throw 'No foreground Kiro UNC document'}
    }until([DictationDesktop]::ForegroundIs($editor,$name))
    Progress-Stage 'ime'
    $exe="$root\ImeSolo.exe"
    Copy-Item pack/ImeSolo/ImeSolo.exe $exe
    Copy-Item pack/ImeSolo/runtime $root -Recurse
    $report.exeSHA256=(Get-FileHash $exe).Hash
    Set-Content "$root\ImeSolo.ini" -Value "[Keys]`r`nShortcut=369`r`n[Voice]`r`nNative=0" -Encoding Ascii
    $app=Start-Process $exe -WorkingDirectory $root -PassThru
    Start-Sleep 4
    $null=[VendorProbe]::Activate('{B722B5D7-0C4C-4933-A7B9-DF8C91F2C643}','{0C7479AF-F27F-488C-A46B-5BDA6BF43E50}')
    Start-Sleep -Milliseconds 1000
    $report.tsf=[VendorProbe]::Active()
    $report.layout=[VendorProbe]::Layout()
    if ($report.tsf -notmatch 'b722b5d7' -or $report.layout -ne '08040804' -or $app.HasExited){throw 'Wrong input method or process'}
    Progress-Stage 'file'
    $report.file=Invoke-KiroFile $editor $name $app $wav "$linux\$name" -Offline
    $report.after=Read-KiroRemote $name
    $report.expected='立法机关采纳了第二种意见。'*2
    $report.remoteConfirmed=($report.after -ceq ('A'+$report.expected+'7B')) -and ($report.after -ceq $report.file.actual)
    $report.bundledEngine=& "$PSScriptRoot/runtime.ps1" $app.Id $root
    Progress-Stage 'terminal'
    # Invoke Kiro's Run Build Task once. No subsequent Enter or dialog clicks.
    Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class KiroTerminalChord {
    [DllImport("user32.dll")] static extern void keybd_event(byte key,byte scan,uint flags,UIntPtr extra);
    public static void Build() {
        keybd_event(0xa2,0x1d,0,UIntPtr.Zero);
        keybd_event(0xa0,0x2a,0,UIntPtr.Zero);
        try {
            keybd_event(0x42,0x30,0,UIntPtr.Zero);
            System.Threading.Thread.Sleep(45);
        } finally {
            keybd_event(0x42,0x30,2,UIntPtr.Zero);
            keybd_event(0xa0,0x2a,2,UIntPtr.Zero);
            keybd_event(0xa2,0x1d,2,UIntPtr.Zero);
        }
    }
}
'@
    if((Test-Path "$linux\terminal.txt") -or ![DictationDesktop]::ForegroundIs($editor,$name)){
        throw 'Stale terminal sink or wrong Kiro editor'
    }
    $report.terminalShortcut='Ctrl+Shift+B'
    $report.terminalLaunch='Kiro user build task (process)'
    [KiroTerminalChord]::Build()
    $deadline=[datetime]::UtcNow.AddSeconds(24)
    while(!(Test-Path "$linux\terminal.txt") -and [datetime]::UtcNow -lt $deadline){
        Start-Sleep -Milliseconds 350
    }
    $children=@(Get-CimInstance Win32_Process -Filter "Name='ssh.exe'" |
        Where-Object {$_.ExecutablePath -eq $ssh -and $_.CommandLine -like "*$conf*" -and $_.CommandLine -like '*imeqa-sink*'})
    $report.terminalSSHProcess=($children.Count -eq 1)
    if(!(Test-Path "$linux\terminal.txt")){throw 'OpenSSH terminal sink missing'}
    if(!$report.terminalSSHProcess){throw 'Expected one live OpenSSH terminal task'}
    Start-Sleep 1
    $report.terminal=Invoke-KiroTerminal $null $editor $name $app $wav "$linux\terminal.txt" -Offline
    $report.terminalSSH=Read-KiroRemote 'terminal.txt'
    $report.terminalConfirmed=($report.terminalSSH -ceq ('4'+$report.expected+'7')) -and
        ($report.terminal.actual -ceq $report.terminalSSH)
    $report.documentStable=(Read-KiroRemote $name) -ceq $report.after
    $report.pass=$report.file.pass -and $report.remoteConfirmed -and $report.terminal.pass -and $report.terminalConfirmed -and $report.documentStable
    Progress-Stage 'complete'
} catch {
    $report.error=$_.Exception.GetBaseException().Message
    $report.line=$_.InvocationInfo.ScriptLineNumber
} finally {
    if(Test-Path "$root\sshd.log"){
        $report.authenticated=@(Select-String -Path "$root\sshd.log" -SimpleMatch 'Accepted publickey for imeqa').Count
    }
    [IO.File]::WriteAllText("$out\Kiro-UNC.json",($report | ConvertTo-Json -Depth 9))
    foreach($p in $ide,$app){if($p -and !$p.HasExited){try{$p.Kill($true)}catch{}}}
    Stop-KiroLinux $distro $root
    Remove-Item -Force -Recurse -LiteralPath $root -ErrorAction Ignore
    Write-Host "Kiro control $($report.stage) pass=$($report.pass), file=$($report.file.pass), terminal=$($report.terminal.pass), line=$($report.line)"
}
if(!$report.pass){throw 'Kiro UNC control incomplete. See observations/Kiro-UNC.json'}
