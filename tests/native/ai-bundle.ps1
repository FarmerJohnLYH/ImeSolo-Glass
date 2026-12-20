# Validate the binary fetched from Git LFS, not the build directory.
$ErrorActionPreference='Stop'
if ($env:RUNNER_ENVIRONMENT -ne 'github-hosted' -or !$env:RUNNER_TEMP -or $env:RUNNER_OS -ne 'Windows') { throw 'Disposable Windows only' }
$zip='portable/ImeSolo-1.7.0-Portable-with-AI.zip'
$expected='6fdbd31793a950e1026dac28fff216f2462e85fb7733a6368d50e10710c46dd1'
$folder=Join-Path $env:RUNNER_TEMP ('整包 测试 '+[guid]::NewGuid().ToString('N'))
$record=[ordered]@{pass=$false;archive=(Get-FileHash $zip).Hash}
$null=New-Item -ItemType Directory -Force observations
try {
  if($record.archive -ne $expected){throw 'Incorrect LFS object'}
  Expand-Archive $zip $folder
  $dir="$folder/ImeSolo"
  $exe="$dir/ImeSolo.exe"
  $record.build=(Get-FileHash $exe).Hash
  $record.model=(Get-FileHash "$dir/ai/model.gguf").Hash
  if ($record.build -ne 'd14dcaf7ac2b8e68eb6ace197139e64f4e5d3a0c4641c63794ceab0cba1e282b' -or
      $record.model -ne 'f02d9c62d249bad358d491ec0864509c7dfe5b370c216f18951282e80a3dfc43') {throw 'Asset mismatch'}
  if(Test-Path "$dir/ImeSolo.ini"){throw 'Personal configuration in archive'}
  [IO.File]::WriteAllText("$dir/ImeSolo.ini","[Keys]`r`nShortcut=369`r`n[Features]`r`nPolish=0`r`n")
  $ini=(Get-FileHash "$dir/ImeSolo.ini").Hash
  foreach($mode in 'install-polish','test-polish'){
    $info=[Diagnostics.ProcessStartInfo]::new()
    $info.FileName=$exe
    $info.WorkingDirectory=$dir
    $info.UseShellExecute=$false
    $info.RedirectStandardOutput=$true
    $info.StandardOutputEncoding=[Text.Encoding]::UTF8
    $info.ArgumentList.Add("--$mode")
    $info.Environment['PSExecutionPolicyPreference']='Restricted'
    foreach($name in 'HTTP_PROXY','HTTPS_PROXY','ALL_PROXY'){$info.Environment[$name]='http://127.0.0.1:1'}
    $null=$info.Environment.Remove('NO_PROXY')
    $timer=[Diagnostics.Stopwatch]::StartNew()
    $p=[Diagnostics.Process]::Start($info)
    $stdout=$p.StandardOutput.ReadToEndAsync()
    if(!$p.WaitForExit(90000)){$p.Kill($true);throw 'Timeout'}
    $record[$mode]=[ordered]@{exit=$p.ExitCode;ms=$timer.ElapsedMilliseconds}
    if($p.ExitCode -ne 0){throw 'Package check failed'}
    if($mode -eq 'test-polish'){
        $record.text=$stdout.GetAwaiter().GetResult().Trim()
        if($record.text -notmatch '问题.*优化' -or $record.text -match '我觉得我觉得'){throw 'Unexpected Chinese result'}
    }
  }
  $log=[IO.File]::ReadAllText("$dir/ImeSolo-AI.log")
  $record.localReuse=($log -match 'ready=existing' -and $log -match 'exit=0' -and $log -notmatch 'curl=|source=online')
  $record.iniUnchanged=(Get-FileHash "$dir/ImeSolo.ini").Hash -eq $ini
  if(!$record.localReuse -or !$record.iniUnchanged){throw 'Already bundled model was not reused or INI changed'}
  $record.pass=$true
} finally {
  $record|ConvertTo-Json -Depth 4|Set-Content 'observations/ai-bundle.json' -Encoding UTF8
  if(Test-Path $folder){Remove-Item -LiteralPath $folder -Recurse -Force}
}
