$ErrorActionPreference='Stop'
$root=Split-Path -Parent $PSScriptRoot
Add-Type -AssemblyName System.Drawing
$iconPath="$PSScriptRoot\Portablez.ico"
$bmp=[Drawing.Bitmap]::new(64,64)
$g=[Drawing.Graphics]::FromImage($bmp)
$g.SmoothingMode='AntiAlias'
$g.Clear([Drawing.ColorTranslator]::FromHtml('#10263B'))
$mint=[Drawing.SolidBrush]::new([Drawing.ColorTranslator]::FromHtml('#53E5BA'))
$g.FillPolygon($mint,[Drawing.Point[]]@('9,14','25,14','31,21','52,21','52,28','9,28'))
$g.FillPolygon($mint,[Drawing.Point[]]@('9,32','57,32','50,51','9,51'))
$icon=[Drawing.Icon]::FromHandle($bmp.GetHicon())
$stream=[IO.File]::Create($iconPath)
try{$icon.Save($stream)}finally{$stream.Dispose();$icon.Dispose();$g.Dispose();$mint.Dispose();$bmp.Dispose()}
& "$env:windir\Microsoft.NET\Framework64\v4.0.30319\csc.exe" /nologo /target:winexe /optimize+ "/win32icon:$iconPath" "/out:$root\Portablez.exe" "$PSScriptRoot\Portablez.cs"
if($LASTEXITCODE){throw 'Compilation failed'}
