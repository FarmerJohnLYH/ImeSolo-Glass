# Windows PowerShell 5.1. Invoke with -NoProfile -NonInteractive -File.
# Exit codes: 0 ready, 10 architecture, 11 storage, 12 network, 13 integrity, 14 collision.
param([Parameter(Mandatory=$true)][string]$Destination)
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
$arch = $env:PROCESSOR_ARCHITEW6432
if (!$arch) { $arch = $env:PROCESSOR_ARCHITECTURE }
if ($arch -ne 'AMD64' -or ![Environment]::Is64BitOperatingSystem) { exit 10 }

$modelUrl = 'https://huggingface.co/liangyue36/qwen3-0.6b-dictation-polish-GGUF/resolve/1adad3606e0f447ed0fd4a1c665353edca34c372/qwen3-0.6b-polish-v8b-q8_0.gguf'
$modelHash = 'f02d9c62d249bad358d491ec0864509c7dfe5b370c216f18951282e80a3dfc43'
$runtimeUrl = 'https://github.com/ggml-org/llama.cpp/releases/download/b9000/llama-b9000-bin-win-cpu-x64.zip'
$runtimeHash = '8294e287933d3212aa93a32e1ceb800722bede14d9692d405679d4ba77cf05db'
$script:rc = 11
$work = $null
$client = $null

function Get-VerifiedAsset([string]$url,[string]$target,[long]$size,[string]$hash) {
    $response = $inputStream = $outputStream = $null
    try {
        $script:rc = 12
        $response = $client.GetAsync($url, [Net.Http.HttpCompletionOption]::ResponseHeadersRead).GetAwaiter().GetResult()
        [void]$response.EnsureSuccessStatusCode()
        if ($response.RequestMessage.RequestUri.Scheme -ne 'https') { throw 'HTTPS required' }
        $inputStream = $response.Content.ReadAsStreamAsync().GetAwaiter().GetResult()
        if ($inputStream.CanTimeout) { $inputStream.ReadTimeout = 90000 }
        $script:rc = 11
        $outputStream = [IO.File]::Open($target, [IO.FileMode]::CreateNew, [IO.FileAccess]::Write, [IO.FileShare]::None)
        $buffer = New-Object byte[] 262144
        while ($true) {
            $script:rc = 12
            $n = $inputStream.Read($buffer,0,$buffer.Length)
            if ($n -eq 0) { break }
            if ($outputStream.Position + $n -gt $size) { $script:rc = 13; throw 'Oversize' }
            $script:rc = 11
            $outputStream.Write($buffer,0,$n)
        }
        if ($outputStream.Position -ne $size) { throw 'Incomplete transfer' }
        $script:rc = 11
        $outputStream.Flush($true)
    } finally {
        if ($outputStream) { $outputStream.Dispose() }
        if ($inputStream) { $inputStream.Dispose() }
        if ($response) { $response.Dispose() }
    }
    $script:rc = 13
    $sha = [Security.Cryptography.SHA256]::Create()
    $stream = [IO.File]::OpenRead($target)
    try { $actual = [BitConverter]::ToString($sha.ComputeHash($stream)).Replace('-','') }
    finally { $stream.Dispose(); $sha.Dispose() }
    $script:rc = 11
    if ($actual -ne $hash) { $script:rc = 13; throw 'Integrity check failed' }
}

try {
    Add-Type -AssemblyName System.Net.Http
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    $client = New-Object Net.Http.HttpClient
    $client.Timeout = [TimeSpan]::FromMinutes(3)
    $client.DefaultRequestHeaders.UserAgent.ParseAdd('ImeSolo-AI/1.0')
    $dir = [IO.Path]::GetFullPath($Destination).TrimEnd('\')
    $parent = [IO.Path]::GetDirectoryName($dir)
    if (!$parent -or ![IO.Directory]::Exists($parent)) { throw 'Missing parent' }
    if ([IO.Directory]::Exists($dir)) {
        $attr = [IO.File]::GetAttributes($dir)
        if (($attr -band [IO.FileAttributes]::ReparsePoint) -or [IO.Directory]::GetFileSystemEntries($dir).Length) {
            $script:rc = 14
            throw 'Preserving existing directory'
        }
    }
    $root = [IO.Path]::GetPathRoot($dir)
    if ($root -match '^[a-zA-Z]:\\$') {
        $drive = New-Object System.IO.DriveInfo($root)
        if ($drive.AvailableFreeSpace -lt 700MB) { throw 'Insufficient storage' }
    }
    $work = [IO.Path]::Combine($parent, ('.imesolo-' + [guid]::NewGuid().ToString('N')))
    $staged = [IO.Path]::Combine($work,'ai')
    [void][IO.Directory]::CreateDirectory($staged)
    $zip = [IO.Path]::Combine($work,'runtime.zip')
    [IO.File]::Copy([IO.Path]::Combine($PSScriptRoot,'AI-NOTICES.txt'), [IO.Path]::Combine($staged,'AI-NOTICES.txt'))
    Get-VerifiedAsset $runtimeUrl $zip 15918662 $runtimeHash
    $archive = [IO.Compression.ZipFile]::OpenRead($zip)
    try {
        foreach ($entry in $archive.Entries) {
            if ($entry.FullName -notmatch '^(llama-completion\.exe|(ggml|ggml-base|ggml-cpu-[a-zA-Z0-9]+|llama|llama-common|libomp140\.x86_64)\.dll)$') { continue }
            [IO.Compression.ZipFileExtensions]::ExtractToFile($entry, [IO.Path]::Combine($staged,$entry.FullName))
        }
    } finally { $archive.Dispose() }
    foreach ($file in 'llama-completion.exe','llama.dll','llama-common.dll','ggml.dll','ggml-base.dll','ggml-cpu-x64.dll','libomp140.x86_64.dll') {
        if (![IO.File]::Exists([IO.Path]::Combine($staged,$file))) { $script:rc = 13; throw 'Missing component' }
    }
    Get-VerifiedAsset $modelUrl ([IO.Path]::Combine($staged,'model.gguf')) 639446880 $modelHash
    # The staging tree and target are on one volume. An unexpected destination
    # is never replaced, merged with or recursively deleted.
    if ([IO.Directory]::Exists($dir)) {
        $script:rc = 14
        [IO.Directory]::Delete($dir,$false)
    }
    $script:rc = 11
    [IO.Directory]::Move($staged,$dir)
    $script:rc = 0
} catch {
    # Return only a stable status, never print signed redirect URLs.
} finally {
    if ($client) { $client.Dispose() }
    if ($work) {
        try { [IO.Directory]::Delete($work,$true) } catch {}
    }
}
exit $script:rc
