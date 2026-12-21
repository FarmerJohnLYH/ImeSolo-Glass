# Isolated interactive GitHub Windows runner after matrix.ps1 audio and IME preparation.
# Measure the actual foreground Kiro *window owner's* integrity, not its installer,
# renderer or the remote SSH account. Only the temporary AB file is opened.
param([switch]$IncludeBaseline)
$ErrorActionPreference='Stop'
if(!$IsWindows -or $env:RUNNER_ENVIRONMENT -ne 'github-hosted' -or ![Environment]::UserInteractive -or
    !$env:LOCALAPPDATA -or (Get-Process Kiro,ImeSolo -ErrorAction Ignore)){throw 'Need a clean hosted desktop'}
Add-Type -Path "$PSScriptRoot/levels.cs"
if(!('DictationDesktop' -as [type])){Add-Type -Path "$PSScriptRoot/Desktop.cs"}
$out=(Resolve-Path observations).Path
$work=Join-Path $env:LOCALAPPDATA ('ImeSolo-IL-'+[guid]::NewGuid().ToString('N'))
$null=New-Item -ItemType Directory -Path $work
$report=[ordered]@{pass=$false;candidatePass=$false;baselinePass=$false;baselineOutcome='not-run';scope='Kiro local document, offline, no chat or remote sign-in';cases=@();stage='preflight'}
function Run-Level([string]$name,[int]$client,[int]$target,[switch]$Baseline,[switch]$Denied) {
    $tmp=Join-Path $work $name
    $profileDir="$tmp\profile"
    $null=New-Item -Path "$profileDir\User" -ItemType Directory -Force
    $record=[ordered]@{name=$name;baseline=[bool]$Baseline;expectedClient=$client;expectedEditor=$target;pass=$false;stage='prepare'}
    $report.cases+=@($record)
    $desk=$app=$ide=$null
    try {
        $bundle=if($Baseline){"$work\previous\ImeSolo"}else{(Resolve-Path 'pack/ImeSolo').Path}
        $exe="$tmp\ImeSolo.exe"
        Copy-Item -LiteralPath "$bundle\ImeSolo.exe" $exe
        Copy-Item -LiteralPath "$bundle\runtime" $tmp -Recurse
        $record.sha256=(Get-FileHash -LiteralPath $exe).Hash
        $record.version=(Get-Item -LiteralPath $exe).VersionInfo.FileVersion
        [IO.File]::WriteAllLines("$tmp\ImeSolo.ini", [string[]]@('[Keys]','Shortcut=369','[Voice]','Native=0','[Interface]','ShowHud=1'),[Text.Encoding]::ASCII)
        $cfg=@{
            'workbench.startupEditor'='none';'workbench.welcomePage.walkthroughs.openOnInstall'=$false;
            'workbench.enableExperiments'=$false;'files.autoSave'='afterDelay';'files.autoSaveDelay'=100;
            'files.insertFinalNewline'=$false;'editor.formatOnSave'=$false;'editor.minimap.enabled'=$false;
            'update.mode'='none';'telemetry.telemetryLevel'='off';'extensions.autoUpdate'=$false;'extensions.autoCheckUpdates'=$false
        }
        [IO.File]::WriteAllText("$profileDir\User\settings.json",($cfg|ConvertTo-Json))
        $fixture=[guid]::NewGuid().ToString('N')+'.txt'
        $doc="$tmp\$fixture"
        [IO.File]::WriteAllText($doc,'AB')
        $desk=[DictationDesktop]::new()
        $desk.checkOrb=$false
        if(!$Denied){$desk.OpenAudio()}
        $record.stage='start-ime'
        if($client -eq 8192){
            $app=[LevelCheck]::Medium($exe,'')
        }else{
            # Already high integrity. No runas verb or UAC interaction in this test.
            if($report.harnessRid -ne 12288 -or $target -ne 12288 -or $Baseline){throw 'Unexpected restart scenario'}
            $record.restartEntry='--restart-elevated'
            $app=Start-Process $exe -WorkingDirectory $tmp -ArgumentList $record.restartEntry -PassThru
        }
        if($app.HasExited){throw 'ImeSolo exited before the initial integrity check'}
        $record.clientRid=[LevelCheck]::Integrity($app.Id)
        for($i=0;$i -lt 80 -and [LevelCheck]::TrayPid() -ne $app.Id -and !$app.HasExited;$i++){Start-Sleep -Milliseconds 100}
        if($app.HasExited){
            $record.exitCode=$app.ExitCode
            throw 'ImeSolo exited before registering the tray'
        }
        if([LevelCheck]::TrayPid() -ne $app.Id){
            $app.Refresh()
            $record.hasErrorDialog=($app.MainWindowHandle -ne 0 -and $app.MainWindowTitle -ceq 'ImeSolo')
            $record.trayPid=[LevelCheck]::TrayPid()
            throw 'Expected tray not found'
        }
        $record.stage='start-kiro'
        $argv='--user-data-dir "{0}" --new-window --disable-extensions --disable-gpu --skip-welcome --skip-release-notes "{1}"' -f $profileDir,$doc
        $ide=if($target -eq 8192){[LevelCheck]::Medium($editor,$argv)}else{Start-Process $editor -ArgumentList $argv -PassThru}
        $record.stage='foreground'
        for($i=0;$i -lt 240 -and ![DictationDesktop]::ForegroundIs($editor,$fixture);$i++){
            if($i -in 50,100,150){
                $wins=@(Get-Process Kiro -ErrorAction Ignore | Where-Object {$_.Path -eq $editor -and $_.MainWindowTitle.Contains($fixture)})
                if($wins.Count -eq 1){$null=(New-Object -ComObject WScript.Shell).AppActivate([int]$wins[0].Id)}
            }
            Start-Sleep -Milliseconds 200
        }
        $desk.PrepareReview($editor,$fixture)
        Start-Sleep -Seconds 6
        if(![DictationDesktop]::ForegroundIs($editor,$fixture)){throw 'Kiro did not foreground the fixture'}
        $editorWindow=[DictationDesktop]::GetForegroundWindow()
        $editorId=[LevelCheck]::ForegroundPid()
        $record.editorRid=[LevelCheck]::Integrity($editorId)
        $record.stage='integrity'
        if($record.clientRid -ne $client -or $record.editorRid -ne $target){throw 'Unexpected measured integrity pair'}
        if($Denied){
            $record.stage='hotkey-block'
            $record.explicitRefusal=[LevelCheck]::Denied($app.Id,$editorId,$editorWindow)
            Start-Sleep -Milliseconds 650
            $record.noticeVisible=[LevelCheck]::NoticeVisible($app.Id,$editorId,$editorWindow)
            $record.foregroundUnchanged=([DictationDesktop]::GetForegroundWindow() -eq $editorWindow)
            $record.documentUnchanged=[IO.File]::ReadAllText($doc) -ceq 'AB'
            $record.noDecoder=@(Get-Process -Id $app.Id -Module | Where-Object {$_.ModuleName -eq 'EdgeEsr.dll'}).Count -eq 0
            if(!$record.explicitRefusal -or !$record.noticeVisible -or !$record.foregroundUnchanged -or !$record.documentUnchanged -or !$record.noDecoder -or [LevelCheck]::ForegroundPid() -ne $editorId){
                throw 'Expected explicit permission refusal before decoding'
            }
        }else{
            $record.stage='dictation'
            $expected='立法机关采纳了第二种意见。'*2
            try{$desk.Run($doc,$wav,2,$expected,$app.Id)}
            catch{
                if(!$Baseline){throw}
                $record.controlError=$_.Exception.GetBaseException().Message
            }
            $record.engine=& "$PSScriptRoot/runtime.ps1" $app.Id $tmp
            $record.documentUnchanged=[IO.File]::ReadAllText($doc) -ceq 'AB'
            if($desk.failure -or !$desk.started -or !$desk.stopped -or $desk.overlaySamples -le 0 -or
               $desk.focusEvents -or $desk.foregroundEvents){throw 'Focus or voice session not verified'}
            if($Baseline){
                # Negative control only. A UI fixture failure does not prove UIPI.
                $record.missingText=($desk.phase -eq 'final' -and $record.documentUnchanged -and !$desk.beforeStop -and !$desk.exact)
                if(!$record.missingText -and !$desk.caret){throw 'Indeterminate legacy control'}
            }elseif(!$desk.beforeStop -or !$desk.exact -or !$desk.caret -or $desk.phase -ne 'pass'){
                throw 'Incorrect final text, caret or streaming prefix'
            }
        }
        $record.stage='complete'
        $record.pass=$true
    }catch{
        $record.error=$_.Exception.GetBaseException().Message.Replace($work,'<temporary>')
        $record.line=$_.InvocationInfo.ScriptLineNumber
        if($app -and $app.HasExited){
            $record.exitCode=$app.ExitCode
            $record.earlyExit=$true
        }
        if($ide -and $ide.HasExited){$record.editorLaunchExitCode=$ide.ExitCode}
    }finally{
        if($desk){
            foreach($field in 'phase','audioMs','firstWriteMs','beforeStop','exact','caret','samples','overlaySamples','focusEvents','foregroundEvents'){
                $record[$field]=$desk.$field
            }
            $desk.Dispose()
        }
        if($app -and !$app.HasExited){
            $desk.CloseTestApp($app.Id)
            if(!$app.WaitForExit(3000)){$app.Kill();$null=$app.WaitForExit(3000)}
        }
        if($ide -and !$ide.HasExited){
            $null=$ide.CloseMainWindow()
            if(!$ide.WaitForExit(3500)){$ide.Kill($true)}
        }
        Write-Host "LEVELS $name stage=$($record.stage) measured=$($record.clientRid)/$($record.editorRid) pass=$($record.pass) $($record.error)"
    }
}
try {
    $report.harnessRid=[LevelCheck]::Integrity($PID)
    $report.mediumMode='local restricted child at medium integrity, original group ACLs'
    $desktopPid=[LevelCheck]::ShellPid()
    if($desktopPid){$report.shellRid=[LevelCheck]::Integrity($desktopPid)}
    if($report.harnessRid -ne 12288){throw 'No high-integrity test desktop. Matrix unavailable.'}
    $wav=(Resolve-Path speech.wav).Path
    $report.wav=(Get-FileHash $wav).Hash
    if($report.wav -ne 'aacdc76fc8b37bc2bdd1c05a4bfd42a5ac3333a53c06088abe9814fb1e5e0912'){throw 'Wrong audio fixture'}
    $ref='portable/ImeSolo-1.7.0-Portable.zip'
    if((Get-FileHash $ref).Hash -ne 'a2f9c862c5efcd9b59787ffaa3d1294c70dea85a727b913fbc00db0cad4d5eff'){throw 'Wrong baseline'}
    Expand-Archive $ref "$work\previous"
    $report.stage='editor installation'
    $meta=Invoke-RestMethod 'https://prod.download.desktop.kiro.dev/stable/metadata-win32-x64-user-stable.json'
    $url=$meta.releases[0].updateTo.url
    if(!$url.StartsWith('https://prod.download.desktop.kiro.dev/')){throw 'Unexpected editor origin'}
    $setup="$work\KiroSetup.exe"
    curl.exe -fsSL --retry 3 --connect-timeout 15 --max-time 120 -o $setup $url
    if($LASTEXITCODE -or (Get-AuthenticodeSignature $setup).Status -ne 'Valid'){throw 'Unverified Kiro installer'}
    $dest="$work\Kiro"
    $installer=Start-Process $setup -ArgumentList ('/VERYSILENT /SUPPRESSMSGBOXES /NORESTART /MERGETASKS=!runcode /DIR="{0}"' -f $dest) -PassThru
    if(!$installer.WaitForExit(95000) -or $installer.ExitCode){throw 'Kiro installation failed'}
    $editor="$dest\Kiro.exe"
    if((Get-AuthenticodeSignature $editor).Status -ne 'Valid'){throw 'Unverified Kiro.exe'}
    $report.kiro=(Get-Item $editor).VersionInfo.ProductVersion
    $report.stage='matrix'
    Run-Level 'medium-to-medium' 8192 8192
    Run-Level 'medium-to-high' 8192 12288 -Denied
    Run-Level 'high-to-high' 12288 12288
    $report.candidatePass=($report.cases.Count -eq 3 -and @($report.cases | Where-Object {
        $_.baseline -or !$_.pass -or $_.version -ne '1.8.0'
    }).Count -eq 0)
    $report.pass=$report.candidatePass
    if($IncludeBaseline){
        Run-Level 'baseline-1.7.0-medium-to-high' 8192 12288 -Baseline
        $control=$report.cases[-1]
        $report.baselinePass=($control.baseline -and $control.version -eq '1.7.0' -and $control.pass)
        $report.baselineOutcome=if(!$report.baselinePass){"incomplete-$($control.stage)"}
            elseif($control.missingText){'no-text'}
            else{'text-delivered'}
        $report.pass=($report.candidatePass -and $report.baselinePass -and $report.cases.Count -eq 4 -and @($report.cases | Where-Object {!$_.pass}).Count -eq 0)
    }
    $report.stage='complete'
}catch{
    $report.error=$_.Exception.GetBaseException().Message.Replace($work,'<temporary>')
    $report.line=$_.InvocationInfo.ScriptLineNumber
}finally{
    $report | ConvertTo-Json -Depth 5 | Set-Content "$out/levels.json" -Encoding utf8
    Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue
}
if(!$report.pass){throw 'Incomplete local integrity matrix. See levels.json.'}
