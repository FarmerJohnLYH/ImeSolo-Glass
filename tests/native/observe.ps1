$ErrorActionPreference='Stop'
if($env:RUNNER_ENVIRONMENT -ne 'github-hosted'){throw 'Isolated hosted desktop required'}
$null=mkdir observations
Write-Host "DIAG Session=$((Get-Process -Id $PID).SessionId) interactive=$([Environment]::UserInteractive)"
& "$PSScriptRoot/setup-cable.ps1"
function Fetch($url,$name){
    curl.exe -fsSL --retry 3 --connect-timeout 15 --max-time 100 -o $name $url
    if($LASTEXITCODE){throw "Could not download $name"}
}
Fetch 'https://huggingface.co/spaces/k2-fsa/automatic-speech-recognition/resolve/main/test_wavs/aishell2/ID0012W0162.wav' 'speech.wav'
if((Get-FileHash speech.wav).Hash -ne 'aacdc76fc8b37bc2bdd1c05a4bfd42a5ac3333a53c06088abe9814fb1e5e0912'){throw 'WAV checksum'}
foreach ($name in 'Code','Kiro'){
 try {
    if($name -eq 'Code'){
        $exe="$env:ProgramFiles\Microsoft VS Code\Code.exe"
        if(!(Test-Path $exe)){
            Fetch 'https://update.code.visualstudio.com/latest/win32-x64-archive/stable' 'editor.zip'
            Expand-Archive editor.zip .\editor
            $exe="$pwd\editor\Code.exe"
        }
    } else {
        $meta=Invoke-RestMethod 'https://prod.download.desktop.kiro.dev/stable/metadata-win32-x64-user-stable.json'
        $u=$meta.releases[0].updateTo.url
        if(!$u.StartsWith('https://prod.download.desktop.kiro.dev/')){throw 'Unexpected IDE vendor URL'}
        Fetch $u 'KiroSetup.exe'
        if((Get-AuthenticodeSignature .\KiroSetup.exe).Status -ne 'Valid'){throw 'Unsigned Kiro'}
        $dest=Join-Path $env:RUNNER_TEMP 'Kiro'
        $p=Start-Process .\KiroSetup.exe -ArgumentList "/VERYSILENT /SUPPRESSMSGBOXES /NORESTART /MERGETASKS=!runcode /DIR=`"$dest`"" -PassThru
        if(!$p.WaitForExit(95000)){throw 'Installer timed out'}
        $exe="$dest\Kiro.exe"
    }
    Write-Host "DIAG $exe"
    if((Get-AuthenticodeSignature $exe).Status -ne 'Valid'){throw 'Editor signature'}
    & "$PSScriptRoot/run.ps1" -EditorExe $exe -PortableDir "$pwd\pack\ImeSolo" -Wav "$pwd\speech.wav" -Expected '立法机关采纳了第二种意见。' -Report "$pwd\observations\$name.json"
    Write-Host "RESULT $name PASS"
 } catch {
    Write-Warning "RESULT $name FAIL $($_.Exception.Message) $($_.ScriptStackTrace)"
    if(Test-Path "observations/$name.json"){Get-Content "observations/$name.json"}
 }
}
