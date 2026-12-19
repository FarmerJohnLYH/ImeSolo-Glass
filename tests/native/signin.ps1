$ErrorActionPreference='Stop'
$WaitSeconds=28
if($env:RUNNER_ENVIRONMENT -ne 'github-hosted' -or ![Environment]::UserInteractive){throw 'Only fresh GitHub Windows'}
$env:USE_VENDOR='1'
$dir="${env:ProgramFiles(x86)}\iFlytek\iFlyIME\3.0.1756"
$folder = Join-Path $pwd 'observations'
$null = New-Item -ItemType Directory -Path $folder -Force
$work = Join-Path $env:RUNNER_TEMP ('vendor-probe-'+[guid]::NewGuid().ToString('N'))
$null = New-Item -ItemType Directory -Path $work
$state = [ordered]@{os=[Environment]::OSVersion.VersionString;session=(Get-Process -Id $PID).SessionId;stage='preflight';registered=$false;typed=$false;frames=@()}
function Save-VendorReport {
    $json = $state | ConvertTo-Json -Depth 9
    [IO.File]::WriteAllText((Join-Path $folder 'vendor.json'),$json)
    Write-Host "VENDOR stage=$($state.stage) registered=$($state.registered) typed=$($state.typed)"
}
Add-Type -AssemblyName System.Windows.Forms,System.Drawing
Add-Type @'
using System;
using System.Runtime.InteropServices;
using System.Diagnostics;
using System.Collections.Generic;
using System.Text;
public static class VendorProbe {
    public class Window {
        public string process,cls,title,hwnd;
        public int pid,x,y,width,height;
        public bool visible;
    }
    [StructLayout(LayoutKind.Sequential)] struct Rect { public int x,y,r,b; }
    delegate bool Callback(IntPtr w,IntPtr p);
    [DllImport("user32.dll")] static extern bool EnumWindows(Callback c,IntPtr p);
    [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr w);
    [DllImport("user32.dll")] static extern bool GetWindowRect(IntPtr w,out Rect rc);
    [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr w,out int pid);
    [DllImport("user32.dll",CharSet=CharSet.Unicode)] static extern int GetClassName(IntPtr w,StringBuilder b,int size);
    [DllImport("user32.dll",CharSet=CharSet.Unicode)] static extern int GetWindowText(IntPtr w,StringBuilder b,int size);
    public static Window[] Windows() {
        var list=new List<Window>();
        EnumWindows((w,p)=>{
            int pid; Rect r; GetWindowThreadProcessId(w,out pid);
            if(!GetWindowRect(w,out r))return true;
            string name;
            try{name=Process.GetProcessById(pid).ProcessName;}catch{return true;}
            var c=new StringBuilder(256);GetClassName(w,c,256);
            bool visible=IsWindowVisible(w);
            if(!name.StartsWith("ifly",StringComparison.OrdinalIgnoreCase)&&!name.StartsWith("xf",StringComparison.OrdinalIgnoreCase)&&
               !c.ToString().StartsWith("BaseGui",StringComparison.OrdinalIgnoreCase)&&
               !(visible&&(name=="notepad"||name=="ctfmon"||name=="TextInputHost"||c.ToString()=="Shell_TrayWnd")))return true;
            var t=new StringBuilder(180);GetWindowText(w,t,180);
            list.Add(new Window{pid=pid,process=name,hwnd=w.ToInt64().ToString("x"),visible=visible,
                cls=c.ToString(),title=t.ToString(),x=r.x,y=r.y,width=r.r-r.x,height=r.b-r.y});
            return true;
        },IntPtr.Zero);
        return list.ToArray();
    }
    [ComImport, Guid("71c6e74c-0f28-11d8-a82a-00065b84435c"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface ProfileManager {
        [PreserveSig] int ActivateProfile(uint type,ushort lang,ref Guid clsid,ref Guid profile,IntPtr hkl,uint flags);
        void DeactivateProfile();
        void GetProfile();
        void EnumProfiles();
        void ReleaseInputProcessor();
        void RegisterProfile();
        void UnregisterProfile();
        [PreserveSig] int GetActiveProfile(ref Guid category,out Profile data);
    }
    [StructLayout(LayoutKind.Sequential)] struct Profile {
        public uint type;public ushort lang;public Guid clsid,profile,category;
        public IntPtr substitute;public uint caps;public IntPtr hkl;public uint flags;
    }
    [DllImport("user32.dll")] static extern IntPtr GetKeyboardLayout(uint thread);
    [DllImport("user32.dll",CharSet=CharSet.Unicode)] static extern IntPtr LoadKeyboardLayout(string layout,uint flags);
    [DllImport("user32.dll")] static extern bool PostMessage(IntPtr w,uint msg,IntPtr wp,IntPtr lp);
    [DllImport("user32.dll")] static extern void keybd_event(byte vk,byte scan,uint flags,UIntPtr extra);
    [DllImport("user32.dll",CharSet=CharSet.Unicode)] static extern IntPtr FindWindowEx(IntPtr parent,IntPtr after,string cls,string title);
    [DllImport("user32.dll",CharSet=CharSet.Unicode)] static extern IntPtr SendMessageTimeout(IntPtr win,uint msg,UIntPtr wp,StringBuilder text,uint flags,uint timeout,out UIntPtr result);
    static ProfileManager Manager() {
        return (ProfileManager)Activator.CreateInstance(Type.GetTypeFromCLSID(new Guid("33c53a50-f456-4884-b049-85fd643ecfed"),true));
    }
    public static string Activate(string clsid,string profile) {
        Guid c=new Guid(clsid),p=new Guid(profile);
        return Manager().ActivateProfile(1,0x804,ref c,ref p,IntPtr.Zero,0x20000005).ToString("X8");
    }
    public static string Active() {
        Guid keyboard=new Guid("34745c63-b2f0-4784-8b67-5e12c8701a31");Profile p;
        int code=Manager().GetActiveProfile(ref keyboard,out p);
        return code.ToString("X8")+" "+p.lang.ToString("X4")+" "+p.clsid.ToString("B")+" "+p.profile.ToString("B");
    }
    public static string Layout() {
        int pid; var t=GetWindowThreadProcessId(GetForegroundWindow(),out pid);
        return unchecked((uint)GetKeyboardLayout(t).ToInt64()).ToString("X8");
    }
    public static bool SelectLayout(string id,int pid) {
        IntPtr hkl=LoadKeyboardLayout(id,0);
        return hkl!=IntPtr.Zero && ForegroundPid()==pid && PostMessage(GetForegroundWindow(),0x50,IntPtr.Zero,hkl);
    }
    [DllImport("user32.dll")] static extern void mouse_event(uint flags,uint dx,uint dy,uint data,UIntPtr extra);
    [DllImport("user32.dll")] static extern bool SetCursorPos(int x,int y);
    public static void Click(int x,int y,bool right=false){
        SetCursorPos(x,y);System.Threading.Thread.Sleep(100);
        mouse_event(right?8u:2u,0,0,0,UIntPtr.Zero);mouse_event(right?16u:4u,0,0,0,UIntPtr.Zero);
        System.Threading.Thread.Sleep(800);
    }
    public static void Key(int pid,byte k) {
        if(ForegroundPid()!=pid)throw new InvalidOperationException("Notepad lost focus");
        keybd_event(k,0,0,UIntPtr.Zero);
        keybd_event(k,0,2,UIntPtr.Zero);
        System.Threading.Thread.Sleep(90);
    }
    public static string ReadNote(int pid) {
        if(ForegroundPid()!=pid)throw new InvalidOperationException("Notepad lost focus");
        var edit=FindWindowEx(GetForegroundWindow(),IntPtr.Zero,"Edit",null);
        if(edit==IntPtr.Zero)return "(no classic edit)";
        var text=new StringBuilder(512);UIntPtr result;
        if(SendMessageTimeout(edit,0x0d,(UIntPtr)512,text,2,500,out result)==IntPtr.Zero)return "(edit timeout)";
        return text.ToString();
    }
    public static int ForegroundPid() {
        int pid; GetWindowThreadProcessId(GetForegroundWindow(),out pid);return pid;
    }
}
'@
function Capture-Vendor([string]$Label) {
    $wins=@([VendorProbe]::Windows())
    $state.frames+=@([ordered]@{label=$Label;foreground=[VendorProbe]::ForegroundPid();windows=$wins})
    $wins | Where-Object visible | Select-Object process,pid,cls,title,hwnd,x,y,width,height | Format-Table -AutoSize | Out-Host
    try {
        $b=[Windows.Forms.Screen]::PrimaryScreen.Bounds
        $bmp=[Drawing.Bitmap]::new($b.Width,$b.Height)
        try {
            $g=[Drawing.Graphics]::FromImage($bmp)
            try {$g.CopyFromScreen($b.X,$b.Y,0,0,$bmp.Size,[Drawing.CopyPixelOperation]::SourceCopy)} finally {$g.Dispose()}
            $bmp.Save((Join-Path $folder "vendor-$Label.png"),[Drawing.Imaging.ImageFormat]::Png)
            $w=[Math]::Min(780,$b.Width);$h=[Math]::Min(260,$b.Height)
            $area=[Drawing.Rectangle]::new(($b.Width-$w),($b.Height-$h),$w,$h)
            $crop=$bmp.Clone($area,$bmp.PixelFormat)
            try {$crop.Save((Join-Path $folder "vendor-$Label-tray.png"),[Drawing.Imaging.ImageFormat]::Png)} finally {$crop.Dispose()}
        } finally {$bmp.Dispose()}
    }catch{Write-Warning "Capture $Label failed. $($_.Exception.Message)"}
    Save-VendorReport
}
function Find-Vendor {
    foreach ($path in 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*',
                     'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*',
                     'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*') {
        Get-ItemProperty $path -ErrorAction SilentlyContinue |
            Where-Object { $_.DisplayName -match '讯飞输入法|iFlyIME|iFly Input' } |
            Select-Object DisplayName,DisplayVersion,InstallLocation
    }
}
function Get-VendorLayout {
    Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\Keyboard Layouts\*' -ErrorAction SilentlyContinue |
        Where-Object { $_.'Ime File' -match 'ifly' -or $_.'Layout Text' -match '讯飞|ifly' } |
        Select-Object PSChildName,'Ime File','Layout Text'
}
function Get-VendorTip {
    foreach($root in 'HKLM:\SOFTWARE\Microsoft\CTF\TIP','HKLM:\SOFTWARE\WOW6432Node\Microsoft\CTF\TIP'){
        foreach ($k in Get-ChildItem $root -ErrorAction SilentlyContinue) {
            $clsid=$k.PSChildName
            $path="Registry::HKEY_CLASSES_ROOT\CLSID\$clsid\InprocServer32"
            $server=(Get-Item $path -ErrorAction SilentlyContinue)
            if($server){$server=$server.GetValue('')}
            foreach($p in Get-ItemProperty "$($k.PSPath)\LanguageProfile\*\*" -ErrorAction SilentlyContinue){
                if($server -match 'ifly' -or $p.Description -match '讯飞|ifly' -or $p.IconFile -match 'ifly'){
                    [PSCustomObject]@{clsid=$clsid;profile=$p.PSChildName;description=$p.Description;dll=$server;icon=$p.IconFile}
                }
            }
        }
    }
}
function Check-Registration {
    $state.installed=@(Find-Vendor)
    $state.layouts=@(Get-VendorLayout)
    $state.tips=@(Get-VendorTip)
    $state.registered=($state.layouts.Count+$state.tips.Count) -gt 0
    $state.processes=@(Get-Process iFly*,XF* -ErrorAction SilentlyContinue | Select-Object Name,Id,Path)
    Write-Host "VENDOR layouts=$($state.layouts.Count) profiles=$($state.tips.Count)"
    $state.tips | Format-List | Out-Host
}
$vendorHome="${env:ProgramFiles(x86)}\iFlytek\iFlyIME\3.0.1756"
$dat=Join-Path $vendorHome 'resource\default.dat'
$state.glass=[ordered]@{status='not-run';applied=$false;restored=$false}
$glass=$null
$restoreRequired=$false
function Get-VendorHash {
    if(Test-Path -LiteralPath $dat -PathType Leaf){return (Get-FileHash -LiteralPath $dat -Algorithm SHA256).Hash}
    return $null
}
function Invoke-VendorGlass([string]$Mode) {
    if($InspectInstalled -or !$state.registered -or !$glass -or !$p.HasExited){throw 'Not a fresh installation'}
    if($Mode -notin @('apply','restore')){throw 'Unrecognized Glass action'}
    $proc=Start-Process -FilePath $glass -ArgumentList "--$Mode" -WorkingDirectory (Split-Path $glass -Parent) -PassThru
    if(!$proc.WaitForExit(45000)){
        $state.glass.status="$Mode-timeout"
        Capture-Vendor "glass-$Mode-timeout"
        throw "Glass --$Mode did not exit"
    }
    $state.glass["${Mode}Exit"]=$proc.ExitCode
    $digest=Get-VendorHash
    $state.glass["${Mode}SHA256"]=$digest
    Write-Host "GLASS --$Mode exit=$($proc.ExitCode) default.dat=$digest"
}
function Reload-InstalledInput {
    # Only restart the fresh iFlyInput on this disposable desktop. Never touch Windows services or ctfmon.
    $inputExe=Join-Path $vendorHome 'iFlyInput.exe'
    $original=@($state.processes | Where-Object { $_.Path -eq $inputExe })
    $state.glass.originalPids=@($original.Id)
    $procs=@(Get-Process -Name iFlyInput -ErrorAction SilentlyContinue | Where-Object {
        $_.SessionId -eq $state.session -and $_.Path -eq $inputExe
    })
    foreach($item in $procs){
        if($item.Id -notin $state.glass.originalPids){continue}
        if(@([VendorProbe]::Windows() | Where-Object { $_.pid -eq $item.Id -and $_.visible }).Count){
            Write-Warning 'Existing visible vendor window left untouched'
            continue
        }
        if(!$item.HasExited){
            $item.Kill()
            $null=$item.WaitForExit(3500)
        }
    }
    Start-Sleep -Milliseconds 750
    if(!(Get-Process -Name iFlyInput -ErrorAction SilentlyContinue)){
        $null=Start-Process -FilePath $inputExe -WorkingDirectory $vendorHome -PassThru
    }
    Start-Sleep -Seconds 2
    $state.glass.loadedPids=@(Get-Process -Name iFlyInput -ErrorAction SilentlyContinue | Where-Object {
        $_.SessionId -eq $state.session -and $_.Path -eq $inputExe
    } | Select-Object -ExpandProperty Id)
    Write-Host "GLASS iFlyInput before=$($state.glass.originalPids) after=$($state.glass.loadedPids)"
}
try {
    Check-Registration
    if(!$InspectInstalled){
        if ($state.installed.Count -or $state.registered -or $state.processes.Count) {throw 'Pre-existing iFlytek installation left untouched'}
        $state.stage='download'
        $url='https://ime-res-download.xfinfr.com/100IME/20261201/db49c6f9f7d7fcbb27ee44f4abc58113/iFlyIME_Setup_3.0.1756.exe'
        $exe=Join-Path $work 'iFlyIME_Setup_3.0.1756.exe'
        & curl.exe -fsSL --retry 3 --retry-all-errors --proto '=https' --proto-redir '=https' --connect-timeout 25 --max-time 110 -o $exe $url
        if($LASTEXITCODE){throw "Official download failed ($LASTEXITCODE)"}
        $state.sha256=(Get-FileHash -Algorithm SHA256 -LiteralPath $exe).Hash
        if($state.sha256 -ne '9ad30c26291b6b3fe2f1dbbf92af989378c5571fafd252ce5beff27e47f12038'){throw 'Unexpected installer hash'}
        $auth=Get-AuthenticodeSignature -LiteralPath $exe
        $state.signer=$auth.SignerCertificate.Subject
        $state.signature=$auth.Status.ToString()
        Write-Host "VENDOR installer $($state.sha256) $($state.signature) $($state.signer)"
        if($auth.Status -ne 'Valid'){throw 'Vendor Authenticode signature invalid'}
        $state.stage='installer'
        $launch=@{FilePath=$exe;WorkingDirectory=$work;PassThru=$true}
        if(!$InteractiveInstaller){$launch.ArgumentList='/S'}
        $state.unattended=!$InteractiveInstaller
        $p=Start-Process @launch
        $state.setupPid=$p.Id
        Start-Sleep -Seconds 5
        Capture-Vendor 'setup'
        $null=$p.WaitForExit(($WaitSeconds-5)*1000)
        if($p.HasExited){$state.setupExit=$p.ExitCode;Start-Sleep -Seconds 3}
        Check-Registration
        Capture-Vendor 'after'
    }
    if(!$state.registered){$state.stage='not-registered';Write-Warning 'No registered vendor profile. Inspect setup screenshots. No GUI prompt accepted.';return}
    $state.stage='registered'
    Capture-Vendor 'registered'
    if($p -and !$p.HasExited){$state.stage='installer-still-visible';return}
    if(@([VendorProbe]::Windows() | Where-Object { $_.visible -and $_.title -match '许可|隐私|同意|授权|协议|登录|License|Privacy|Consent' }).Count){
        $state.stage='consent-pending';return
    }

    $cfg=Join-Path $dir 'iFlyIMEConfig.exe'
    Start-Process $cfg -ArgumentList '--select 0' -WorkingDirectory $dir
    Start-Sleep -Seconds 4
    $w=[VendorProbe]::Windows()|Where-Object {$_.visible -and $_.process -eq 'iFlyIMEConfig' -and $_.width -ge 920}|Select-Object -First 1
    if(!$w){throw 'missing account window'}
    [VendorProbe]::Click(($w.x+85),($w.y+91),$false)
    Start-Sleep -Milliseconds 2800
    if([VendorProbe]::ForegroundPid() -ne $w.pid){throw 'foreground check'}
    $bmp=[Drawing.Bitmap]::new($w.width,$w.height)
    $g=[Drawing.Graphics]::FromImage($bmp)
    $g.CopyFromScreen($w.x,$w.y,0,0,$bmp.Size)
    $g.Dispose()
    $bmp.Save("$pwd/first.png",[Drawing.Imaging.ImageFormat]::Png)
    $bmp.Dispose()
}finally{Save-VendorReport}
