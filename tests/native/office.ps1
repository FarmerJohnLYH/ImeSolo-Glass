# Run only on the fresh disposable desktop already staged with VB-CABLE, iFly,
# speech.wav and pack/ImeSolo. The MSI is expanded to a private directory.
$ErrorActionPreference='Stop'
if($env:RUNNER_ENVIRONMENT -ne 'github-hosted' -or ![Environment]::UserInteractive){throw 'Isolated desktop required'}
if($env:CHECK_ORB -ne '1' -or $env:USE_VENDOR -ne '1' -or !('VendorProbe' -as [type])){throw 'Installed iFly context required'}
if((Get-FileHash -LiteralPath "$pwd\speech.wav").Hash -ne 'aacdc76fc8b37bc2bdd1c05a4bfd42a5ac3333a53c06088abe9814fb1e5e0912'){throw 'Unexpected Mandarin fixture'}
$stage=Join-Path $env:TEMP ('writer-'+[guid]::NewGuid().ToString('N'))
$null=New-Item -ItemType Directory -Path $stage
$null=New-Item -ItemType Directory -Path "$pwd\observations" -Force
$report="$pwd\observations\Writer.json"
try {
    if(Get-Process 'soffice.bin','soffice' -ErrorAction SilentlyContinue){throw 'Existing office session'}
    $exe="$env:ProgramFiles\LibreOffice\program\soffice.exe"
    if(Test-Path -LiteralPath $exe){
        $signature=Get-AuthenticodeSignature -LiteralPath $exe
        if($signature.Status -ne 'Valid' -or $signature.SignerCertificate.Subject -notmatch 'Document Foundation'){
            throw 'Installed Writer signature not verified'
        }
        Write-Host "OFFICE installed $($signature.SignerCertificate.Subject)"
    } else {
        # Pinned to The Document Foundation's published .msi.sha256
        $path='libreoffice/stable/26.8.3/win/x86_64/LibreOffice_26.8.3_Win_x86-64.msi'
        $sha='0e6918c273eabbdbbd800ee0dacbbf130a14c13c2e4cec861b06dd59e015bf94'
        $msi="$stage\writer.msi"
        foreach($base in 'https://download.documentfoundation.org','https://ftp.osuosl.org/pub/tdf'){
            curl.exe -fsSL --proto '=https' --proto-redir '=https' --connect-timeout 10 --max-time 110 -o $msi "$base/$path"
            if(!$LASTEXITCODE){break}
        }
        if($LASTEXITCODE -or (Get-FileHash -LiteralPath $msi).Hash -ne $sha){throw 'Writer MSI transfer or digest mismatch'}
        Write-Host "OFFICE verified $base/$path SHA256 $sha"
        $p=Start-Process "$env:SystemRoot\System32\msiexec.exe" -ArgumentList "/a `"$msi`" /qn /norestart TARGETDIR=`"$stage\unpacked`"" -PassThru
        if(!$p.WaitForExit(150000) -or $p.ExitCode){throw "Writer administrative extraction failed $($p.ExitCode)"}
        $exe=(Get-ChildItem -LiteralPath "$stage\unpacked" -Filter soffice.exe -File -Recurse | Select-Object -First 1).FullName
        if(!$exe){throw 'Writer absent from administrative image'}
    }
    & "$PSScriptRoot/office-run.ps1" -EditorExe $exe -PortableDir "$pwd\pack\ImeSolo" -Wav "$pwd\speech.wav" -Expected '立法机关采纳了第二种意见。' -Report $report
    Write-Host 'RESULT Writer PASS'
} catch {
    Write-Warning "RESULT Writer FAIL $($_.Exception.Message) $($_.ScriptStackTrace)"
    if(!(Test-Path -LiteralPath $report)){
        [ordered]@{pass=$false;stage='setup';name='Writer';error=$_.Exception.Message} | ConvertTo-Json | Set-Content -LiteralPath $report -Encoding UTF8
    }
} finally {
    Remove-Item -LiteralPath $stage -Force -Recurse -ErrorAction SilentlyContinue
}
