param([string]$Name)
if($env:RUNNER_ENVIRONMENT -ne 'github-hosted'){return}
try{
    Add-Type -AssemblyName System.Windows.Forms,System.Drawing
    $b=[System.Windows.Forms.Screen]::PrimaryScreen.Bounds
    $bmp=[Drawing.Bitmap]::new($b.Width,$b.Height)
    $g=[Drawing.Graphics]::FromImage($bmp)
    $g.CopyFromScreen(0,0,0,0,$bmp.Size)
    $bmp.Save("$pwd\observations\$Name.png",[Drawing.Imaging.ImageFormat]::Png)
    $g.Dispose()
    $bmp.Dispose()
}catch{Write-Warning 'Cannot capture test desktop'}
