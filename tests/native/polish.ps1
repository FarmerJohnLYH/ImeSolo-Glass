$ErrorActionPreference='Stop'
$dir="$pwd\pack\ImeSolo"
$exe="$dir\PolishProbe.exe"
Copy-Item "$dir\ImeSolo.exe" $exe
$start=Get-Date
$result=[ordered]@{pass=$false;sha256=(Get-FileHash $exe).Hash}
try {
  $proc=Start-Process $exe -WorkingDirectory $dir -ArgumentList '--install-polish' -PassThru
  if(!$proc.WaitForExit(240000)){throw 'Model install timeout'}
  $result.install=$proc.ExitCode
  if($proc.ExitCode){ throw "AI installer exit $($proc.ExitCode)" }
  $result.downloadSeconds=((Get-Date)-$start).TotalSeconds
  $result.model=(Get-FileHash "$dir\ai\model.gguf").Hash
  $start=Get-Date
  $p=Start-Process $exe -WorkingDirectory $dir -ArgumentList '--test-polish' -NoNewWindow -PassThru -RedirectStandardOutput "$dir\text.txt"
  if(!$p.WaitForExit(60000)){throw 'Polish timed out'}
  $result.exit=$p.ExitCode
  $result.seconds=((Get-Date)-$start).TotalSeconds
  $result.text=[IO.File]::ReadAllText("$dir\text.txt")
  if($p.ExitCode -ne 0 -or !$result.text.Contains('优化') -or $result.text.Contains('我觉得我觉得')){throw 'Polish output mismatch'}
  $result.pass=$true
} catch {
  $result.error=$_.Exception.Message
}
$result|ConvertTo-Json|Set-Content "$pwd\observations\polish.json" -Encoding utf8
Write-Host 'RESULT AI' ($result|ConvertTo-Json -Compress)
