# Run on a clean hosted Windows SDK image. No changes to trust stores, policies,
# executable code, or the installed SDK. Tests never sign or launch the application.
#Requires -Version 5.1
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
$root=(Resolve-Path "$PSScriptRoot/../..").ProviderPath
. "$root/tools/PortableSignatures.ps1"
$tool=Find-SdkTool
$run="$root/tools/Sign-Portable.ps1"
$names=@('ImeSolo.exe','Glass.exe')
$expected=@{
    'ImeSolo.exe'='3af960f7d0f6b36e7691e865346c4fb402613e461c29feb42f973665ffb42920'
    'Glass.exe'='29d477ebcd0fbaec55d133219eacfa5428f4b8939dbf68354ab22bb50d9e961f'
}
$zip="$root/portable/ImeSolo-1.8.0-Portable.zip"
$zipSha='f2046f7aba8691175123fdbef0dd2cefe2800baf9843773584a57c5778ee7fb6'
$probe=Join-Path ([IO.Path]::GetTempPath()) ('ImeSolo QA '+[guid]::NewGuid().ToString('N'))
$null=[IO.Directory]::CreateDirectory($probe)
$null=[IO.Directory]::CreateDirectory("$root/observations")
$r=[ordered]@{pass=$false;stage='input';results=[ordered]@{}}
function Require-Rejection([scriptblock]$action,[string]$expectedMessage){
    try { & $action }catch{
        if($_.Exception.Message -notlike $expectedMessage){throw}
        return
    }
    throw "Did not reject $expectedMessage"
}
try{
    if((Get-FileHash -LiteralPath $zip).Hash -ne $zipSha){throw 'Incorrect ZIP'}
    $r.archive=$zipSha
    Read-Binaries $zip $probe
    foreach($name in $names){
        $file=Join-Path $probe $name
        $hash=(Get-FileHash -LiteralPath $file).Hash
        $status=(Get-AuthenticodeSignature -LiteralPath $file).Status.ToString()
        $r.results[$name]=@{sha256=$hash;status=$status}
        if($hash -ne $expected[$name] -or $status -ne 'NotSigned'){throw 'Unrecognized baseline'}
    }
    $r.stage='verify'
    $Thumbprint='0'*40
    $copy=Join-Path $probe 'ImeSolo-1.8.0-Portable.zip'
    Copy-Item -LiteralPath $zip -Destination $copy
    Require-Rejection { & $run -VerifyOnly -OutputDir $probe -Thumbprint $Thumbprint } 'Authenticode NotSigned on ImeSolo.exe'
    $r.unsignedRejected=$true
    $r.stage='missing certificate'
    Require-Rejection { & $run -TimestampUrl 'https://example.invalid/time' -OutputDir "$probe/none" -Thumbprint $Thumbprint } 'No usable trusted code-signing identity*'
    if(Test-Path -LiteralPath "$probe/none"){throw 'Unverified release was left behind'}
    $r.noSignerNoOutput=$true
    $r.stage='reference'
    # Known-good Microsoft SDK file, under its actual name. Do not publish it.
    Require-Rejection {Confirm-Exe $tool} 'Unexpected publisher certificate'
    $r.wrongPublisherRejected=$true
    $Thumbprint=(Get-AuthenticodeSignature -LiteralPath $tool).SignerCertificate.Thumbprint
    Confirm-Exe $tool
    $r.sdkSignatureAccepted=$true
    $r.stage='repacking'
    Update-Archive $copy $probe
    Read-Binaries $copy $probe
    foreach($name in $names){
        if((Get-FileHash -LiteralPath "$probe/$name").Hash -ne $expected[$name]){throw 'Repacking changed data'}
    }
    $z=[IO.Compression.ZipFile]::OpenRead($copy)
    try{
        if (@($z.Entries | Where-Object {$_.FullName -like 'ImeSolo/runtime/*'}).Count -ne 15) {throw 'Missing runtime'}
        if ($z.Entries.Count -ne 19) {throw 'Unexpected payload'}
    }finally{$z.Dispose()}
    $r.stage='complete';$r.pass=$true
}finally{
    $r|ConvertTo-Json -Depth 5|Set-Content "$root/observations/signatures.json" -Encoding UTF8
    Remove-Item -LiteralPath $probe -Recurse -Force
}
