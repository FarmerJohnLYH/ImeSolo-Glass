# Run in an otherwise idle, disposable, interactive GitHub-hosted Windows desktop.
# Only synthetic settings and documents in an isolated directory are touched.
$ErrorActionPreference = 'Stop'
if ($env:RUNNER_ENVIRONMENT -ne 'github-hosted' -or ![Environment]::UserInteractive) {
    throw 'Expected an interactive disposable GitHub-hosted runner'
}
$root = (Get-Location).Path
$out = Join-Path $root 'observations'
$null = New-Item -ItemType Directory -Path $out -Force
$tmp = Join-Path $env:RUNNER_TEMP ('ImeSolo-QA-' + [guid]::NewGuid())
$null = New-Item -ItemType Directory -Path $tmp
$result = [ordered]@{ pass=$false; build=''; checks=[ordered]@{} }
function Get-Sum([string]$file) { return (Get-FileHash -LiteralPath $file -Algorithm SHA256).Hash.ToLowerInvariant() }
function Invoke-Probe([string]$name, [scriptblock]$body) {
    $record = [ordered]@{ pass=$false }
    $result.checks[$name] = $record
    try { & $body $record; $record.pass = $true }
    catch { $record.error = $_.Exception.Message; $record.line = $_.InvocationInfo.ScriptLineNumber }
    Write-Host "selfcheck $name pass=$($record.pass) $($record.error)"
}
function Invoke-Child([string]$exe, [string[]]$argv, [string]$name) {
    $si = [Diagnostics.ProcessStartInfo]::new()
    $si.FileName = $exe
    $si.WorkingDirectory = $tmp
    $si.UseShellExecute = $false
    $si.RedirectStandardOutput = $true
    $si.RedirectStandardError = $true
    $si.StandardOutputEncoding = [Text.Encoding]::UTF8
    $si.StandardErrorEncoding = [Text.Encoding]::UTF8
    foreach ($arg in $argv) { $si.ArgumentList.Add($arg) }
    $p = [Diagnostics.Process]::Start($si)
    $o = $p.StandardOutput.ReadToEndAsync()
    $e = $p.StandardError.ReadToEndAsync()
    try {
        $expired = !$p.WaitForExit(65000)
        if ($expired) {
            if (!$p.HasExited) { $p.Kill($true) }
            $null = $p.WaitForExit(5000)
        }
        $text = $o.GetAwaiter().GetResult()
        $errors = $e.GetAwaiter().GetResult()
        [IO.File]::WriteAllText((Join-Path $out "selfcheck-$name.txt"), $text + $errors)
        if ($expired) {
            $tail = ($text + $errors).Trim() -split '[\r\n]+' | Select-Object -Last 4
            throw "$name timeout, last lines: $($tail -join ' / ')"
        }
        return @{ code=$p.ExitCode; stdout=$text; stderr=$errors }
    } finally { $p.Dispose() }
}
try {
    $candidate = Join-Path $root 'build\ImeSolo.exe'
    $result.build = Get-Sum $candidate
    $result.theme = Get-Sum (Join-Path $root 'build\Glass.exe')
    $version = (Get-Item -LiteralPath $candidate).VersionInfo.FileVersion
    $result.version = $version
    Invoke-Probe 'update' {
        param($r)
        if ($version -notmatch '^\d+\.\d+\.\d+$') { throw "Bad version $version" }
        $test = Join-Path $tmp 'UpdateTest.exe'
        $fixture = Join-Path $tmp 'fixture.exe'
        $config = Join-Path $tmp 'ImeSolo.ini'
        Copy-Item (Join-Path $root 'build\UpdateTest.exe') $test
        Copy-Item $candidate $fixture
        $before = Get-Sum $test
        [IO.File]::WriteAllText($config, "[Keys]`r`nShortcut=369`r`n; preserve sentinel 测试`r`n")
        $cfg = Get-Sum $config
        $bytes = (Get-Item $fixture).Length
        $meta = "v$version`n12345`t$bytes`tsha256:$($result.build)`n"
        [IO.File]::WriteAllText((Join-Path $tmp 'fixture.txt'), $meta, [Text.Encoding]::ASCII)
        $run = Invoke-Child $test @() 'update'
        $r.exitCode = $run.code
        $r.noClientEqualDowngrade = $run.stdout.Contains('OK no client, equal, downgrade')
        $r.corruptRejected = $run.stdout.Contains('OK corrupted update refused')
        $r.installed = (Get-Sum $test) -eq $result.build
        $r.previous = (Get-Sum "$test.previous") -eq $before
        $r.config = (Get-Sum $config) -eq $cfg
        $r.noPart = @(Get-ChildItem -LiteralPath $tmp -Filter '*.part.*').Count -eq 0
        if ($run.code -ne 0 -or !$r.noClientEqualDowngrade -or !$r.corruptRejected -or !$r.installed -or !$r.previous -or !$r.config -or !$r.noPart) { throw 'Update integrity check failed' }
    }
    Invoke-Probe 'ui' {
        param($r)
        $ui = Join-Path $tmp 'UI.exe'
        Copy-Item (Join-Path $root 'build\UI.exe') $ui
        $r.testSHA256 = Get-Sum $ui
        $run = Invoke-Child $ui @() 'ui'
        $r.exitCode = $run.code
        $r.passedAssertions = @($run.stdout -split '[\r\n]+' | Where-Object { $_ -like 'OK *' })
        if ($run.code -ne 0 -or $r.passedAssertions.Count -ne 20 -or !$run.stdout.Contains('failures=0')) { throw 'Native UI harness failed' }
    }
    Invoke-Probe 'portable' {
        param($r)
        $dir = Join-Path $tmp '测试 便携版'
        $null = New-Item -ItemType Directory -Path $dir
        $app = Join-Path $dir 'ImeSolo.exe'
        Copy-Item $candidate $app
        Copy-Item (Join-Path $root 'pack\ImeSolo\runtime') $dir -Recurse
        $runtime = Join-Path $dir 'runtime'
        $r.runtimeHashes = [ordered]@{}
        foreach ($file in (Get-ChildItem $runtime -File -Recurse | Sort-Object FullName)) {
            $path = [IO.Path]::GetRelativePath($runtime,$file.FullName).Replace('\','/')
            $r.runtimeHashes[$path] = Get-Sum $file.FullName
        }
        if ($r.runtimeHashes.Count -ne 15) { throw 'Wrong number of runtime files' }
        foreach ($option in '--install-polish','--test-polish') {
            $retired = Invoke-Child $app @($option) $option.Substring(2)
            if ($retired.code -ne 2 -or $retired.stdout.Trim() -or (Test-Path "$dir/ai") -or (Test-Path "$dir/ImeSolo-AI.log")) {
                throw "Removed command still accepted: $option"
            }
        }
        $r.retiredCommandsRejected = $true
        $wav = Join-Path $tmp 'sample.wav'
        if (Test-Path (Join-Path $root 'speech.wav')) {
            Copy-Item (Join-Path $root 'speech.wav') $wav
        } else {
            curl.exe -fsSL --retry 3 --max-time 45 'https://huggingface.co/spaces/k2-fsa/automatic-speech-recognition/resolve/main/test_wavs/aishell2/ID0012W0162.wav' -o $wav
            if ($LASTEXITCODE -ne 0) { throw 'WAV unavailable' }
        }
        $r.audioSHA256 = Get-Sum $wav
        if ($r.audioSHA256 -ne 'aacdc76fc8b37bc2bdd1c05a4bfd42a5ac3333a53c06088abe9814fb1e5e0912') { throw 'Wrong audio input' }
        $run = Invoke-Child $app @('--transcribe',$wav) 'decode'
        $r.exitCode = $run.code
        $r.transcript = $run.stdout.Trim()
        if ($run.code -ne 0 -or $r.transcript -cne '立法机关采纳了第二种意见。') { throw 'Portable Mandarin decode mismatch' }
        $bad = Join-Path $tmp 'invalid.wav'
        [IO.File]::WriteAllText($bad,'bad sample')
        $invalid = Invoke-Child $app @('--transcribe',$bad) 'invalid'
        $r.invalidExit = $invalid.code
        if ($invalid.code -ne 1 -or $invalid.stdout.Trim()) { throw 'Malformed WAV accepted' }
        $dll = Join-Path $runtime 'esr\EdgeEsr.dll'
        [IO.File]::WriteAllBytes($dll,[byte[]]@(0x41,0x42))
        $broken = Invoke-Child $app @('--transcribe',$wav) 'integrity'
        $r.corruptExit = $broken.code
        $r.corruptMessage = $broken.stderr.Trim()
        if ($broken.code -ne 1 -or $broken.stdout.Trim() -or !$broken.stderr.Contains('组件校验失败')) { throw 'Invalid runtime not rejected correctly' }
    }
    $result.pass = $result.checks.update.pass -and $result.checks.ui.pass -and $result.checks.portable.pass
} catch {
    $result.error = $_.Exception.Message
} finally {
    $result | ConvertTo-Json -Depth 8 | Set-Content -Encoding utf8 -LiteralPath (Join-Path $out 'selfcheck.json')
    Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
}
if (!$result.pass) { throw 'One or more supplemental checks failed. See selfcheck.json.' }
