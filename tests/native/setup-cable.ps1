# Standalone evaluation only. Never ship the installer or run on an end user's PC.
# VB-CABLE is donationware from www.vb-cable.com. All contributions are welcome.
# https://vb-audio.com/Services/licensing.htm
$ErrorActionPreference = 'Stop'
if ($env:GITHUB_ACTIONS -ne 'true' -or $env:RUNNER_ENVIRONMENT -ne 'github-hosted' -or
    $env:RUNNER_OS -ne 'Windows' -or $env:RUNNER_ARCH -ne 'X64' -or !$env:RUNNER_TEMP) {
    throw 'Requires a disposable GitHub-hosted Windows x64 runner.'
}
$principal = [Security.Principal.WindowsPrincipal]::new([Security.Principal.WindowsIdentity]::GetCurrent())
if (!$principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    throw 'This job requires an elevated hosted runner.'
}
Write-Host 'Testing VB-CABLE donationware from www.vb-cable.com on a disposable VM.'
$work = Join-Path $env:RUNNER_TEMP ("vb-test-" + [guid]::NewGuid())
$null = New-Item -ItemType Directory -Path $work
$base = Join-Path $work 'cable'
$zip = Join-Path $work 'cable.zip'
$services = 'AudioEndpointBuilder', 'Audiosrv'
try {
    $url = 'https://download.vb-audio.com/Download_CABLE/VBCABLE_Driver_Pack46.zip'
    $sha = 'bc44e8974191a5a2427d6c979e2dab08dbb09925f3f435dfa2f0ba3e45b6eb90'
    & curl.exe -fsSL --proto '=https' --retry 2 --connect-timeout 15 --max-time 55 -o $zip $url
    if ($LASTEXITCODE) { throw "VB-CABLE download failed ($LASTEXITCODE)." }
    $actual = (Get-FileHash -LiteralPath $zip -Algorithm SHA256).Hash
    if ($actual -ne $sha) { throw "Unexpected Pack46 digest $actual. Refusing installation." }
    Expand-Archive -LiteralPath $zip -DestinationPath $base
    $setup = Join-Path $base 'VBCABLE_Setup_x64.exe'
    $catalog = Join-Path $base 'vbaudio_cable64_win10.cat'
    foreach ($file in $setup, $catalog) {
        $sig = Get-AuthenticodeSignature -LiteralPath $file
        Write-Host "$(Split-Path $file -Leaf) $($sig.Status) $($sig.SignerCertificate.Subject)"
        if ($sig.Status -ne 'Valid') { throw "Signature check failed. $($sig.StatusMessage)" }
    }
    if ($sig.SignerCertificate.Subject -notmatch 'CN=Microsoft Windows Hardware Compatibility Publisher') {
        throw 'Unexpected driver publisher.'
    }
    foreach ($name in $services) {
        if ((Get-Service -Name $name).StartType -eq 'Disabled') {
            Set-Service -Name $name -StartupType Manual
        }
        Start-Service -Name $name
    }
    $installer = Start-Process -FilePath $setup -ArgumentList '-i', '-h' -WorkingDirectory $base -PassThru
    if (!$installer.WaitForExit(90000)) {
        $installer.Kill()
        throw 'VB-CABLE setup timed out. Check for an interactive prompt.'
    }
    Write-Host "Setup exit code $($installer.ExitCode). Checking WinMM endpoints."
    Add-Type @'
using System;
using System.Runtime.InteropServices;
using System.Text;
public static class CableProbe {
    [DllImport("winmm.dll")] static extern uint waveInGetNumDevs();
    [DllImport("winmm.dll")] static extern uint waveOutGetNumDevs();
    [DllImport("winmm.dll")] static extern uint waveInGetDevCapsW(UIntPtr id, [Out] byte[] caps, uint size);
    [DllImport("winmm.dll")] static extern uint waveOutGetDevCapsW(UIntPtr id, [Out] byte[] caps, uint size);
    public static string[] Names(bool recording) {
        uint n = recording ? waveInGetNumDevs() : waveOutGetNumDevs();
        var names = new string[n];
        for (uint i = 0; i < n; ++i) {
            // WAVEINCAPSW and WAVEOUTCAPSW both have a WCHAR[32] name at offset 8.
            var caps = new byte[recording ? 80 : 84];
            uint rc = recording ? waveInGetDevCapsW((UIntPtr)i, caps, (uint)caps.Length)
                                : waveOutGetDevCapsW((UIntPtr)i, caps, (uint)caps.Length);
            names[i] = rc == 0 ? Encoding.Unicode.GetString(caps, 8, 64).TrimEnd('\0') : "error " + rc;
        }
        return names;
    }
}
'@
    for ($i = 0; $i -lt 30; ++$i) {
        $mic = [CableProbe]::Names($true)
        $speaker = [CableProbe]::Names($false)
        if ($mic -match '^CABLE Output\b' -and $speaker -match '^CABLE Input\b') {
            Write-Host "WinMM capture [$($mic -join ', ')] playback [$($speaker -join ', ')]"
            return
        }
        if ($i -eq 12) { Restart-Service -Name Audiosrv }
        Start-Sleep -Seconds 1
    }
    throw "No usable cable. Capture [$($mic -join ', ')] playback [$($speaker -join ', ')]. Vendor may require reboot."
} catch {
    Get-Service -Name $services -ErrorAction Continue | Format-Table Name, StartType, Status | Out-Host
    Get-CimInstance Win32_PnPEntity -ErrorAction Continue |
        Where-Object { $_.PNPClass -in 'MEDIA', 'AudioEndpoint' -or $_.Name -match 'VB-Audio' } |
        Format-Table Name, Status, ConfigManagerErrorCode | Out-Host
    Get-Content "$env:windir\INF\setupapi.dev.log" -Tail 200 -ErrorAction SilentlyContinue |
        Select-String '!!!|vbmmecable|vbaudio_cable|Exit status' | Select-Object -Last 16 | Out-Host
    throw
} finally {
    Remove-Item -LiteralPath $work -Force -Recurse -ErrorAction SilentlyContinue
}
