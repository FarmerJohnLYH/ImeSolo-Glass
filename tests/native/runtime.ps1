# Verify a WOW64 portable process against the executable's own directory.
# The runner may use an 8.3 TEMP alias while the module list has a long path.
param([int]$ProcessId,[string]$Directory)
$ErrorActionPreference='Stop'
if(!('ImeRuntimeCheck' -as [type])){
 Add-Type -TypeDefinition @'
using System;
using System.Text;
using System.IO;
using System.Runtime.InteropServices;
using Microsoft.Win32.SafeHandles;
public static class ImeRuntimeCheck {
    [DllImport("kernel32.dll", CharSet=CharSet.Unicode)]
    static extern uint GetFinalPathNameByHandle(SafeFileHandle f,StringBuilder s,uint n,uint flags);
    public static string Canonical(string path) {
        using(var f=File.Open(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite|FileShare.Delete)) {
            var buf=new StringBuilder(2048);
            uint n=GetFinalPathNameByHandle(f.SafeFileHandle,buf,2048,0);
            if(n==0 || n>=2048)throw new IOException("Cannot canonicalize module");
            return buf.ToString();
        }
    }
}
'@
}
$path=Join-Path $Directory 'runtime/esr/EdgeEsr.dll'
$expected=[ImeRuntimeCheck]::Canonical($path)
$paths=@(Get-Process -Id $ProcessId -Module | Where-Object { $_.ModuleName -eq 'EdgeEsr.dll' } | ForEach-Object FileName)
if($paths.Count -ne 1){
    # 32-bit Windows PowerShell enumerates x86 modules in the same architecture.
    $probe="(Get-Process -Id $ProcessId -Module | Where-Object ModuleName -eq 'EdgeEsr.dll').FileName"
    $paths=@(& "$env:windir\SysWOW64\WindowsPowerShell\v1.0\powershell.exe" -NonInteractive -NoProfile -Command $probe)
}
if($paths.Count -ne 1){throw "Loaded EdgeEsr.dll count $($paths.Count)"}
$loaded=[ImeRuntimeCheck]::Canonical($paths[0])
if($loaded -ne $expected){throw "Unexpected module '$loaded', expected '$expected'"}
$digest=(Get-FileHash -LiteralPath $path).Hash.ToLowerInvariant()
if($digest -ne '413aed5891e5e0aa57a1ffcb6e73e9ed1b1d94603d095442c650ebf58542c05d'){throw 'Unexpected engine'}
return $digest
