# Optional lab only. Windows must trust the pinned PnP driver on its own.
# Never import a certificate, lower signature enforcement or touch real monitors.
$ErrorActionPreference='Stop'
if($env:RUNNER_ENVIRONMENT -ne 'github-hosted' -or $env:RUNNER_OS -ne 'Windows' -or !$env:RUNNER_TEMP -or ![Environment]::UserInteractive){throw 'Disposable Windows only'}
$diag=[ordered]@{attached=$false;stage='initial'}
$pkg="$env:RUNNER_TEMP\vdd"
$null=New-Item -ItemType Directory -Path $pkg
try {
    Add-Type -AssemblyName System.Windows.Forms
    $diag.pre=[Windows.Forms.Screen]::AllScreens.Count
    if($diag.pre -gt 1){return}
    $diag.stage='download'
    curl.exe --proto '=https' --proto-redir '=https' -fsSL --retry 2 --max-time 45 -o "$pkg\vdd.zip" 'https://github.com/VirtualDrivers/Virtual-Display-Driver/releases/download/26.12.3/VirtualDisplayDriver-x64.Driver.Only.zip'
    if($LASTEXITCODE -or (Get-FileHash "$pkg\vdd.zip").Hash -ne '9238068c6288e05445381e7bfb111d71e1a554d44f5f9293d5156d181c83c066'){throw 'Unexpected display package'}
    Expand-Archive "$pkg\vdd.zip" "$pkg\files"
    $diag.stage='signature'
    $sig=Get-AuthenticodeSignature "$pkg\files\MttVDD.cat"
    $diag.signature=[string]$sig.Status
    if($sig.Status -ne 'Valid' -or $sig.SignerCertificate.Subject -notmatch 'SignPath Foundation'){throw 'Catalog not trusted'}
    $diag.stage='stage-device'
    $stage=Start-Process "$env:WINDIR\System32\pnputil.exe" -ArgumentList ('/add-driver "{0}\files\MttVDD.inf"' -f $pkg) -PassThru -WindowStyle Hidden -RedirectStandardOutput "$pkg/stage.txt"
    if(!$stage.WaitForExit(25000)){$stage.Kill();$stage.WaitForExit();throw 'Device staging not automatic'}
    $diag.stageExit=$stage.ExitCode
    $diag.message=Get-Content "$pkg/stage.txt" -Raw
    if($stage.ExitCode -ne 0){throw "Driver rejected ($($stage.ExitCode))"}
    $diag.stage='create-virtual-display'
    Add-Type @'
using System;
using System.ComponentModel;
using System.Runtime.InteropServices;
using System.Text;
public static class ImeVirtualDisplay {
    [StructLayout(LayoutKind.Sequential)]
    struct Device {public int cb; public Guid cls; public uint inst;public IntPtr reserved;}
    [DllImport("setupapi.dll",SetLastError=true)]static extern IntPtr SetupDiCreateDeviceInfoList(ref Guid cls,IntPtr owner);
    [DllImport("setupapi.dll",CharSet=CharSet.Unicode,SetLastError=true)]static extern bool SetupDiCreateDeviceInfoW(IntPtr s,string name,ref Guid cls,string desc,IntPtr hwnd,uint flags,ref Device d);
    [DllImport("setupapi.dll",CharSet=CharSet.Unicode,SetLastError=true)]static extern bool SetupDiSetDeviceRegistryPropertyW(IntPtr s,ref Device d,uint prop,byte[] buff,int len);
    [DllImport("setupapi.dll",SetLastError=true)]static extern bool SetupDiCallClassInstaller(uint fn,IntPtr s,ref Device d);
    [DllImport("setupapi.dll")]static extern bool SetupDiDestroyDeviceInfoList(IntPtr s);
    static void Expect(bool ok){if(!ok)throw new Win32Exception(Marshal.GetLastWin32Error());}
    public static void Add(){
        var cls=new Guid("4d36e968-e325-11ce-bfc1-08002be10318");
        var set=SetupDiCreateDeviceInfoList(ref cls,IntPtr.Zero);
        Expect(set!=new IntPtr(-1));
        try{
            var d=new Device{cb=Marshal.SizeOf(typeof(Device))};
            Expect(SetupDiCreateDeviceInfoW(set,"DISPLAY",ref cls,"Virtual Display Driver",IntPtr.Zero,1,ref d));
            var id=Encoding.Unicode.GetBytes(@"Root\MttVDD"+"\0\0");
            Expect(SetupDiSetDeviceRegistryPropertyW(set,ref d,1,id,id.Length));
            Expect(SetupDiCallClassInstaller(0x19,set,ref d));
        }finally{SetupDiDestroyDeviceInfoList(set);}
    }
}
'@
    [ImeVirtualDisplay]::Add()
    pnputil.exe /scan-devices
    Start-Sleep -Seconds 6
    $diag.devices=@(Get-PnpDevice -Class Display -PresentOnly |Select-Object FriendlyName,Status,Problem)
    if($diag.devices.Count -ge 2){
        $diag.stage='extend'
        $p=Start-Process "$env:WINDIR\System32\DisplaySwitch.exe" -ArgumentList '/extend' -PassThru
        $null=$p.WaitForExit(10000)
        Start-Sleep -Seconds 3
        $diag.attached=$true
    }
}catch{$diag.error=$_.Exception.GetBaseException().Message;$diag.line=$_.InvocationInfo.ScriptLineNumber}
finally{$diag|ConvertTo-Json -Depth 6|Set-Content observations/dual.json -Encoding utf8}
