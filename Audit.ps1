[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$Package,
    [hashtable]$Attempt,
    [scriptblock]$Log={param($message) Write-Host $message}
)
$ErrorActionPreference='Stop'
. "$PSScriptRoot\src\Sandbox.ps1"
$folder=Get-Item -LiteralPath $Package
$id=$folder.Name
if($id -notmatch '^[a-zA-Z0-9]+Portable$' -or !(Test-Path -LiteralPath "$folder\Other\Portablez.json")){throw 'Choose a Portablez package folder.'}
$run="$PSScriptRoot\Reports\$id-$(Get-Date -Format yyyyMMdd-HHmmss-fff)"
New-Item -Path $run -ItemType Directory | Out-Null
if($null -ne $Attempt){$Attempt.Run=$run}
& $Log 'Starting offline Windows Sandbox. Wait for three launches.'
Start-PortablezSandbox $run $folder.FullName $run 'AuditGuest.ps1' 300
if(!(Test-Path -LiteralPath "$run\report.json")){throw "Missing audit report: $run"}
$result=Get-Content -LiteralPath "$run\report.json" -Raw | ConvertFrom-Json
& $Log "$($result.Verdict)  |  $run\report.md"
$run
