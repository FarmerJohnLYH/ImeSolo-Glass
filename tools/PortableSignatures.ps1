# Internal helpers for the release command and Windows regression tests.
function Find-SdkTool {
    $kit=Join-Path ${env:ProgramFiles(x86)} 'Windows Kits\10\bin'
    $dirs=Get-ChildItem -LiteralPath $kit -Directory | Where-Object { $_.Name -match '^10\.\d+\.\d+\.\d+$' } |
        Sort-Object { [version]$_.Name } -Descending
    foreach($d in $dirs){
        $file=Join-Path $d.FullName 'x64\signtool.exe'
        if(!(Test-Path -LiteralPath $file -PathType Leaf)){continue}
        $s=Get-AuthenticodeSignature -LiteralPath $file
        if($s.Status -eq 'Valid' -and $s.SignerCertificate.Subject -match 'O=Microsoft Corporation(,|$)'){return $file}
    }
    throw 'Install the Microsoft Windows SDK signing tools on the signing computer.'
}
function Confirm-Exe([string]$file) {
    $s=Get-AuthenticodeSignature -LiteralPath $file
    if($s.Status -ne 'Valid'){throw "Authenticode $($s.Status) on $([IO.Path]::GetFileName($file))"}
    if($s.SignerCertificate.Thumbprint -ne $Thumbprint){throw 'Unexpected publisher certificate'}
    if(!$s.TimeStamperCertificate){throw 'No trusted timestamp'}
    # Check the embedded signature, not a possible catalog entry. Warnings fail too.
    & $tool verify /pa /all /tw /q $file
    if($LASTEXITCODE -ne 0){throw 'Embedded signature or timestamp rejected by Windows SDK'}
}
function Read-Binaries([string]$archive,[string]$into) {
    $z=[IO.Compression.ZipFile]::OpenRead($archive)
    try {
        foreach($n in $names){
            $entries=@($z.Entries|Where-Object {($_.FullName -replace '\\','/') -eq "ImeSolo/$n"})
            if($entries.Count -ne 1 -or $entries[0].FullName -cne "ImeSolo/$n" -or $entries[0].Length -gt 8388608){
                throw "Unexpected archive layout for $n"
            }
            [IO.Compression.ZipFileExtensions]::ExtractToFile($entries[0],(Join-Path $into $n),$true)
        }
    } finally {$z.Dispose()}
}
function Confirm-Set([string]$folder,[string]$scratch) {
    $hashes=@{}
    foreach($zip in $archives) {
        Read-Binaries (Join-Path $folder $zip) $scratch
        foreach($n in $names){
            $file=Join-Path $scratch $n
            Confirm-Exe $file
            $hash=(Get-FileHash -LiteralPath $file).Hash
            if($hashes.ContainsKey($n) -and $hashes[$n] -ne $hash){throw "Archives differ on $n"}
            $hashes[$n]=$hash
        }
    }
    $asset=Join-Path $folder $update
    if((Get-FileHash -LiteralPath $asset).Hash -ne $hashes['ImeSolo.exe']){throw 'Updater binary differs'}
}
function Update-Archive([string]$archive,[string]$signed) {
    $z=[IO.Compression.ZipFile]::Open($archive,[IO.Compression.ZipArchiveMode]::Update)
    try {
        foreach($n in $names){
            $z.GetEntry("ImeSolo/$n").Delete()
            $null=[IO.Compression.ZipFileExtensions]::CreateEntryFromFile($z,(Join-Path $signed $n),"ImeSolo/$n")
        }
    } finally {$z.Dispose()}
}
