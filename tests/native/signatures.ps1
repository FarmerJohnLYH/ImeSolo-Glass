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
    'ImeSolo.exe'='d14dcaf7ac2b8e68eb6ace197139e64f4e5d3a0c4641c63794ceab0cba1e282b'
    'Glass.exe'='22c3017e5fa2239ca2a070cd75c3ef4db9dfa38c4a9ad2203a89046120e94dd9'
}
$zip="$root/portable/ImeSolo-1.7.0-Portable-with-AI.zip"
$zipSha='6fdbd31793a950e1026dac28fff216f2462e85fb7733a6368d50e10710c46dd1'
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
    if((Get-FileHash -LiteralPath $zip).Hash -ne $zipSha){throw 'Incorrect ZIP or missing LFS checkout'}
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
    # The verify command looks for the smaller archive first. The executable
    # payload in this fixture is identical, and must be rejected as unsigned.
    $copy=Join-Path $probe 'ImeSolo-1.7.0-Portable.zip'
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
        $stream=$z.GetEntry('ImeSolo/ai/model.gguf').Open()
        try{$r.model=(Get-FileHash -InputStream $stream -Algorithm SHA256).Hash}finally{$stream.Dispose()}
        if($r.model -ne 'f02d9c62d249bad358d491ec0864509c7dfe5b370c216f18951282e80a3dfc43'){throw 'Model differs'}
    }finally{$z.Dispose()}
    $r.stage='complete';$r.pass=$true
}finally{
    $r|ConvertTo-Json -Depth 5|Set-Content "$root/observations/signatures.json" -Encoding UTF8
    Remove-Item -LiteralPath $probe -Recurse -Force
}
