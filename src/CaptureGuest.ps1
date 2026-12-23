$ErrorActionPreference='Stop'
if($env:USERNAME -ne 'WDAGUtilityAccount' -or $PSScriptRoot -ne 'C:\Tools' -or !(Test-Path C:\Output)){throw 'Sandbox only'}
try {
    Add-Type -AssemblyName System.Windows.Forms
    $file=Get-ChildItem C:\Input -File | Select-Object -First 1
    Copy-Item -LiteralPath $file.FullName -Destination C:\
    'Complete the installer in Windows Sandbox. Leave the app closed.' | Set-Content C:\Output\stage.txt
    $proc=Start-Process -FilePath "C:\$($file.Name)" -PassThru -Wait
    if($proc.ExitCode -notin 0,3010){throw "Setup exited with $($proc.ExitCode)"}
    'Choose the installed main EXE in Sandbox. Its containing folder will be exported.' | Set-Content C:\Output\stage.txt
    $picker=New-Object Windows.Forms.OpenFileDialog
    $picker.Title='Portablez - choose the main EXE to export its entire folder'
    $picker.InitialDirectory=$env:ProgramFiles
    $picker.Filter='Applications|*.exe'
    if($picker.ShowDialog() -ne 'OK'){throw 'Capture cancelled.'}
    $chosen=Get-Item -LiteralPath $picker.FileName
    $folder=$chosen.DirectoryName
    if($folder -in 'C:\','C:\Users',$env:ProgramFiles,${env:ProgramFiles(x86)},$env:LOCALAPPDATA,$env:APPDATA,$env:USERPROFILE -or $folder -match '^C:\\(Windows|Input|Tools|Output)(\\|$)'){throw 'Choose an application-specific folder.'}
    'Copying application files' | Set-Content C:\Output\stage.txt
    & robocopy.exe $folder C:\Output\Program /E /XJ /R:0 /W:0 /COPY:DAT /NP /NFL /NDL
    if($LASTEXITCODE -ge 8){throw 'File export failed. Close the installed application before export.'}
    $chosen.Name | Set-Content C:\Output\entry.txt -Encoding UTF8
} catch {
    "$_" | Set-Content C:\Output\failure.txt
} finally {
    'done' | Set-Content C:\Output\done.txt
}
