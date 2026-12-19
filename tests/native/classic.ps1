# Invoke after VB-CABLE, vendor.ps1, staged pack and the AISHELL2 fixture.
# No installers, shell registration or developer profiles. x64 editor binaries.
param([string[]]$Targets=@('SciTE','Notepad4','Notepad3','Notepad2','AkelPad','WordPad'))
$ErrorActionPreference='Stop'
if($env:RUNNER_ENVIRONMENT -ne 'github-hosted' -or ![Environment]::UserInteractive){throw 'Interactive GitHub-hosted Windows test VM required'}
if($env:USE_VENDOR -ne '1' -or $env:CHECK_ORB -ne '1' -or !('VendorProbe' -as [type])){throw 'Run installed-IME setup before classic.ps1'}
if((Get-FileHash -LiteralPath "$pwd\speech.wav").Hash -ne 'aacdc76fc8b37bc2bdd1c05a4bfd42a5ac3333a53c06088abe9814fb1e5e0912'){throw 'Unexpected Mandarin fixture'}
$bundle=[ordered]@{
    SciTE=@('https://www.scintilla.org/wscite570.zip',
        '2a3913b267d1b243715751fa25231bf0dc0cee023823d12311358e08349133f9','wscite\SciTE.exe')
    Notepad4=@('https://github.com/zufuliu/notepad4/releases/download/v26.12r6496/Notepad4_en_x64_v26.12r6496.zip',
        '05985dc64976094218c95cfe34f416e9024e998a7e2fbb069204ac75f46d11a7','Notepad4.exe')
    Notepad3=@('https://github.com/rizonesoft/Notepad3/releases/download/RELEASE_7.26.602.1/Notepad3_7.26.602.1_x64_Portable.zip',
        '4f8d02c5c1d5943cd0495c4322ee2e3d07c4734f15d29e2e24ae6f5fcbc1a9eb','Notepad3.exe')
    Notepad2=@('https://www.flos-freeware.ch/zip/notepad2_4.2.25_x64.zip',
        '37a62f7e891335a1e671f444cefe761fcd814a2fa1a3141fe2501d8433d8920b','Notepad2.exe')
    AkelPad=@('https://downloads.sourceforge.net/project/akelpad/AkelPad%204/4.9.9/x64/AkelPad-4.9.9-x64-bin-eng.zip',
        '35a04dc924514b2cb5cf0263ad6d75273397d4a0a8257a1f0af9529c2035aec6','AkelPad.exe')
}
# On hosted Windows TEMP can use the short RUNNER~1 alias. Keep both the
# executable and its disposable document under the runner's dedicated folder.
$stage=Join-Path $env:RUNNER_TEMP ('classic-probes-'+[guid]::NewGuid().ToString('N'))
$null=New-Item -ItemType Directory -Path $stage
$null=New-Item -ItemType Directory -Path "$pwd\observations" -Force
try {
    foreach($name in $Targets){
        if($name -ne 'WordPad' -and !$bundle.Contains($name)){throw 'Unknown editor'}
        $report="$pwd\observations\$name.json"
        try {
            if($name -eq 'WordPad'){
                $exe="$env:ProgramFiles\Windows NT\Accessories\wordpad.exe"
                if(!(Test-Path -LiteralPath $exe)){throw 'WordPad is not present in this Windows image'}
                $sig=Get-AuthenticodeSignature -LiteralPath $exe
                if($sig.Status -ne 'Valid' -or $sig.SignerCertificate.Subject -notmatch 'O=Microsoft Corporation'){throw 'Microsoft signature required'}
                Write-Host "CLASSIC WordPad verified $($sig.SignerCertificate.Subject)"
            } else {
                $url,$digest,$relative=$bundle[$name]
                $archive=Join-Path $stage "$name.zip"
                curl.exe -fsSL --proto '=https' --proto-redir '=https' --retry 1 --connect-timeout 10 --max-time 30 -o $archive $url
                if($LASTEXITCODE){throw "Download failed for $name"}
                if((Get-FileHash -LiteralPath $archive).Hash -ne $digest){throw "Unexpected $name archive SHA-256"}
                Write-Host "CLASSIC $name verified sha256=$digest source=$url"
                Expand-Archive -LiteralPath $archive -DestinationPath "$stage\$name"
                $exe=Join-Path "$stage\$name" $relative
            }
            & "$PSScriptRoot/classic-run.ps1" -EditorExe $exe -PortableDir "$pwd\pack\ImeSolo" -Wav "$pwd\speech.wav" -Expected '立法机关采纳了第二种意见。' -Report $report
            Write-Host "RESULT $name PASS"
        } catch {
            Write-Warning "RESULT $name FAIL $($_.Exception.Message) $($_.ScriptStackTrace)"
            if(!(Test-Path -LiteralPath $report)){
                [ordered]@{pass=$false;stage='setup';name=$name;error=$_.Exception.Message} | ConvertTo-Json | Set-Content -LiteralPath $report -Encoding UTF8
            }
        }
    }
} finally {
    Remove-Item -LiteralPath $stage -Force -Recurse -ErrorAction SilentlyContinue
}
