# Run from Windows PowerShell with -NoProfile -STA. No installer or packaged app runs here.
$ErrorActionPreference='Stop'
$root=Split-Path -Parent $PSScriptRoot
$case='Probe'+[guid]::NewGuid().ToString('N').Substring(0,10)
$work="$PSScriptRoot\$case"
$pkg="$root\Packages\${case}Portable"
function Assert-True($value,$message){if(!$value){throw $message}}
function Expect-Error([scriptblock]$test,[string]$pattern){
    try{& $test | Out-Null}catch{if($_.Exception.Message -like $pattern){return};throw}
    throw "Expected $pattern"
}
if((Test-Path -LiteralPath $pkg) -or (Test-Path -LiteralPath $work)){throw 'Test collision'}
try{
    foreach($dir in $root,"$root\src",$PSScriptRoot){
        foreach($file in Get-ChildItem -LiteralPath $dir -Filter '*.ps1'){
            $errors=$null
            [void][Management.Automation.Language.Parser]::ParseFile($file.FullName,[ref]$null,[ref]$errors)
            if($errors){throw "$file $($errors[0].Message)"}
        }
    }
    & "$root\src\Studio.ps1" -SmokeTest
    [void][IO.Directory]::CreateDirectory("$root\Packages")
    New-Item -ItemType Directory -Path "$work\App files" | Out-Null
    . "$root\src\Sandbox.ps1"
    . "$root\src\Destination.ps1"
    Assert-True (Test-PortablezTools $defaultPlatform) 'Select PortableApps tools in Portablez before testing'
    Assert-True (!(Test-PortablezTools $work)) 'Accepted an empty tools folder'
    $cleanup=Get-Content -LiteralPath "$root\src\Sandbox.ps1" -Raw
    Assert-True ($cleanup -match 'ParentProcessId=' -and $cleanup -match '\$client\.CloseMainWindow\(\)' -and $cleanup -notmatch 'feedback|Stop-Process|taskkill') 'Only close our own client and confirm discard'
    foreach($guest in 'InnoGuest.ps1','CaptureGuest.ps1','AuditGuest.ps1'){
        $body=Get-Content -LiteralPath "$root\src\$guest" -Raw
        Assert-True ($body -match 'C:\\Output\\done\.txt' -and $body -notmatch '(?im)^\s*(shutdown(\.exe)?|Stop-Computer)\b') "$guest must signal completion and leave closing to the host"
    }
    . "$root\src\Inno.ps1"
    $icons=@('"C:\PZApp\stremio-shell-ng.exe",0','C:\Windows\notepad.exe,0')
    Assert-True ((Get-PortablezDisplayEntry $icons) -eq 'stremio-shell-ng.exe') 'Missed the main executable in the installed app record'
    Assert-True (!(Get-PortablezDisplayEntry ($icons+'C:\PZApp\Other.exe'))) 'Ambiguous app records must not choose a program'
    Assert-True (!(Get-PortablezDisplayEntry 'C:\PZApp\..\Other.exe')) 'Accepted an outside executable'
    Assert-True ((Get-PortablezDisplayEntry 'C:\PZApp\Media Tools\Player.exe,1') -eq 'Media Tools\Player.exe') 'Lost a nested path'
    $warnings=New-Object Collections.ArrayList
    $notice={param($text) [void]$warnings.Add($text)}
    $locked="$work\locked"
    [void][IO.Directory]::CreateDirectory($locked)
    $handle=[IO.File]::Create("$locked\busy")
    try{
        Expect-Error {
            try{throw 'Original build error'}finally{Remove-PortablezTemporaryItem $locked $notice -Tree}
        } 'Original build error'
        Assert-True ($warnings.Count -eq 1 -and $warnings[0] -like 'Cleanup warning*') 'Locked cleanup needs a separate warning'
        $warnings.Clear()
        $worker=[PowerShell]::Create()
        try{
            [void]$worker.AddScript({param($f) Start-Sleep -Milliseconds 350; $f.Dispose()}).AddArgument($handle)
            $pending=$worker.BeginInvoke()
            Remove-PortablezTemporaryItem $locked $notice -Tree
            [void]$worker.EndInvoke($pending)
        }finally{$worker.Dispose()}
        Assert-True (!(Test-Path -LiteralPath $locked) -and !$warnings.Count) 'Temporary lock did not clear on retry'
    }finally{$handle.Dispose()}
    . "$root\src\Profiles.ps1"
    Assert-True (!((Get-PortablezProfile 'stremio-shell-ng' Standard $work @('[Environment]')) -match 'WEBVIEW2')) 'Incomplete shell matched Stremio'
    foreach($name in 'stremio-runtime.exe','server.js'){New-Item -ItemType File -Path "$work\$name" | Out-Null}
    $shellProfile=Get-PortablezProfile 'stremio-shell-ng' Standard $work @('[Environment]')
    Assert-True ($shellProfile -contains 'WEBVIEW2_USER_DATA_FOLDER=%PAL:DataDir%\UserData') 'Stremio browser data not redirected'
    . "$root\src\Repair.ps1"
    $sample=[pscustomobject]@{Mode='Electron'}
    $observed=[pscustomobject]@{ObservedProtocols=@('customnotes')}
    $fix=Get-PortablezFix 'URL handler left behind' $observed $work $sample "$work\Custom Notes.exe" @('[Environment]')
    Assert-True ($fix -eq 'Protocol') 'Did not detect same-app URL registration'
    foreach($bad in 'http','https','file','shell','mailto','customnotes\subkey','unrelated'){
        $observed.ObservedProtocols=@($bad)
        $testName=if($bad -like 'custom*' -or $bad -eq 'unrelated'){'customnotes'}else{$bad}
        Assert-True (!(Get-PortablezFix 'URL handler left behind' $observed $work $sample "$work\$testName.exe" @('[Environment]'))) 'Unsafe handler repair'
    }
    Assert-True ((Get-PortablezFix 'GSettings registry changes' $null $work $sample "$work\App.exe" @('[Environment]')) -eq 'GLib') 'Missing GSettings rule'
    Assert-True (!(Get-PortablezFix 'GSettings registry changes' $null $work $sample "$work\App.exe" @('GSETTINGS_BACKEND=keyfile'))) 'Looping repair'
    Assert-True (!(Get-PortablezFix 'Pass' $null $work $sample "$work\App.exe" @('[Environment]'))) 'Changed a passing app'
    'Inno Setup Setup Data (6.7.0)' | Set-Content -LiteralPath "$work\setup.exe" -Encoding Ascii
    Expect-Error {& "$root\Build.ps1" -Source "$work\setup.exe"} '*-InnoSandbox*'
    $test=Get-PortablezProfile 'Standard Notes' Electron $work @('[Environment]','HOME=test')
    Assert-True ($test -contains '-=HKCU\Software\Classes\standardnotes') 'Missing URL handler isolation'
    $other=Get-PortablezProfile 'Other' Standard $work @('[Environment]','HOME=test')
    Assert-True ($other -notcontains '[RegistryKeys]') 'Profile used for unrelated app'
    [void][IO.Directory]::CreateDirectory("$work\tribler_source")
    $browser=Get-PortablezProfile 'Tribler' Standard $work @('[Environment]','HOME=test')
    Assert-True ($browser -match '^BROWSER=.*--user-data-dir=%PAL:DataDir%\\Profile\\AppData\\Local\\Microsoft\\Edge\\User Data.* %s &$') 'The local Tribler UI needs its own asynchronous browser'
    Assert-True (!($other -match '^BROWSER=')) 'Unrelated app inherited the Tribler browser'
    Assert-True ((Get-PortablezProfile 'Altair GraphQL Client' Electron $work @('[Environment]')) -contains '-=HKCU\Software\Classes\altair') 'Missing Altair protocol handling'
    Assert-True (!(Add-PortablezRuntime 'AFFiNE' $work)) 'Runtime copied for unrelated payload'
    Copy-Item -LiteralPath "$root\Portablez.exe" -Destination "$work\App files\SquirrelDisk.exe"
    Copy-Item -LiteralPath "$root\Portablez.exe" -Destination "$work\App files\Squirrel.exe"
    $probe=& "$root\Build.ps1" -Source "$work\App files" -Name $case -Destination "$root\Packages" -Log {param($s)}
    Assert-True ((Get-Content "$probe\Other\Portablez.json" -Raw|ConvertFrom-Json).Entry -eq 'SquirrelDisk.exe') 'Excluded a real Squirrel-prefixed application'
    if($probe -eq $pkg -and (Split-Path -Parent $pkg) -eq "$root\Packages"){Remove-Item -LiteralPath $pkg -Recurse -Force}
    Remove-Item -LiteralPath "$work\App files\Squirrel.exe","$work\App files\SquirrelDisk.exe"
    [void][IO.Directory]::CreateDirectory("$work\Java\.install4j")
    [void][IO.Directory]::CreateDirectory("$work\Java\jre\bin")
    Copy-Item -LiteralPath "$root\Portablez.exe" -Destination "$work\Java\OpenRocket.exe"
    Copy-Item -LiteralPath "$root\Portablez.exe" -Destination "$work\Java\jre\bin\java.exe"
    $probe=& "$root\Build.ps1" -Source "$work\Java" -Name $case -Destination "$root\Packages" -Log {param($s)}
    Assert-True ((Get-Content "$probe\App\AppInfo\Launcher\Custom.nsh" -Raw).Contains('PzJvmPath')) 'Missing JVM cache handling'
    if($probe -eq $pkg -and (Split-Path -Parent $pkg) -eq "$root\Packages"){Remove-Item -LiteralPath $pkg -Recurse -Force}
    Copy-Item -LiteralPath "$root\Portablez.exe" -Destination "$work\App files\A.exe"
    Copy-Item -LiteralPath "$root\Portablez.exe" -Destination "$work\App files\B.exe"
    $build=@{Source="$work\App files";Name=$case;Destination="$root\Packages";Log={param($s)}}
    Expect-Error { & "$root\Build.ps1" @build } '*Choose the main EXE*'
    Expect-Error { & "$root\Build.ps1" @build -Entry '..\B.exe' } '*Entry not found*'
    Expect-Error { & "$root\Build.ps1" -Source $build.Source -Entry 'B.exe' -Name '..\outside' } '*short package name*'
    Compress-Archive -LiteralPath "$work\App files" -DestinationPath "$work\case.zip"
    $build.Source="$work\case.zip"
    $build.Entry='App files\B.exe'
    $built=& "$root\Build.ps1" @build -Mode VSCode
    Assert-True ($built -eq $pkg) 'Unexpected output path'
    $settings=Get-Content -LiteralPath "$pkg\App\AppInfo\Launcher\${case}Portable.ini" -Raw
    foreach($required in 'ProgramExecutable=Program\App files\B.exe','--extensions-dir=','APPDATA=%PAL:DataDir%','TEMP=%PAL:DataDir%'){
        Assert-True ($settings.Contains($required)) "Missing $required"
    }
    Assert-True (!$settings.Contains($root)) 'Launcher configuration embeds the machine path'
    Assert-True (Test-Path -LiteralPath "$pkg\${case}Portable.exe") 'No launcher'
    $hook=Get-Content -LiteralPath "$pkg\App\AppInfo\Launcher\Custom.nsh" -Raw
    foreach($known in 'Downloads','Pictures','Documents','Music','Videos','Desktop'){
        Assert-True ($hook.Contains("\Profile\$known")) "Missing redirected $known directory"
    }
    foreach($exe in 'Standard Notes','OpenMarch','Tropy','Thorium','ente','AFFiNE'){
        $scheme=Get-PortablezProtocol $exe
        $profile=Get-PortablezProfile $exe Electron $work @('[Environment]','HOME=test')
        foreach($item in $scheme){
            Assert-True ($profile -contains "-=HKCU\Software\Classes\$item") "Missing handler protection for $exe"
        }
    }
    'keep' | Set-Content -LiteralPath "$pkg\Data\marker"
    Expect-Error {& "$root\Build.ps1" @build} '*already exists*'
    Assert-True ((Get-Content -LiteralPath "$pkg\Data\marker") -eq 'keep') 'Existing data changed'
    $custom="$work\Custom folder [test]"
    $menu="$work\PortableApps"
    [void][IO.Directory]::CreateDirectory($custom)
    [void][IO.Directory]::CreateDirectory($menu)
    $build.Destination="$work\not found"
    Expect-Error {& "$root\Build.ps1" @build} '*existing destination folder*'
    $build.Destination=$custom
    $customApp=& "$root\Build.ps1" @build
    Assert-True ($customApp -eq "$custom\${case}Portable") 'Wrong custom package location'
    Assert-True (Test-Path -LiteralPath "$customApp\${case}Portable.exe") 'Custom launcher missing'
    Expect-Error {& "$root\Build.ps1" @build} '*already exists*'
    $link=New-PortablezMenuLink $customApp $menu
    $linkInfo="$menu\$link\App\AppInfo"
    Assert-True (Test-Path -LiteralPath "$menu\$link\$link.exe") 'Missing menu link executable'
    Assert-True ([IO.File]::ReadAllText("$linkInfo\Target.txt") -eq "$customApp\${case}Portable.exe") 'Menu link bypasses launcher'
    $meta=Get-Content -LiteralPath "$linkInfo\appinfo.ini"
    Assert-True ($meta -contains "AppID=$link" -and $meta -contains "Start=$link.exe") 'Invalid menu link metadata'
    Expect-Error {New-PortablezMenuLink $customApp $menu} '*already exists*'
    # Exercise the real picker and Build handlers with a test folder and no modal prompt.
    & {
        . "$root\src\Studio.ps1" -SmokeTest
        $SmokeTest=$false
        function Pick-Folder {return $custom}
        function Offer-MenuEntry($package){$state.offered=$package}
        $click=[Windows.Controls.Button]::ClickEvent
        $ui.PickDestination.RaiseEvent([Windows.RoutedEventArgs]::new($click))
        Assert-True ($ui.Destination.Text -eq $custom) 'Destination selection failed'
        Select-Source $build.Source
        $ui.AppName.Text="Ui$case"
        $ui.Entry.Text=$build.Entry
        $ui.Verify.IsChecked=$false
        $ui.Build.RaiseEvent([Windows.RoutedEventArgs]::new($click))
        while($state.busy){[Windows.Forms.Application]::DoEvents();Start-Sleep -Milliseconds 100}
        Assert-True ($state.offered -eq "$custom\Ui${case}Portable" -and $state.output -eq $state.offered) "Wrong menu offer. $($ui.Log.Text)"
        $state.offered=$null
        $ui.Build.RaiseEvent([Windows.RoutedEventArgs]::new($click))
        while($state.busy){[Windows.Forms.Application]::DoEvents();Start-Sleep -Milliseconds 100}
        Assert-True (!$state.offered -and $ui.Log.Text -match 'already exists') 'Failed build offered a menu update'
    }
    foreach($name in 'ObsidianPortable','SevenZipPortable'){
        $dir="$root\Packages\$name"
        if(!(Test-Path -LiteralPath "$dir\Other\Portablez.json")){continue}
        $receipt=Get-Content -LiteralPath "$dir\Other\Portablez.json" -Raw | ConvertFrom-Json
        $latest=Get-ChildItem "$root\Reports\$name-*\report.json" | Sort-Object LastWriteTime -Descending | Select-Object -First 1
        $report=Get-Content -LiteralPath $latest.FullName -Raw | ConvertFrom-Json
        $hash=(Get-FileHash -LiteralPath "$dir\$name.exe").Hash
        $program=(Get-FileHash -LiteralPath "$dir\App\Program\$($receipt.Entry)").Hash
        Assert-True ($hash -eq $report.LauncherSHA256 -and $hash -eq $receipt.LauncherSHA256) "$name launcher mismatch"
        Assert-True ($program -eq $report.ProgramSHA256 -and $program -eq $receipt.ProgramSHA256) "$name program mismatch"
        Assert-True ($report.Runs.Count -eq 3 -and !($report.Runs | Where-Object ExitCode -ne 0)) "$name audit incomplete"
        Assert-True (!($report.Checks -match '= False')) "$name audit check failed"
        "$name binaries match the last audit"
    }
    & "$PSScriptRoot\Lessons.ps1"
    'pass' | Set-Content -LiteralPath "$PSScriptRoot\check.md"
    'Tests passed'
}catch{
    "fail: $_" | Set-Content -LiteralPath "$PSScriptRoot\check.md"
    throw
}finally{
    foreach($p in $work,$pkg){
        if(Test-Path -LiteralPath $p){
            $full=(Resolve-Path -LiteralPath $p).Path
            if($full -eq $p -and $full.StartsWith($root+'\') -and (Split-Path -Leaf $p) -match '^Probe[0-9a-f]{10}(Portable)?$'){
                Remove-Item -LiteralPath $full -Force -Recurse
            }
        }
    }
}
