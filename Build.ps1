[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$Source,
    [string]$Entry,
    [ValidateSet('Auto','Standard','Electron','VSCode','Sumatra')][string]$Mode='Auto',
    [string]$Name,
    [switch]$InnoSandbox,
    [switch]$Audit,
    [switch]$AuditOnly,
    [string]$Platform,
    [scriptblock]$Log={param($message) Write-Host $message},
    [string]$Destination,
    [switch]$IgnoreLessons,
    [pscustomobject]$Proposal,
    [hashtable]$Facts=@{}
)
$ErrorActionPreference='Stop'
if($AuditOnly -or $Proposal){$Audit=$true}
$Facts.Clear()
$Facts.Symptom='Build'
$Facts.Stage='Setup'
$root=$PSScriptRoot
. "$root\src\Lessons.ps1"
. "$root\src\Inno.ps1"
. "$root\src\Profiles.ps1"
. "$root\src\Repair.ps1"
. "$root\src\Sandbox.ps1"
. "$root\src\Destination.ps1"
if(!$Platform){$Platform=$defaultPlatform}
if(!$Platform){throw 'Choose PortableApps tools in Portablez or pass -Platform with the folder containing PortableApps.comLauncher and 7-ZipPortable.'}
$Platform=(Get-Item -LiteralPath $Platform -Force).FullName
if(!$PSBoundParameters.ContainsKey('Destination')){$Destination=$Platform}
if(!$AuditOnly){
    if(!$Destination -or !(Test-Path -LiteralPath $Destination -PathType Container)){throw "Select an existing destination folder. $Destination"}
    $Destination=(Get-Item -LiteralPath $Destination -Force).FullName
    if($Destination -like '\\*'){throw 'Select a local drive. The portable launcher does not support network paths.'}
}
$pal="$Platform\PortableApps.comLauncher"
$compiler="$pal\App\NSIS\makensis.exe"
$launcher="$pal\Other\Source\PortableApps.comLauncher.nsi"
$seven="$Platform\7-ZipPortable\App\7-Zip64\7z.exe"
foreach($file in $compiler,$launcher,$seven){
    if(!(Test-Path -LiteralPath $file -PathType Leaf)){ throw "Missing PortableApps component: $file" }
}
$inputItem=Get-Item -LiteralPath $Source -Force
$Source=$inputItem.FullName
$work="$root\.build-$([guid]::NewGuid().ToString('N'))"
$package="$work\package"
$info="$package\App\AppInfo"
$payload="$package\App\Program"
function New-Folder($p){ [void][IO.Directory]::CreateDirectory($p) }
function Run-Tool($exe,[string[]]$arguments){
    $result=& $exe @arguments 2>&1
    if($LASTEXITCODE -ne 0){throw "$([IO.Path]::GetFileName($exe)) failed ($LASTEXITCODE). $($result | Select-Object -Last 8 | Out-String)"}
    $result
}
function Check-Tree($path){
    foreach($item in ([IO.DirectoryInfo]$path).EnumerateFileSystemInfos()){
        if($item.Attributes -band [IO.FileAttributes]::ReparsePoint){throw "Links are not supported: $item"}
        if($item -is [IO.DirectoryInfo]){Check-Tree $item.FullName}
    }
}
function Expand-Payload($archive,$to){
    $list=Run-Tool $seven @('l','-slt','-ba','-pPortablezNoPrompt','--',$archive)
    foreach($line in $list){
        if($line -match '^(Symbolic Link|Hard Link|Reparse Point) = .|^Attributes = .*l[rwx-]{9}|^Path = (?:[/\\]|.*:|(?:.*[/\\])?\.\.(?:[/\\]|$))'){
            throw "Unsupported archive path or link: $line"
        }
    }
    Run-Tool $seven @('x','-y','-aoa','-pPortablezNoPrompt',"-o$to",'--',$archive) | Out-Null
    Check-Tree $to
}
function Copy-Payload($from){
    Check-Tree $from
    New-Folder $payload
    foreach($item in Get-ChildItem -LiteralPath $from -Force){
        Copy-Item -LiteralPath $item.FullName -Destination $payload -Recurse -Force
    }
}
function Read-Source {
    if($inputItem.Attributes -band [IO.FileAttributes]::ReparsePoint){throw 'Select the actual source, not a link.'}
    $installer=Get-GuestInstaller $inputItem
    if($installer){
        if(!$InnoSandbox -and !$Audit){throw "$installer detected. Choose Build via Sandbox or add -InnoSandbox to run this installer inside an offline guest."}
        New-Folder "$work\input"
        New-Folder "$work\export"
        Copy-Item -LiteralPath $Source -Destination "$work\input\setup.exe"
        & $Log "Starting Windows Sandbox for $installer"
        Start-PortablezSandbox "$work\inno" "$work\input" "$work\export" 'InnoGuest.ps1' 240
        Check-Tree "$work\export"
        [IO.Directory]::Move("$work\export\Program",$payload)
        return "$installer (Sandbox)"
    }
    if($inputItem.PSIsContainer){
        if($work.StartsWith($Source.TrimEnd('\')+'\',[StringComparison]::OrdinalIgnoreCase)){throw 'Select only the application folder, outside the build directory.'}
        Copy-Payload $Source
        return 'Folder'
    }
    if($inputItem.Extension -eq '.msi'){
        $less="$root\lessmsi\lessmsi.exe"
        if([IO.File]::Exists("$root\lessmsi.txt")){$less=[IO.File]::ReadAllText("$root\lessmsi.txt").Trim()}
        if(![IO.File]::Exists($less)){throw 'MSI extraction requires lessmsi. See Quick guide or use Capture in Sandbox.'}
        New-Folder "$work\msi"
        Run-Tool $less @('x',$Source,"$work\msi\") | Out-Null
        Check-Tree "$work\msi"
        [IO.Directory]::Move("$work\msi\SourceDir",$payload)
        return 'MSI'
    }
    if($inputItem.Extension -notin '.exe','.zip','.7z'){throw 'Choose an EXE, MSI, ZIP, 7z or an application folder.'}
    Expand-Payload $Source "$work\outer"
    # Squirrel.Windows wraps a full NuGet package alongside its installer.
    if(Test-Path -LiteralPath "$work\outer\RELEASES"){
        $full=@(Get-ChildItem -LiteralPath "$work\outer" -File -Filter '*-full.nupkg')
        if($full.Count -eq 1){
            Expand-Payload $full[0].FullName "$work\nuget"
            $lib=@(Get-ChildItem -LiteralPath "$work\nuget\lib" -Directory -Filter 'net*')
            if($lib.Count -ne 1){throw 'Ambiguous Squirrel application payload. Use guided capture.'}
            [IO.Directory]::Move($lib[0].FullName,$payload)
            return 'Squirrel.Windows'
        }
    }
    # Electron Builder stores multiple architectures alongside installer plug-ins.
    foreach($arch in 'app-64.7z','app-x64.7z','app-32.7z','app-ia32.7z'){
        $nested=Join-Path "$work\outer" ('$PLUGINSDIR\'+$arch)
        if(Test-Path -LiteralPath $nested){
            & $Log "Unpacking nested $arch"
            Expand-Payload $nested $payload
            return $arch
        }
    }
    if(Test-Path -LiteralPath (Join-Path "$work\outer" '$PLUGINSDIR\app-arm64.7z')){throw 'Only an ARM64 build was found.'}
    [IO.Directory]::Move("$work\outer",$payload)
    return '7-Zip'
}
function Select-Entry {
    $choices=@(Get-ChildItem -LiteralPath $payload -Filter '*.exe' -Recurse -File | ForEach-Object {
        $relative=$_.FullName.Substring($payload.Length+1)
        if($relative -notmatch '(^|\\)\$' -and $_.BaseName -notmatch '^(unins|uninst|install(er)?$|setup|update(r)?$|crashpad|squirrel(?:setup|updater?)?$|elevate$)|_ExecutionStub$'){ $relative }
    })
    $Facts.Choices=@($choices | Where-Object {Test-PortablezEntry $_} | Select-Object -First 30)
    if(!$choices.Count){throw 'No application EXE found. Try Sandbox capture or use an extracted application folder.'}
    if($Entry){
        if($Entry -notin $choices){throw "Entry not found. Choices: $($choices -join ' | ')"}
        return ($choices -eq $Entry)[0]
    }
    if($choices.Count -gt 1 -and $kind -like '* (Sandbox)' -and (Test-Path -LiteralPath "$work\export\app-entry.txt" -PathType Leaf)){
        # Guest metadata is only a hint. Select an existing, filtered relative path.
        $hint=Get-Content -LiteralPath "$work\export\app-entry.txt" -First 1
        if($hint -in $choices){
            & $Log "Selected $hint from the installed app record in Sandbox"
            return ($choices -eq $hint)[0]
        }
    }
    if(!$inputItem.PSIsContainer){
        $match=@($choices | Where-Object {
            $baseName=[IO.Path]::GetFileNameWithoutExtension($_)
            $inputItem.BaseName -match ('^'+[regex]::Escape($baseName)+'([-_. ]|$)')
        })
        if($match.Count -eq 1){return $match[0]}
    }
    $manager=@($choices | Where-Object { [IO.Path]::GetFileName($_) -eq '7zFM.exe' })
    if($manager.Count -eq 1 -and (Test-Path -LiteralPath (Join-Path (Split-Path -LiteralPath "$payload\$($manager[0])") '7z.dll'))){return $manager[0]}
    $top=@($choices | Where-Object {$_ -notlike '*\*'})
    if($top.Count -eq 1){return $top[0]}
    # A jpackage MSI puts its own Java command-line tools below runtime\bin.
    $apps=@($choices | Where-Object {$_ -notmatch '(^|\\)(runtime|jre)\\bin\\[^\\]+\.exe$'})
    if($apps.Count -eq 1 -and $choices.Count -gt 1){
        $parent=Split-Path -LiteralPath "$payload\$($apps[0])"
        if((Test-Path -LiteralPath "$parent\runtime\bin\java.dll") -or (Test-Path -LiteralPath "$parent\jre\bin\java.dll")){return $apps[0]}
    }
    if($choices.Count -eq 1){return $choices[0]}
    $Facts.Symptom='Entry'
    throw "Choose the main EXE: $($choices -join ' | ')"
}
function Write-Config {
    $dir=[IO.Path]::GetDirectoryName($Entry)
    $working='%PAL:AppDir%\Program'
    if($dir){$working+="\$dir"}
    $argsLine=switch($Mode){
        Electron {'--user-data-dir="%PAL:DataDir%\UserData" --disk-cache-dir="%PAL:DataDir%\Cache"'}
        VSCode {'--user-data-dir="%PAL:DataDir%\UserData" --extensions-dir="%PAL:DataDir%\Extensions"'}
        Sumatra {'-appdata "%PAL:DataDir%\UserData"'}
    }
    $ini=@(
        '[Launch]',"ProgramExecutable=Program\$Entry","WorkingDirectory=$working",
        'DirectoryMoveOK=yes','SupportsUNC=no','SingleAppInstance=true','SinglePortableAppInstance=true',
        'WaitForProgram=true','WaitForOtherInstances=true','CleanTemp=false'
    )
    if($argsLine){$ini+="CommandLineArguments='$argsLine'"}
    $ini+=@('','[Environment]',
        'USERPROFILE=%PAL:DataDir%\Profile','HOME=%PAL:DataDir%\Profile',
        'HOMEDRIVE=%PAL:Drive%','HOMEPATH=%PAL:PackagePartialDir%\Data\Profile',
        'APPDATA=%PAL:DataDir%\Profile\AppData\Roaming','LOCALAPPDATA=%PAL:DataDir%\Profile\AppData\Local',
        'TEMP=%PAL:DataDir%\Temp','TMP=%PAL:DataDir%\Temp')
    if($stem -eq 'Obsidian' -and $Mode -eq 'Electron'){
        # Restore the host URL handler on exit, never import a machine-specific command.
        $ini+=@('','[Activate]','Registry=true','','[RegistryKeys]','-=HKCU\Software\Classes\obsidian')
        $ini+=@('','[FileWrite1]','Type=Replace','File=%PAL:DataDir%\UserData\obsidian.json',
            'Find=%PAL:LastDrive%%PAL:LastPackagePartialDir:DoubleBackslash%\\',
            'Replace=%PAL:Drive%%PAL:PackagePartialDir:DoubleBackslash%\\')
    }
    if($stem -eq '7zFM' -and $Mode -eq 'Standard' -and (Test-Path -LiteralPath "$folder\7z.dll")){
        $ini+=@('','[Activate]','Registry=true','','[RegistryKeys]','7zip_portable=HKCU\Software\7-Zip')
    }
    Get-PortablezProfile $stem $Mode $folder $ini | Set-Content -LiteralPath "$info\Launcher\$id.ini" -Encoding Ascii
    Copy-Item -LiteralPath "$root\src\Custom.nsh" -Destination "$info\Launcher"
    if(!$dir -and (Test-Path -LiteralPath "$folder\.install4j") -and (Test-Path -LiteralPath "$folder\jre\bin\java.exe")){
        Get-Content "$root\src\Install4j.nsh" | Add-Content -LiteralPath "$info\Launcher\Custom.nsh" -Encoding Ascii
    }
    @(
        '[Format]','Type=PortableApps.comFormat','Version=3.9','','[Details]',"Name=$Name Portable",
        "AppID=$id",'Publisher=Portablez local build','Category=Utilities',
        "Description=Personal portable build of $Name",'Language=English','','[License]','Shareable=false',
        '','[Version]',"PackageVersion=$version","DisplayVersion=$version",'','[Control]','Icons=1',"Start=$id.exe",
        "BaseAppID=%BASELAUNCHERPATH%\App\Program\$Entry"
    ) | Set-Content -LiteralPath "$info\appinfo.ini" -Encoding Ascii
    Add-Type -AssemblyName System.Drawing
    $icon=[Drawing.Icon]::ExtractAssociatedIcon($target)
    if(!$icon){$icon=[Drawing.SystemIcons]::Application.Clone()}
    $stream=[IO.File]::Create("$info\appicon.ico")
    try{$icon.Save($stream)}finally{$stream.Dispose();$icon.Dispose()}
}
try {
    New-Folder "$info\Launcher"
    New-Folder "$package\Data"
    New-Folder "$package\Other"
    & $Log "Reading $($inputItem.Name) without launching it"
    $Facts.Stage='Extract'
    if($inputItem.Attributes -band [IO.FileAttributes]::ReparsePoint){throw 'Select the actual source, not a link.'}
    if(!$inputItem.PSIsContainer){$Facts.Hash=Get-PortablezFingerprint $inputItem}
    $kind=Read-Source
    if($inputItem.PSIsContainer){$Facts.Hash=Get-PortablezFingerprint (Get-Item -LiteralPath $payload)}
    $Facts.Stage='Select'
    $lesson=$null
    if($Proposal){
        Assert-PortablezLesson $Proposal $Facts.Hash
        $lesson=$Proposal
    }elseif(!$IgnoreLessons -and !$Entry -and $Mode -eq 'Auto'){
        $lesson=Read-PortablezLesson "$root\Lessons" $Facts.Hash $Log
        if($lesson){$Facts.Reused=$true}
    }
    if($lesson){
        $Entry=$lesson.Entry
        $Mode=$lesson.Mode
        $Facts.Symptom=$lesson.Symptom
        & $Log "Applying lesson for this input: $Entry / $Mode / $($lesson.Fixes -join ', ')"
    }
    $Entry=Select-Entry
    $Facts.Entry=$Entry
    $Facts.Stage='Build'
    if($Entry -notmatch '^[a-zA-Z0-9 _.()+\\-]+$'){throw 'Use a simple ASCII executable path without INI metacharacters.'}
    $stem=[IO.Path]::GetFileNameWithoutExtension($Entry)
    $autoName=!$Name
    if($autoName){$Name=$stem}
    if($Name -notmatch '^[a-zA-Z0-9][a-zA-Z0-9 ._+-]{0,59}$'){throw 'Use a short package name starting with a letter or digit.'}
    $id=($Name -replace '[^a-zA-Z0-9]','')+'Portable'
    $dest=Join-Path $Destination $id
    if(!$AuditOnly -and ($autoName -or $Proposal) -and $Audit -and (Test-Path -LiteralPath $dest)){
        $prefix=$id.Substring(0,$id.Length-8)
        for($n=2;Test-Path -LiteralPath $dest;$n++){
            $id="$prefix${n}Portable"
            $dest=Join-Path $Destination $id
        }
        & $Log "Existing package preserved. Building $id separately."
    }
    if(!$AuditOnly -and (Test-Path -LiteralPath $dest)){throw "$id already exists. Choose another name to preserve its Data."}
    $target="$payload\$Entry"
    $folder=Split-Path -LiteralPath $target
    $runtimeHash=Add-PortablezRuntime $stem $folder
    if($Mode -eq 'Auto'){
        $Mode=if($stem -in 'Code','VSCodium','Code - Insiders'){'VSCode'}
        elseif($stem -match '^SumatraPDF(64)?$'){'Sumatra'}
        elseif((Test-Path -LiteralPath "$folder\resources\app.asar") -or (Test-Path -LiteralPath "$folder\resources\obsidian.asar") -or
            ((Test-Path -LiteralPath "$folder\chrome_100_percent.pak") -and ($kind -like 'app-*.7z' -or (Test-Path -LiteralPath "$folder\resources\app\package.json")))){'Electron'}
        else{'Standard'}
    }
    $v=[Diagnostics.FileVersionInfo]::GetVersionInfo($target)
    $Facts.Mode=$Mode
    $Facts.Fixes=@()
    $version=@($v.FileMajorPart,$v.FileMinorPart,$v.FileBuildPart,$v.FilePrivatePart) -join '.'
    & $Log "$Entry  /  $Mode  /  $version"
    if($stem -eq 'stremio-shell-ng'){
        & $Log 'Stremio needs WebView2. Use Quit in the system tray to exit. Offline tests cannot check the catalog or playback.'
    }
    Write-Config
    # PAL seeds a new profile only. Opening Zettlr's tutorial on first start
    # otherwise adds several links to the host's Windows Recent folder.
    if($stem -eq 'Zettlr' -and $version -eq '4.11.1.0' -and $Mode -eq 'Electron'){
        [void][IO.Directory]::CreateDirectory("$package\App\DefaultData\UserData")
        '{"version":"4.11.1"}' | Set-Content -LiteralPath "$package\App\DefaultData\UserData\config.json" -Encoding Ascii
    }
    if($stem -eq 'Tribler' -and (Test-Path -LiteralPath "$folder\tribler_source")){
        # Prevent Edge from preloading after the portable window closes.
        $browserData="$package\App\DefaultData\Profile\AppData\Local\Microsoft\Edge\User Data"
        [void][IO.Directory]::CreateDirectory($browserData)
        '{"startup_boost":{"enabled":false},"background_mode":{"enabled":false}}' | Set-Content -LiteralPath "$browserData\Local State" -Encoding Ascii
    }
    & $Log 'Compiling PortableApps.com Launcher'
    Run-Tool $compiler @('/V2',"/DPACKAGE=$package","/DNamePortable=$Name Portable","/DAppID=$id","/DVersion=$version",$launcher) | Out-Null
    if(!(Test-Path -LiteralPath "$package\$id.exe")){throw 'Compiler returned without a launcher.'}
    Copy-Item -LiteralPath "$pal\Other\Source\License.txt" -Destination "$package\Other\Launcher-License.txt"
    $receipt=[ordered]@{
        AppID=$id; Entry=$Entry; Mode=$Mode; Version=$version; Extractor=$kind
        Input=$inputItem.Name; InputSHA256=$Facts.Hash
        ProgramSHA256=(Get-FileHash -LiteralPath $target).Hash
        LauncherSHA256=(Get-FileHash -LiteralPath "$package\$id.exe").Hash
        CreatedUTC=[datetime]::UtcNow.ToString('o')
    }
    if($runtimeHash){$receipt['VCRuntimeSHA256']=$runtimeHash}
    if($lesson){
        $receipt['Lesson']=$lesson
        if($lesson.Steps){
            $Facts.Steps=$lesson.Steps
            & $Log "Learned Sandbox actions: $($lesson.Steps -join ' -> ')"
        }
        if($lesson.Rules){
            $Facts.Rules=$lesson.Rules
            & $Log "Learned launcher rules: $($lesson.Rules -join ', ')"
            Set-PortablezRules $lesson "$info\Launcher\$id.ini"
        }
        $receipt=[pscustomobject]$receipt
        foreach($fix in $lesson.Fixes){
            & $Log (Set-PortablezProfileFix $fix $receipt "$info\Launcher\$id.ini")
            $Facts.Fixes+=$fix
        }
    }
    $receipt | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath "$package\Other\Portablez.json" -Encoding UTF8
    if($Audit){
        $stage="$work\$id"
        [IO.Directory]::Move($package,$stage)
        $package=$stage
        $Facts.Stage='Audit'
        $reportDir=Invoke-PortablezChecks $package $Log $Facts
        $final=Get-Content -LiteralPath "$package\Other\Portablez.json" -Raw | ConvertFrom-Json
        $Facts.Passed=($final.Assessment -eq 'Pass')
        if($Facts.Passed){
            if($Facts.Symptom -eq 'Build' -and !$Proposal){$Facts.Symptom='Verified'}
            foreach($attempt in $final.Attempts){
                if($attempt.Repair -in 'WebView','GLib','Java','Tray','Electron' -and $attempt.Repair -notin $Facts.Fixes){
                    $Facts.Fixes+=$attempt.Repair
                }
            }
            if($Proposal){
                try{Save-PortablezLesson "$root\Lessons" $Facts $Log}
                catch{& $Log "Passed, but could not save the lesson. $_"}
            }
        }
        if($AuditOnly -or ($Proposal -and !$Facts.Passed)){
            Copy-Item -LiteralPath "$package\Other\Portablez.json" -Destination "$reportDir\build.json"
            Copy-Item -LiteralPath "$package\App\AppInfo\Launcher\$id.ini" -Destination "$reportDir\launcher.ini"
            return $reportDir
        }
    }
    $Facts.Stage='Publish'
    Publish-PortablezPackage $package $dest $Log
    & $Log "Built $dest\$id.exe"
} finally {
    if((Split-Path -Parent $work) -eq $root -and (Split-Path -Leaf $work) -match '^\.build-[0-9a-f]{32}$'){
        Remove-PortablezTemporaryItem $work $Log -Tree
    }
}
if($Audit){$reportDir}
$dest
