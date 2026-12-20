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
    if(!$stage.WaitForExit(9500)){
        # The user authorized this one signed display package on the disposable
        # desktop. Only accept its ordinary Install prompt. Never opt a publisher
        # into permanent trust, import certificates, or accept an elevation prompt.
        Add-Type -AssemblyName UIAutomationClient,UIAutomationTypes,System.Drawing
        $area=[Windows.Forms.Screen]::PrimaryScreen.Bounds
        $cap=[Drawing.Bitmap]::new($area.Width,$area.Height)
        $g=[Drawing.Graphics]::FromImage($cap)
        try{$g.CopyFromScreen($area.Location,[Drawing.Point]::Empty,$area.Size)
            $cap.Save((Join-Path $pwd 'observations/dual-stage.png'),[Drawing.Imaging.ImageFormat]::Png)
        }finally{$g.Dispose();$cap.Dispose()}
        # Reference image verified in the lab: the exact device and signed publisher
        # shown on a 1024x768 desktop. UIA omits some text in this system dialog.
        function Image-SHA($img,$x,$y,$width,$height){
            $pixels=[Collections.Generic.List[byte]]::new()
            for($j=$y;$j -lt $y+$height;$j++){
                for($i=$x;$i -lt $x+$width;$i++){
                    $c=$img.GetPixel($i,$j)
                    $pixels.Add($c.R);$pixels.Add($c.G);$pixels.Add($c.B)
                }
            }
            [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($pixels.ToArray()))
        }
        function Get-Capture($name) {
            $im=[Drawing.Bitmap]::new($area.Width,$area.Height)
            $ctx=[Drawing.Graphics]::FromImage($im)
            try{$ctx.CopyFromScreen($area.Location,[Drawing.Point]::Empty,$area.Size)
                $im.Save((Join-Path $pwd "observations/$name.png"),[Drawing.Imaging.ImageFormat]::Png)
            }finally{$ctx.Dispose()}
            $im
        }
        $any=[Windows.Automation.Condition]::TrueCondition
        $wins=[Windows.Automation.AutomationElement]::RootElement.FindAll([Windows.Automation.TreeScope]::Children,$any)
        foreach($w in $wins){
            if($stage.HasExited -or $w.Current.Name -ne 'Windows Security'){continue}
            $owner=$w.Current.ProcessId
            $image=(Get-Process -Id $owner).Path
            $diag.promptOwner=[IO.Path]::GetFileName($image)
            if($image -ine "$env:WINDIR\System32\rundll32.exe" -or $area.Width -ne 1024 -or $area.Height -ne 768){continue}
            $publisher='9c2697b1a5c379ed88e3d2fa09ed441803f6d7ae0efca0e85bf599449f1a46b4'
            $install='e5cafd4202f0718fe12e3aac877259866dd9bd7b46182d72c17591b2833dd399'
            $im=Get-Capture 'dual-before'
            $diag.publisher=Image-SHA $im 308 286 232 36
            $diag.trust=Image-SHA $im 256 362 22 26
            $diag.button=Image-SHA $im 573 357 74 35
            $im.Dispose()
            if($diag.publisher -ne $publisher -or $diag.button -ne $install -or $diag.trust -ne '9143ed4d89274e89b64e32d05626641afc43dace7cfc64dbf80e90b2ec2c7708'){continue}
            [VendorProbe]::Click(267,374,$false)
            Start-Sleep -Milliseconds 650
            $im=Get-Capture 'dual-unchecked'
            try {
                $clear=$true
                foreach($i in 263..271){foreach($j in 370..377){if($im.GetPixel($i,$j).R -lt 205){$clear=$false}}}
                if(!$clear -or (Image-SHA $im 308 286 232 36) -ne $publisher -or (Image-SHA $im 573 357 74 35) -ne $install){continue}
                if($stage.HasExited -or [VendorProbe]::ForegroundPid() -ne $owner){continue}
                $diag.oneInstall=$true
                [VendorProbe]::Click(609,373,$false)
            }finally{$im.Dispose()}
            break
        }
    }
    if(!$stage.WaitForExit(26000)){$stage.Kill();$stage.WaitForExit();throw 'Device staging not automatic'}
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
    [DllImport("user32.dll")] public static extern int SetDisplayConfig(uint paths, IntPtr p, uint modes, IntPtr m, uint flags);
    [DllImport("user32.dll")] public static extern int GetSystemMetrics(int key);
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
    # Request two virtual outputs if Hyper-V cannot provide a compatible second output.
    if(!(Test-Path 'C:\VirtualDisplayDriver')){
        $null=New-Item -ItemType Directory 'C:\VirtualDisplayDriver'
        $settings=[xml](Get-Content -Raw "$pkg\files\vdd_settings.xml")
        $settings.SelectSingleNode('/vdd_settings/monitors/count').InnerText='2'
        $settings.Save('C:\VirtualDisplayDriver\vdd_settings.xml')
    }
    [ImeVirtualDisplay]::Add()
    pnputil.exe /scan-devices
    Start-Sleep -Seconds 6
    $virtual=@(Get-PnpDevice -Class Display -PresentOnly | Where-Object { $_.FriendlyName -eq 'Virtual Display Driver' -and $_.InstanceId -match '^ROOT\\DISPLAY\\[0-9]+$' })
    if($virtual.Count -eq 1 -and [ImeVirtualDisplay]::GetSystemMetrics(80) -lt 2){
        pnputil.exe /restart-device $virtual[0].InstanceId
        $diag.virtualRefresh=$LASTEXITCODE
        Start-Sleep -Seconds 10
    }
    $diag.devices=@(Get-PnpDevice -Class Display -PresentOnly |Select-Object FriendlyName,Status,Problem)
    if($diag.devices.Count -ge 2){
        $diag.stage='extend'
        # Use Windows' extended topology directly. DisplaySwitch may leave
        # the projection panel with keyboard focus on Windows Server.
        $diag.monitors=@(Get-PnpDevice -Class Monitor -PresentOnly | Select-Object FriendlyName,Status,Problem)
        $diag.extendAttempts=@()
        for($i=0;$i -lt 3;$i++){
            if([ImeVirtualDisplay]::GetSystemMetrics(80) -ge 2){break}
            $diag.extendAttempts+=[ImeVirtualDisplay]::SetDisplayConfig(0,[IntPtr]::Zero,0,[IntPtr]::Zero,0x84)
            Start-Sleep -Seconds 4
        }
        $diag.screenCount=[ImeVirtualDisplay]::GetSystemMetrics(80)
        $diag.attached=$diag.screenCount -ge 2
    }
}catch{$diag.error=$_.Exception.GetBaseException().Message;$diag.line=$_.InvocationInfo.ScriptLineNumber}
finally{$diag|ConvertTo-Json -Depth 6|Set-Content observations/dual.json -Encoding utf8}
