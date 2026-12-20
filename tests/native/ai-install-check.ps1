# Run with pwsh 7 on a disposable Windows runner only. Only child processes
# inherit the Restricted setting and, for offline tests, a loopback proxy.
# Do not export stdout, request URLs, downloaded binaries, or environment data.
$ErrorActionPreference = 'Stop'
if ($env:RUNNER_ENVIRONMENT -ne 'github-hosted' -or $env:RUNNER_OS -ne 'Windows' -or
    !$env:RUNNER_TEMP -or ![Environment]::Is64BitProcess -or $PSVersionTable.PSVersion.Major -lt 7) {
    throw 'Requires a disposable GitHub-hosted Windows x64 machine and pwsh 7'
}
$root = Join-Path $env:RUNNER_TEMP ('中文 润色测试 ' + [guid]::NewGuid().ToString('N'))
$legacy = (Resolve-Path './pack/ImeSolo/ImeSolo.exe').Path
$new = (Resolve-Path './build/ImeSolo.exe').Path
$legacySha = '34f85927b79b1ebe290a9a6d3213422a368f89f94505da9c54dbdfaf7f5eead2'
$rt = 'llama-b9000-bin-win-cpu-x64.zip'
$gg = 'qwen3-0.6b-polish-v8b-q8_0.gguf'
$asset = Join-Path $PWD 'asset-cache'
$rtSha = '8294e287933d3212aa93a32e1ceb800722bede14d9692d405679d4ba77cf05db'
$ggSha = 'f02d9c62d249bad358d491ec0864509c7dfe5b370c216f18951282e80a3dfc43'
$ini = "[Keys]`r`nShortcut=369`r`n[Features]`r`nPolish=0`r`n[Interface]`r`nRightClickOriginal=0`r`n"
$null = New-Item -ItemType Directory $root
$null = New-Item -ItemType Directory './observations' -Force
$report = Join-Path $PWD 'observations/ai-install.json'
$r = [ordered]@{
    build=(Get-FileHash $new).Hash
    baseline=(Get-FileHash $legacy).Hash
    os=[Environment]::OSVersion.Version.ToString()
    chineseAndSpaces=$root.Contains('中文 润色测试')
    trials=[ordered]@{}
    complete=$false
}
function Save-Report {
    $r | ConvertTo-Json -Depth 7 | Set-Content -LiteralPath $report -Encoding utf8
}
function Make-Sample([string]$label,[string]$binary=$new) {
    $folder=Join-Path $root $label
    $null=New-Item -ItemType Directory $folder
    Copy-Item -LiteralPath $binary -Destination "$folder/ImeSolo.exe"
    [IO.File]::WriteAllText("$folder/ImeSolo.ini",$ini,[Text.Encoding]::ASCII)
    return $folder
}
function Invoke-Child([string]$file,[string]$cwd,[string[]]$argv,[int]$seconds,[bool]$blocked) {
    $info=[Diagnostics.ProcessStartInfo]::new()
    $info.FileName=$file
    $info.WorkingDirectory=$cwd
    $info.CreateNoWindow=$true
    $info.UseShellExecute=$false
    $info.RedirectStandardOutput=$info.RedirectStandardError=$true
    $info.StandardOutputEncoding=[Text.Encoding]::UTF8
    $info.Environment['PSExecutionPolicyPreference']='Restricted'
    if($blocked){
        foreach($var in 'HTTP_PROXY','HTTPS_PROXY','ALL_PROXY'){
            $info.Environment[$var]='http://127.0.0.1:1'
        }
        $null=$info.Environment.Remove('NO_PROXY')
    }
    foreach($arg in $argv){ $info.ArgumentList.Add($arg) }
    $clock=[Diagnostics.Stopwatch]::StartNew()
    $p=[Diagnostics.Process]::Start($info)
    try {
        $stdout=$p.StandardOutput.ReadToEndAsync()
        $stderr=$p.StandardError.ReadToEndAsync()
        if(!$p.WaitForExit($seconds*1000)){
            $p.Kill($true)
            $p.WaitForExit()
            return @{exit=-1;ms=$clock.ElapsedMilliseconds;out='';policyBlocked=$false}
        }
        $out=$stdout.GetAwaiter().GetResult().Trim()
        $err=$stderr.GetAwaiter().GetResult()
        return @{exit=$p.ExitCode;ms=$clock.ElapsedMilliseconds;out=$out;policyBlocked=($err -match 'PSSecurityException|UnauthorizedAccess|running scripts is disabled')}
    } finally { $p.Dispose() }
}
function Run-Step([string]$name,[string]$dir,[bool]$blocked=$true,[string]$cmd='--install-polish') {
    $r.stage=$name
    Save-Report
    $seconds=if($blocked){100}else{540}
    $v=Invoke-Child "$dir/ImeSolo.exe" $dir @($cmd) $seconds $blocked
    $e=[ordered]@{exit=$v.exit;ms=$v.ms;proxyBlocked=$blocked
        iniUnchanged=([IO.File]::ReadAllText("$dir/ImeSolo.ini") -ceq $ini)}
    if($cmd -eq '--test-polish'){
        # This switch only supplies the synthetic fixed input baked into ImeSolo.
        if($v.out.Length -le 100 -and $v.out -match '^[\u3400-\u9fff ，。！？、：；]*$'){$e.text=$v.out}
    } else {
        $log="$dir/ImeSolo-AI.log"
        $e.log=@()
        if(Test-Path -LiteralPath $log -PathType Leaf){
            $e.log=@([IO.File]::ReadAllLines($log) | Where-Object {
                $_ -match '^(curl=[0-9]+ http=[0-9]+ os=[0-9]+|tar=[0-9]+ os=[0-9]+|source=(online|offline|installed|cache) asset=(runtime|model)( resume=[0-9]+)?|verified=(runtime|model)|backup=1|ready=existing|exit=[0-9]+)$'
            })
        }
        if($v.exit -eq 0){
            $e.missing=@('llama-completion.exe','llama.dll','llama-common.dll','ggml.dll','ggml-base.dll',
                        'ggml-cpu-x64.dll','libomp140.x86_64.dll','AI-NOTICES.txt','model.gguf' |
                        Where-Object {!(Test-Path -LiteralPath "$dir/ai/$_" -PathType Leaf)})
            if(Test-Path "$dir/ai/model.gguf"){
                $e.model=(Get-FileHash -LiteralPath "$dir/ai/model.gguf").Hash
            }
        }
    }
    $r.trials[$name]=$e
    Save-Report
    Write-Host "AI $name exit=$($e.exit) ms=$($e.ms)"
}
function Valid([string]$path,[string]$sha) {
    return ((Test-Path -LiteralPath $path -PathType Leaf) -and (Get-FileHash -LiteralPath $path).Hash -eq $sha)
}
function Save-Prefix([string]$src,[string]$dst) {
    $f=[IO.File]::OpenRead($src)
    try {
        $b=[byte[]]::new(65536)
        if($f.Read($b,0,$b.Length) -ne $b.Length){throw 'Incomplete prefix'}
        [IO.File]::WriteAllBytes($dst,$b)
    } finally {$f.Dispose()}
}
try {
    if ($r.baseline -ne $legacySha -or $r.build -eq $legacySha){throw 'Incorrect builds'}
    $r.stage='policy'
    $ps="$env:windir/System32/WindowsPowerShell/v1.0/powershell.exe"
    $flags=@('-NoLogo','-NoProfile','-NonInteractive')
    $priorPolicy=$env:PSExecutionPolicyPreference
    try {
        $env:PSExecutionPolicyPreference='Restricted'
        $r.effectivePolicy=(& powershell.exe -NoProfile -NonInteractive -Command 'Get-ExecutionPolicy' | Out-String).Trim()
        $r.policyProbeExit=$LASTEXITCODE
        $r.restricted=$r.policyProbeExit -eq 0 -and $r.effectivePolicy -eq 'Restricted'
    } finally { $env:PSExecutionPolicyPreference=$priorPolicy }
    [IO.File]::WriteAllText("$root/probe.ps1","exit 0")
    $probe=Invoke-Child $ps $root ($flags+@('-File',"$root/probe.ps1")) 20 $true
    $r.scriptRejected=$probe.exit -ne 0 -and $probe.policyBlocked
    $old=Make-Sample '原始版本 161' $legacy
    Run-Step 'legacy' $old $false
    $r.stage='assets'
    $r.runtimeCached=Valid "$asset/$rt" $rtSha
    $r.modelCached=Valid "$asset/$gg" $ggSha
    $on=Make-Sample '在线下载'
    if ($r.runtimeCached -or $r.modelCached) {
        $null=New-Item -ItemType Directory "$on/.imesolo-ai-cache"
        if ($r.runtimeCached){Save-Prefix "$asset/$rt" "$on/.imesolo-ai-cache/runtime.part"}
        if ($r.modelCached){Save-Prefix "$asset/$gg" "$on/.imesolo-ai-cache/model.part"}
    }
    Run-Step 'online' $on $false
    if($r.trials.online.exit -eq 0){Run-Step 'inference' $on $true '--test-polish'}
    # If the previous prefetch job was unavailable, use the verified fresh
    # download and obtain the small runtime archive from the pinned URL.
    $model="$asset/$gg"
    $zip="$asset/$rt"
    if(!$r.modelCached -and $r.trials.online.model -eq $ggSha){$model="$on/ai/model.gguf"}
    if(!$r.runtimeCached){
        $zip="$root/runtime.zip"
        & "$env:windir/System32/curl.exe" --disable --proto '=https' --proto-redir '=https' --retry 1 --silent --fail --location --max-time 80 --output $zip "https://github.com/ggml-org/llama.cpp/releases/download/b9000/$rt"
    }
    $r.runtimeVerified=Valid $zip $rtSha
    $r.modelVerified=Valid $model $ggSha
    $blocked=Make-Sample '仅本地代理'
    Run-Step 'runtimeNetwork' $blocked
    if($r.runtimeVerified){
        Copy-Item -LiteralPath $zip -Destination "$blocked/$rt"
        Run-Step 'modelNetwork' $blocked
    }
    $bad=Make-Sample '损坏的推理引擎'
    $broken=[IO.File]::Create("$bad/$rt")
    try{$broken.SetLength(15918662)}finally{$broken.Dispose()}
    Run-Step 'badRuntime' $bad
    $r.badRuntimeUnpublished=!(Test-Path "$bad/ai/llama-completion.exe")
    if($r.runtimeVerified){
        $bad=Make-Sample '损坏的模型'
        Copy-Item -LiteralPath $zip -Destination "$bad/$rt"
        $broken=[IO.File]::Create("$bad/$gg")
        try{$broken.SetLength(639446880)}finally{$broken.Dispose()}
        Run-Step 'badModel' $bad
        $r.badModelUnpublished=!(Test-Path "$bad/ai/model.gguf")
    }
    if($r.runtimeVerified -and $r.modelVerified){
        $off=Make-Sample '离线修复'
        $null=New-Item -ItemType Directory "$off/ai"
        [IO.File]::WriteAllText("$off/ai/keep.me",'preserve-me')
        [IO.File]::WriteAllText("$off/ai/model.gguf",'partial')
        Copy-Item -LiteralPath $zip -Destination "$off/$rt"
        Copy-Item -LiteralPath $model -Destination "$off/$gg"
        Run-Step 'repair' $off
        $r.previousIntact=@(Get-ChildItem -LiteralPath $off -Directory -Force | Where-Object {
            $_.Name -like 'ai.backup-*' -and [IO.File]::ReadAllText("$($_.FullName)/keep.me") -ceq 'preserve-me' -and
            [IO.File]::ReadAllText("$($_.FullName)/model.gguf") -ceq 'partial'
        }).Count -eq 1
        if($r.trials.repair.exit -eq 0){
            Run-Step 'offlineInference' $off $true '--test-polish'
            Remove-Item -LiteralPath "$off/$rt","$off/$gg"
            Run-Step 'repeat' $off
        }
    }
    $r.stage='complete'
    $r.complete=$true
} catch {
    $r.errorType=$_.Exception.GetType().Name
    $r.line=$_.InvocationInfo.ScriptLineNumber
} finally {
    Save-Report
    Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue
}
