# Native Microsoft Office only, on the same disposable VM as the dictation tests.
$ErrorActionPreference='Stop'
if($env:RUNNER_ENVIRONMENT -ne 'github-hosted' -or ![Environment]::UserInteractive -or $env:USE_VENDOR -ne '1'){throw 'Prepared hosted desktop required'}
$out=Join-Path $pwd 'observations'
$apps=[ordered]@{}
foreach($label in 'WINWORD','EXCEL'){
    $word=$label -eq 'WINWORD'
    $product=if($word){'Word'}else{'Excel'}
    $entry=[ordered]@{registered=$false;files=@();status='probing'}
    $apps[$product]=$entry
    try{
        $entry.registered=$null -ne [Type]::GetTypeFromProgID("$product.Application")
        $found=@(
            foreach($base in 'HKLM:\SOFTWARE','HKLM:\SOFTWARE\WOW6432Node','HKCU:\Software'){
                $key=Get-Item "$base\Microsoft\Windows\CurrentVersion\App Paths\$label.exe" -ErrorAction SilentlyContinue
                if($key){([string]$key.GetValue('')).Trim('"')}
            }
            foreach($base in $env:ProgramFiles,${env:ProgramFiles(x86)}){
                if(!$base){continue}
                foreach($dir in 'root\Office*','Office*'){
                    (Get-Item "$base\Microsoft Office\$dir\$label.exe" -ErrorAction SilentlyContinue).FullName
                }
            }
            (Get-Command "$label.exe" -CommandType Application -ErrorAction SilentlyContinue).Source
        )
        $entry.files=@($found|Where-Object {$_ -and (Test-Path -LiteralPath $_ -PathType Leaf)}|Sort-Object -Unique)
        if(!$entry.registered -and !$entry.files.Count){$entry.status='not-installed';continue}
        if(!$entry.registered -or !$entry.files.Count){$entry.status='registration-incomplete';continue}
        if(Get-Process -Name $label -ErrorAction SilentlyContinue){throw 'An Office process was already running'}
        $exe=$entry.files[0]
        $sig=Get-AuthenticodeSignature -LiteralPath $exe
        if($sig.Status -ne 'Valid' -or $sig.SignerCertificate.Subject -notlike '*Microsoft Corporation*'){throw 'Unexpected Office signature'}
        $entry.version=(Get-Item $exe).VersionInfo.FileVersion
        $entry.sha256=(Get-FileHash $exe).Hash
        $entry.status='testing'
        $apps|ConvertTo-Json -Depth 6|Set-Content "$out/mso.json" -Encoding UTF8
        & "$PSScriptRoot/mso-run.ps1" -EditorExe $exe -Product $product -Report "$out/$label.json"
        $entry.status='captured'
    }catch{
        $entry.status='incomplete'
        $entry.diagnostic=$_.Exception.Message
    }finally{
        $apps|ConvertTo-Json -Depth 6|Set-Content "$out/mso.json" -Encoding UTF8
    }
}
