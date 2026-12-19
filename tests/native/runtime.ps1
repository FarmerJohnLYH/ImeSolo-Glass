# Verify the real capture process loaded the bundled ASR and not the installed copy.
param([int]$ProcessId,[string]$Directory)
$ErrorActionPreference='Stop'
$path=[IO.Path]::GetFullPath((Join-Path $Directory 'runtime/esr/EdgeEsr.dll'))
$actual=@((Get-Process -Id $ProcessId).Modules | Where-Object { $_.ModuleName -eq 'EdgeEsr.dll' })
if($actual.Count -ne 1 -or $actual[0].FileName -ne $path){throw 'Bundled engine was not loaded'}
$digest=(Get-FileHash -LiteralPath $path).Hash.ToLowerInvariant()
if($digest -ne '413aed5891e5e0aa57a1ffcb6e73e9ed1b1d94603d095442c650ebf58542c05d'){throw 'Unexpected engine'}
return $digest
