[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$Source,
    [scriptblock]$Log={param($message) Write-Host $message}
)
$ErrorActionPreference='Stop'
. "$PSScriptRoot\src\Sandbox.ps1"
$file=Get-Item -LiteralPath $Source
if($file.PSIsContainer -or $file.Extension -notin '.exe','.msi'){throw 'Select an offline EXE or MSI installer.'}
$key=[guid]::NewGuid().ToString('N')
$job="$PSScriptRoot\.capture-$key"
$output="$PSScriptRoot\Captures\$key"
New-Item -ItemType Directory -Path $job,$output | Out-Null
try{
    Copy-Item -LiteralPath $file.FullName -Destination $job
    & $Log 'Complete setup in Sandbox, then select the installed EXE in its file picker.'
    Start-PortablezSandbox $job $job $output 'CaptureGuest.ps1' 1800
    $app=Get-Item -LiteralPath "$output\Program"
    if($app.Attributes -band [IO.FileAttributes]::ReparsePoint){throw 'Unexpected link in capture.'}
    $entry=Get-Content -LiteralPath "$output\entry.txt" -First 1
    if($entry -notmatch '^[a-zA-Z0-9 _.()+-]+\.exe$'){throw 'Unsupported file name in capture.'}
    & $Log "Captured $entry. Check the application folder, then build."
    [pscustomobject]@{Source=$app.FullName;Entry=$entry}
}finally{
    if((Split-Path -Parent $job) -eq $PSScriptRoot -and (Split-Path -Leaf $job) -match '^\.capture-[0-9a-f]{32}$'){
        Remove-PortablezTemporaryItem $job $Log -Tree
    }
}
