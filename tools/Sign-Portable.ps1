# Developer-only release step. Never distributed as a launcher.
#Requires -Version 5.1
[CmdletBinding(DefaultParameterSetName='Sign')]
param(
    [Parameter(Mandatory)][ValidatePattern('^[0-9a-fA-F]{40}$')][string]$Thumbprint,
    [Parameter(Mandatory,ParameterSetName='Sign')][uri]$TimestampUrl,
    [Parameter(Mandatory,ParameterSetName='Verify')][switch]$VerifyOnly,
    [string]$PortableDir=(Join-Path $PSScriptRoot '../portable'),
    [ValidatePattern('^\d+\.\d+\.\d+$')][string]$Version='1.7.0',
    [string]$OutputDir=(Join-Path $PSScriptRoot '../build/signed')
)
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
Add-Type -AssemblyName System.IO.Compression.FileSystem
$names=@('ImeSolo.exe','Glass.exe')
$update='ImeSolo-3.0.1756.exe'
$archives=@("ImeSolo-$Version-Portable.zip","ImeSolo-$Version-Portable-with-AI.zip")
$base=(Resolve-Path -LiteralPath $PortableDir).ProviderPath
$final=$ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($OutputDir)

. (Join-Path $PSScriptRoot 'PortableSignatures.ps1')
$tool=Find-SdkTool
$work=Join-Path ([IO.Path]::GetDirectoryName($final.TrimEnd('\','/'))) ('.sign-'+[guid]::NewGuid().ToString('N'))
$null=[IO.Directory]::CreateDirectory($work)
try {
    if($VerifyOnly){
        Confirm-Set $final $work
        Write-Output 'Both portable archives and updater have matching timestamped signatures.'
        return
    }
    if(!$TimestampUrl.IsAbsoluteUri -or $TimestampUrl.Scheme -ne 'https' -or $TimestampUrl.UserInfo){throw 'Use an HTTPS RFC 3161 timestamp URL'}
    if(Test-Path -LiteralPath $final){throw 'Choose a new output directory. Existing releases are never replaced.'}
    $cert=Get-ChildItem -Path Cert:\CurrentUser\My -CodeSigningCert |
        Where-Object { $_.Thumbprint -eq $Thumbprint } | Select-Object -First 1
    if(!$cert -or !$cert.HasPrivateKey -or $cert.Subject -eq $cert.Issuer -or
       $cert.NotAfter -le (Get-Date) -or $cert.NotBefore -gt (Get-Date) -or
       !$cert.Verify()){throw 'No usable trusted code-signing identity in CurrentUser\My'}
    $staged=Join-Path $work 'release'
    $signed=Join-Path $work 'bin'
    $null=[IO.Directory]::CreateDirectory($staged)
    $null=[IO.Directory]::CreateDirectory($signed)
    $manifest=Get-Content -LiteralPath (Join-Path $base 'SHA256SUMS')
    foreach($zip in $archives){
        $dest=Join-Path $staged $zip
        Copy-Item -LiteralPath (Join-Path $base $zip) -Destination $dest
        $hash=(Get-FileHash -LiteralPath $dest).Hash
        if("$hash  $zip" -notin $manifest){throw "Unapproved input archive $zip"}
        Read-Binaries $dest $work
        foreach($n in $names){
            $file=Join-Path $work $n
            $prior=Join-Path $signed $n
            if(Test-Path -LiteralPath $prior){
                if((Get-FileHash -LiteralPath $file).Hash -ne (Get-FileHash -LiteralPath $prior).Hash){throw "Unsigned packages differ on $n"}
            } else { Copy-Item -LiteralPath $file -Destination $prior }
        }
    }
    foreach($n in $names){
        $file=Join-Path $signed $n
        if((Get-AuthenticodeSignature -LiteralPath $file).Status -ne 'NotSigned'){throw "Expected unsigned input $n"}
        & $tool sign /s My /sha1 $Thumbprint /fd SHA256 /tr $TimestampUrl.AbsoluteUri /td SHA256 $file
        if($LASTEXITCODE -ne 0){throw "Signing failed for $n"}
        Confirm-Exe $file
    }
    foreach($zip in $archives){Update-Archive (Join-Path $staged $zip) $signed}
    Copy-Item -LiteralPath (Join-Path $signed 'ImeSolo.exe') -Destination (Join-Path $staged $update)
    Confirm-Set $staged $work
    $lines=foreach($n in ($archives+@($update))){
        (Get-FileHash -LiteralPath (Join-Path $staged $n)).Hash.ToLowerInvariant()+"  $n"
    }
    [IO.File]::WriteAllLines((Join-Path $staged 'SHA256SUMS'),[string[]]$lines,[Text.Encoding]::ASCII)
    [IO.Directory]::Move($staged,$final)
    Write-Output "Verified release staged in $final"
} finally {
    if(Test-Path -LiteralPath $work){Remove-Item -LiteralPath $work -Recurse -Force}
}
