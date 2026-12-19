# Compatibility entry point for the original desktop observation command.
param([string]$Suite='legacy')
& "$PSScriptRoot/matrix.ps1" -Suite $Suite
