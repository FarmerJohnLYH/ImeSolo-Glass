# Existing verified assets only. Exercise a fresh shipping executable, then restart
# twice in the same directory. Only the child inherits the disabled network proxy.
$ErrorActionPreference='Stop'
if($env:RUNNER_ENVIRONMENT -ne 'github-hosted' -or !$env:RUNNER_TEMP -or
   ![Environment]::UserInteractive -or $PSVersionTable.PSVersion.Major -lt 7){throw 'Isolated desktop required'}
& "$PSScriptRoot/shortcuts.ps1" -LoadControlsOnly
Add-Type -AssemblyName System.Drawing
Add-Type -AssemblyName System.Windows.Forms
$base=Join-Path $env:RUNNER_TEMP ('AI 面板 '+[guid]::NewGuid().ToString('N'))
$exe=(Resolve-Path 'pack/ImeSolo/ImeSolo.exe').Path
$assets=(Resolve-Path 'asset-cache').Path
$zip='llama-b9000-bin-win-cpu-x64.zip'
$gg='qwen3-0.6b-polish-v8b-q8_0.gguf'
$rtSha='8294e287933d3212aa93a32e1ceb800722bede14d9692d405679d4ba77cf05db'
$ggSha='f02d9c62d249bad358d491ec0864509c7dfe5b370c216f18951282e80a3dfc43'
$out="$pwd/observations"
$state=[ordered]@{pass=$false;build=(Get-FileHash $exe).Hash;frames=@();stage='assets';launches=@()}
$app=$null
$desktop=$null
function Save-State { $state|ConvertTo-Json -Depth 6|Set-Content "$out/panel-ai.json" -Encoding UTF8 }
function Sample([string]$caseName) {
    $d=Join-Path $base $caseName
    $null=New-Item -ItemType Directory -Path $d
    Copy-Item $exe "$d/ImeSolo.exe"
    Copy-Item "$assets/$zip" $d
    [IO.File]::WriteAllText("$d/ImeSolo.ini","[Keys]`r`nShortcut=369`r`n[QA]`r`nOther=preserve`r`n",[Text.Encoding]::ASCII)
    $d
}
function Start-Panel {
    $info=[Diagnostics.ProcessStartInfo]::new()
    $info.FileName="$dir/ImeSolo.exe"
    $info.WorkingDirectory=$dir
    $info.UseShellExecute=$false
    $info.Environment['PSExecutionPolicyPreference']='Restricted'
    foreach($key in 'HTTP_PROXY','HTTPS_PROXY','ALL_PROXY'){$info.Environment[$key]='http://127.0.0.1:1'}
    $null=$info.Environment.Remove('NO_PROXY')
    $script:app=[Diagnostics.Process]::Start($info)
    $state.launches+=@($app.Id)
    [GlassKeyReview]::Start($app.Id)
    Start-Sleep -Milliseconds 380
    [GlassKeyReview]::Open($false)
}
function Stop-Panel {
    if($app -and !$app.HasExited){
        if([GlassKeyReview]::PanelOpen()){[GlassKeyReview]::Click(360,42)}
        [GlassKeyReview]::Close()
        if(!$app.WaitForExit(6500)){throw 'App did not exit'}
    }
}
function Frame([string]$label,[int]$expected) {
    $state.stage=$label
    $pt=[GlassKeyReview]::Position(326,279)
    $name="panel-ai-$label"
    & "$PSScriptRoot/snapshot.ps1" $name
    $im=[Drawing.Bitmap]::new("$out/$name.png")
    try{$color=$im.GetPixel($pt[0],$pt[1])}finally{$im.Dispose()}
    $on=([int]$color.G-[int]$color.R) -gt 75
    $state.frames+=@([ordered]@{name=$label;enabled=$on;pixel=@($color.R,$color.G,$color.B)})
    Save-State
    if($expected -ge 0 -and $on -ne [bool]$expected){throw "Wrong AI switch state at $label"}
}
function Check-Config([int]$expected) {
    $text=[IO.File]::ReadAllText("$dir/ImeSolo.ini")
    if($text -notmatch '(?m)^Shortcut=369\s*$' -or $text -notmatch '(?m)^Other=preserve\s*$'){throw 'Shortcut or unrelated option changed'}
    if($expected -ge 0 -and $text -notmatch "(?m)^Polish=$expected\s*$"){throw 'Incorrect AI preference'}
    if($expected -lt 0 -and $text -match '(?m)^Polish=1\s*$'){throw 'Unexpected opt-in'}
}
function Wait-Setup([int]$expected){
    $end=[DateTime]::UtcNow.AddSeconds(100)
    do{
        Start-Sleep -Milliseconds 180
        if($app.HasExited){throw 'App exited during setup'}
        if(Test-Path "$dir/ImeSolo-AI.log"){
            $inputLog=[IO.File]::Open("$dir/ImeSolo-AI.log",[IO.FileMode]::Open,[IO.FileAccess]::Read,[IO.FileShare]::ReadWrite)
            $reader=[IO.StreamReader]::new($inputLog)
            try{$log=$reader.ReadToEnd()}finally{$reader.Dispose()}
            if($log -match '(?m)^exit=(\d+)\s*$'){
                if([int]$Matches[1] -ne $expected){throw "Unexpected installation result $($Matches[1])"}
                if($log -match 'source=online|curl=' -or $log -notmatch 'source=offline asset=model' -or
                   $log -notmatch 'source=offline asset=runtime'){throw 'Offline path not verified'}
                Start-Sleep -Milliseconds 700
                return
            }
        }
    }while([DateTime]::UtcNow -lt $end)
    throw 'No completion record'
}
try {
    Save-State
    if((Get-FileHash "$assets/$zip").Hash -ne $rtSha -or (Get-FileHash "$assets/$gg").Hash -ne $ggSha){throw 'Unverified assets'}
    $null=New-Item -ItemType Directory $base
    # Provide the same blank foreground host as the other desktop scenarios.
    $desktop=Start-Process notepad.exe -WindowStyle Maximized -PassThru
    if (!$desktop.WaitForInputIdle(6500)) {throw 'Notepad failed to open'}
    Start-Sleep -Milliseconds 950
    $dir=Sample '正常安装'
    Copy-Item "$assets/$gg" $dir
    Start-Panel
    Frame '01-default' 0
    Check-Config -1
    [GlassKeyReview]::Click(335,279)
    Frame '02-progress' -1
    Wait-Setup 0
    Frame '03-enabled' 1
    Check-Config 1
    $state.model=(Get-FileHash "$dir/ai/model.gguf").Hash
    if($state.model -ne $ggSha -or !(Test-Path "$dir/ai/llama-completion.exe")){throw 'Missing installed model or runtime'}
    Stop-Panel
    Start-Panel
    Frame '04-reopened' 1
    Check-Config 1
    [GlassKeyReview]::Click(335,279)
    Frame '05-disabled' 0
    Check-Config 0
    Stop-Panel
    Start-Panel
    Frame '06-reopened' 0
    Check-Config 0
    Stop-Panel
    $dir=Sample '损坏的模型'
    [IO.File]::WriteAllText("$dir/$gg",'not a GGUF file')
    Start-Panel
    [GlassKeyReview]::Click(335,279)
    Wait-Setup 16
    Frame '07-rejected' 0
    Check-Config -1
    if(Test-Path "$dir/ai/model.gguf"){throw 'Corrupted file was published'}
    Stop-Panel
    $state.stage='complete';$state.rejected=16;$state.preserved=$true;$state.pass=$true
} catch {
    $state.error=$_.Exception.Message
    $state.line=$_.InvocationInfo.ScriptLineNumber
    & "$PSScriptRoot/snapshot.ps1" 'panel-ai-error'
    throw
} finally {
    Save-State
    if($app -and !$app.HasExited){$app.Kill($true);$null=$app.WaitForExit(4000)}
    if($desktop -and !$desktop.HasExited){$null=$desktop.CloseMainWindow()}
    Remove-Item $base -Recurse -Force -ErrorAction SilentlyContinue
}
