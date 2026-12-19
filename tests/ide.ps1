# Run on an isolated Windows test desktop, with the normal ImeSolo exited.
# ReplayDir contains the IMESOLO_WAV_TEST build, runtime and a 16 kHz mono input.wav.
param([Parameter(Mandatory)][string]$EditorExe,
      [Parameter(Mandatory)][string]$ReplayDir,
      [Parameter(Mandatory)][string]$Expected)
$ErrorActionPreference='Stop'
if ((Split-Path $EditorExe -Leaf) -notin @('Code.exe','Kiro.exe')) { throw 'Expected Code.exe or Kiro.exe' }
if (Get-Process ImeSolo -ErrorAction SilentlyContinue) { throw 'Close ImeSolo before isolated tests' }
if (!(Test-Path "$ReplayDir\input.wav") -or (Test-Path "$ReplayDir\ImeSolo.ini")) { throw 'Use a clean replay directory' }
Add-Type -AssemblyName System.Windows.Forms
Add-Type @'
using System;
using System.Runtime.InteropServices;
public static class CheckFocus {
 [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
 [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr w,out uint pid);
 [DllImport("user32.dll",CharSet=CharSet.Unicode)] public static extern int GetWindowText(IntPtr w,System.Text.StringBuilder t,int n);
 [DllImport("user32.dll")] public static extern bool GetGUIThreadInfo(uint id,IntPtr info);
 public static IntPtr Focus(){
   IntPtr info=Marshal.AllocHGlobal(24+6*IntPtr.Size);
   try {Marshal.WriteInt32(info,24+6*IntPtr.Size);
     if(!GetGUIThreadInfo(0,info))throw new Exception("GUI thread");
     return Marshal.ReadIntPtr(info,8+IntPtr.Size);
   }finally{Marshal.FreeHGlobal(info);}
 }
 [DllImport("user32.dll")] public static extern void keybd_event(byte vk, byte scan, uint flags, UIntPtr extra);
}
'@
function TitleOf($w){
 $s=New-Object Text.StringBuilder 1024
 [void][CheckFocus]::GetWindowText($w,$s,1024)
 $s.ToString()
}
function Guard {
 if([CheckFocus]::GetForegroundWindow() -ne $window -or [CheckFocus]::Focus() -ne $focus -or
    [Windows.Forms.Cursor]::Position -ne $mouse -or !(TitleOf $window).Contains($name)){throw 'Focus, document or pointer changed'}
}
function Chord {
 Guard
 try {
   [CheckFocus]::keybd_event(164,0,0,[UIntPtr]::Zero)
   [CheckFocus]::keybd_event(113,0,0,[UIntPtr]::Zero)
   Start-Sleep -Milliseconds 120
 } finally {
   [CheckFocus]::keybd_event(113,0,2,[UIntPtr]::Zero)
   [CheckFocus]::keybd_event(164,0,2,[UIntPtr]::Zero)
 }
}
$name=[guid]::NewGuid().ToString()+'.txt'
$file=Join-Path $env:TEMP $name
[IO.File]::WriteAllText($file,'AB')
$event=New-Object Threading.EventWaitHandle($false,[Threading.EventResetMode]::ManualReset,'Local\ImeSoloFixtureEnd')
Set-Content -LiteralPath "$ReplayDir\ImeSolo.ini" -Value "[Keys]`r`nShortcut=369" -Encoding ASCII
$app=Start-Process "$ReplayDir\ImeSolo.exe" -PassThru
try {
 Start-Sleep -Seconds 2
 Start-Process $EditorExe -ArgumentList "--new-window --disable-extensions `"$file`""
 $until=[datetime]::UtcNow.AddSeconds(60)
 do {
   Start-Sleep -Milliseconds 250
   $window=[CheckFocus]::GetForegroundWindow()
   if([datetime]::UtcNow -gt $until){throw 'Document not foreground'}
 }until((TitleOf $window).Contains($name))
 Start-Sleep -Seconds 2
 [uint32]$ownerId=0
 [void][CheckFocus]::GetWindowThreadProcessId($window,[ref]$ownerId)
 if((Get-Process -Id $ownerId).Path -ne (Resolve-Path $EditorExe).Path){throw 'Wrong editor'}
 $focus=[CheckFocus]::Focus()
 $mouse=[Windows.Forms.Cursor]::Position
 Guard
 [Windows.Forms.SendKeys]::SendWait('^{HOME}{RIGHT}')
 Chord
 $until=[datetime]::UtcNow.AddSeconds(120)
 while(!$event.WaitOne(25)){Guard;if([datetime]::UtcNow -gt $until){throw 'Audio timeout'}}
 Chord
 1..250|ForEach-Object {Guard;Start-Sleep -Milliseconds 20}
 Guard
 [Windows.Forms.SendKeys]::SendWait('X^s')
 Start-Sleep -Seconds 1
 if([IO.File]::ReadAllText($file).TrimEnd() -cne "A${Expected}XB"){throw "Unexpected text or caret in $file"}
 Write-Output "PASS $EditorExe - focus, pointer, caret and text"
} finally {
 if(!$app.HasExited){Stop-Process -Id $app.Id}
 $event.Dispose()
 Remove-Item -LiteralPath "$ReplayDir\ImeSolo.ini"
}
