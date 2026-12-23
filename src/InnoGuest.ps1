# Never run a setup program outside the disposable guest.
$ErrorActionPreference='Stop'
if($env:USERNAME -ne 'WDAGUtilityAccount' -or $PSScriptRoot -ne 'C:\Tools' -or !(Test-Path C:\Output)){throw 'Sandbox only'}
try{
    Copy-Item -LiteralPath C:\Input\setup.exe -Destination C:\setup.exe
    . "$PSScriptRoot\Inno.ps1"
    $installer=Get-GuestInstaller (Get-Item C:\setup.exe)
    $options=switch($installer){
        'Inno Setup' {'/VERYSILENT /SUPPRESSMSGBOXES /NORESTART /SP- /NOICONS /DIR=C:\PZApp /TASKS=""'}
        'install4j' {'-q -dir C:\PZApp'}
        default {throw 'Unrecognized guest installer'}
    }
    "Running $installer in the offline guest" | Set-Content C:\Output\stage.txt
    $p=Start-Process C:\setup.exe -ArgumentList $options -PassThru -WindowStyle Hidden
    if(!$p.WaitForExit(150000)){throw "$installer did not finish within 150 seconds. Try guided capture."}
    if($p.ExitCode -ne 0){throw "$installer returned $($p.ExitCode). Try guided capture."}
    if(!(Test-Path -LiteralPath C:\PZApp)){throw 'The installer did not use the requested folder. Try guided capture.'}
    $uninstall='Software\Microsoft\Windows\CurrentVersion\Uninstall'
    $icons=Get-ItemProperty "HKCU:\$uninstall\*","HKLM:\$uninstall\*",'HKLM:\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*' -Name DisplayIcon -ErrorAction SilentlyContinue
    $hint=Get-PortablezDisplayEntry $icons.DisplayIcon
    if($hint){$hint | Set-Content -LiteralPath C:\Output\app-entry.txt -Encoding UTF8}
    'Exporting the application folder' | Set-Content C:\Output\stage.txt
    & robocopy.exe C:\PZApp C:\Output\Program /E /XJ /R:0 /W:0 /COPY:DAT /NP /NFL /NDL /XF unins???.exe unins???.dat unins???.msg
    if($LASTEXITCODE -ge 8){throw "Export failed with code $LASTEXITCODE"}
}catch{
    "$_" | Set-Content C:\Output\failure.txt
}finally{
    'done' | Set-Content C:\Output\done.txt
}
