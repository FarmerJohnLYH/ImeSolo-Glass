$ErrorActionPreference='Stop'
$obs="$pwd\observations"
$dir="$pwd\pack\ImeSolo"
$exe="$dir\ImeSolo.exe"
$result=[ordered]@{version=(Get-Item $exe).VersionInfo.FileVersion;sha=(Get-FileHash $exe).Hash}
function Legacy($how){
 $p=Start-Process -FilePath $exe -WorkingDirectory $dir -ArgumentList '--install-polish' -PassThru
 if(!$p.WaitForExit(270000)){throw 'Timed out'}
 $result[$how]=$p.ExitCode
}
function Save-State {$result|ConvertTo-Json -Depth 5 |Set-Content "$obs\ai-baseline.json" -Encoding utf8}
try {
 if($result.sha -ne '34f85927b79b1ebe290a9a6d3213422a368f89f94505da9c54dbdfaf7f5eead2'){throw 'baseline hash'}
 $saved=$env:PSExecutionPolicyPreference
 try {
   $env:PSExecutionPolicyPreference='Restricted'
   $result.policy=(& powershell.exe -NoProfile -NonInteractive -Command 'Get-ExecutionPolicy' |Out-String).Trim()
   Legacy 'restricted'
 } finally { $env:PSExecutionPolicyPreference=$saved }
 Save-State
 $result.defaultPolicy=(& powershell.exe -NoProfile -NonInteractive -Command 'Get-ExecutionPolicy' |Out-String).Trim()
 if (!(Test-Path "$dir\ai\model.gguf")){Legacy 'defaultExit'}
 Save-State
 $model='qwen3-0.6b-polish-v8b-q8_0.gguf'
 $llama='llama-b9000-bin-win-cpu-x64.zip'
 $root="$pwd\asset-cache"
 $null=New-Item -ItemType Directory -Path $root -Force
 if(Test-Path "$dir\ai\model.gguf"){Copy-Item "$dir\ai\model.gguf" "$root\$model" -Force}
 $sources=@(
   @($llama,'https://github.com/ggml-org/llama.cpp/releases/download/b9000/llama-b9000-bin-win-cpu-x64.zip','8294e287933d3212aa93a32e1ceb800722bede14d9692d405679d4ba77cf05db'),
   @($model,('https://huggingface.co/liangyue36/qwen3-0.6b-dictation-polish-GGUF/resolve/1adad3606e0f447ed0fd4a1c665353edca34c372/'+$model),'f02d9c62d249bad358d491ec0864509c7dfe5b370c216f18951282e80a3dfc43'))
 foreach($asset in $sources){
   $file="$root\$($asset[0])"
   if(!(Test-Path $file)){
     $status=& curl.exe --proto '=https' --proto-redir '=https' -Lsf --connect-timeout 25 --max-time 360 --retry 2 -w '%{http_code}' -o $file $asset[1]
     $result[$asset[0]+'Http']="$status";$result[$asset[0]+'Curl']=$LASTEXITCODE
   }
   if(Test-Path $file){
     $h=(Get-FileHash $file).Hash;$result[$asset[0]]=$h
     if($h -ne $asset[2]){Remove-Item $file -Force}
   }
   Save-State
 }
 if(Test-Path "$dir\ai\model.gguf"){
   $p=Start-Process -FilePath $exe -WorkingDirectory $dir -ArgumentList '--test-polish' -PassThru -RedirectStandardOutput "$obs\before-output.txt"
   if($p.WaitForExit(90000)){$result.infer=$p.ExitCode}
 }
} finally {Save-State}
