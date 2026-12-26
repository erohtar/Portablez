# Only a fresh offline Windows Sandbox should run this script.
$ErrorActionPreference='Stop'
if($env:USERNAME -ne 'WDAGUtilityAccount' -or $PSScriptRoot -ne 'C:\Tools' -or !(Test-Path C:\Output)){throw 'Sandbox only'}
function Stage($s){Write-Host $s; $s | Set-Content C:\Output\stage.txt}
function Scan-Files($dir,$table,$prefix){
    try{$items=([IO.DirectoryInfo]$dir).GetFileSystemInfos()}catch{return}
    foreach($i in $items){
        if($i.Attributes -band [IO.FileAttributes]::ReparsePoint){continue}
        $key=$prefix+$i.Name
        if($i -is [IO.DirectoryInfo]){
            $table["$key\"]='directory'
            Scan-Files $i.FullName $table "$key\"
        }else{$table[$key]="$($i.Length) $($i.LastWriteTimeUtc.Ticks)"}
    }
}
function Snapshot {
    $t=@{}
    Scan-Files $env:USERPROFILE $t 'Profile\'
    $current=''
    foreach($line in (& reg.exe query HKCU\Software /s)){
        if($line -match '^HKEY_CURRENT_USER\\(.+)'){
            $current='HKCU\'+$Matches[1]
            $t[$current]=''
        }elseif($line -and $current){$t[$current]+=$line}
    }
    if($LASTEXITCODE){throw 'Registry snapshot failed'}
    $t
}
function Delta($a,$b){
    foreach($k in $b.Keys){if(!$a.ContainsKey($k) -or $a[$k] -cne $b[$k]){$k}}
    foreach($k in $a.Keys){if(!$b.ContainsKey($k)){"removed $k"}}
}
function AppProcesses($path){
    Get-Process -Name ([IO.Path]::GetFileNameWithoutExtension($path)) -ErrorAction SilentlyContinue | Where-Object {$_.Path -eq $path}
    if($path -like '*\novelWriter.exe'){
        # The native launcher waits for a bundled interpreter that owns the Qt windows.
        $python=Join-Path (Split-Path -LiteralPath $path) 'pythonw.exe'
        Get-Process -Name pythonw -ErrorAction SilentlyContinue | Where-Object {$_.Path -eq $python}
    }
}
function Window-Details($process){
    Add-Type -AssemblyName UIAutomationTypes,UIAutomationClient
    $element=[Windows.Automation.AutomationElement]::FromHandle($process.MainWindowHandle)
    $filter=[Windows.Automation.PropertyCondition]::new([Windows.Automation.AutomationElement]::ClassNameProperty,'Static')
    $detail=@($element.FindAll([Windows.Automation.TreeScope]::Children,$filter) | ForEach-Object {$_.Current.Name})
    if($element.Current.ClassName -eq '#32770'){
        $detail=@($element.FindAll([Windows.Automation.TreeScope]::Descendants,[Windows.Automation.Condition]::TrueCondition) |
            ForEach-Object {$_.Current.Name} | Where-Object {$_} | Select-Object -First 16)
    }
    [pscustomobject]@{Title=$process.MainWindowTitle;Class=$element.Current.ClassName;DialogText=$detail}
}
function Quit-TrayApp($shell,$label,$knownLast=$false,$owner=$null){
    # Guest only. Unknown applications must expose a visible Quit or Exit menu item.
    if(!('Portablez.GuestMouse' -as [type])){
        Add-Type -Namespace Portablez -Name GuestMouse -MemberDefinition @'
[System.Runtime.InteropServices.DllImport("user32.dll")] public static extern bool SetCursorPos(int x,int y);
[System.Runtime.InteropServices.DllImport("user32.dll")] public static extern void mouse_event(int f,int x,int y,int d,int p);
// A native popup can appear in UI Automation without any MenuItem children.
[System.Runtime.InteropServices.DllImport("user32.dll")] static extern IntPtr SendMessage(IntPtr w,int msg,IntPtr a,IntPtr b);
[System.Runtime.InteropServices.DllImport("user32.dll")] static extern int GetMenuItemCount(IntPtr menu);
[System.Runtime.InteropServices.DllImport("user32.dll",CharSet=System.Runtime.InteropServices.CharSet.Unicode)] static extern int GetMenuString(IntPtr menu,int index,System.Text.StringBuilder text,int size,int flags);
[System.Runtime.InteropServices.DllImport("user32.dll")] static extern bool PostMessage(IntPtr w,int msg,IntPtr a,IntPtr b);
public static bool SelectStremioQuit(IntPtr popup, IntPtr owner) {
    IntPtr menu=SendMessage(popup,0x1E1,IntPtr.Zero,IntPtr.Zero); // MN_GETHMENU
    for(int i=0;i<GetMenuItemCount(menu);i++){
        var text=new System.Text.StringBuilder(128);
        GetMenuString(menu,i,text,text.Capacity,0x400); // MF_BYPOSITION
        if(text.ToString().Replace("&","")!="Quit") continue;
        // Native Windows GUI dispatches menu actions by position and HMENU.
        // Dismiss the popup, then deliver Quit without depending on mouse focus.
        SendMessage(owner,0x1F,IntPtr.Zero,IntPtr.Zero); // WM_CANCELMODE
        return PostMessage(owner,0x126,(IntPtr)i,menu); // WM_MENUCOMMAND
    }
    return false;
}
'@
    }
    function Click-GuestIcon($element,$button){
        $b=$element.Current.BoundingRectangle
        if($b.IsEmpty -or $element.Current.IsOffscreen){throw 'Tray icon is not visible.'}
        [void][Portablez.GuestMouse]::SetCursorPos(($b.Left+$b.Width/2),($b.Top+$b.Height/2))
        Start-Sleep -Milliseconds 150
        [Portablez.GuestMouse]::mouse_event($button,0,0,0,0)
        [Portablez.GuestMouse]::mouse_event(($button*2),0,0,0,0)
        Start-Sleep -Milliseconds 550
    }
    $root=[Windows.Automation.AutomationElement]::RootElement
    foreach($attempt in 1..6){
        $items=foreach($top in $root.FindAll('Children',[Windows.Automation.Condition]::TrueCondition)){
            if($top.Current.ClassName -match 'Shell_TrayWnd|Overflow'){
                $top.FindAll('Descendants',[Windows.Automation.Condition]::TrueCondition)
            }
        }
        $items | ForEach-Object {"$($_.Current.Name) | $($_.Current.ClassName)"} | Add-Content C:\Output\tray.txt
        $icon=$items | Where-Object {$_.Current.Name -and $_.Current.Name.Trim() -in $label -and !$_.Current.IsOffscreen} | Select-Object -First 1
        if($icon){
            Click-GuestIcon $icon 8
            if(!$knownLast){
                $menu=[Windows.Automation.PropertyCondition]::new([Windows.Automation.AutomationElement]::ControlTypeProperty,[Windows.Automation.ControlType]::MenuItem)
                foreach($top in $root.FindAll('Children',[Windows.Automation.Condition]::TrueCondition)){
                    if($owner -and $top.Current.ProcessId -ne $owner.Id){continue}
                    if($owner -and $top.Current.ClassName -eq '#32768' -and [Portablez.GuestMouse]::SelectStremioQuit([IntPtr]$top.Current.NativeWindowHandle,$owner.MainWindowHandle)){
                        'Selected native Quit' | Add-Content C:\Output\tray.txt
                        return
                    }
                    if($top.Current.ClassName -notmatch 'Menu|#32768|Chrome_WidgetWin'){continue}
                    foreach($option in $top.FindAll('Descendants',$menu)){
                        if(!$option.Current.IsOffscreen -and $option.Current.Name -match '^&?(Exit|Quit)(\s|$)'){
                            Click-GuestIcon $option 2
                            return
                        }
                    }
                }
                throw 'Unable to identify a Quit command in the notification menu'
            }
            $shell.SendKeys('{END}')
            Start-Sleep -Milliseconds 250
            $shell.SendKeys('{ENTER}')
            return
        }
        $more=$items | Where-Object {$_.Current.Name -match 'hidden icons|Show hidden|overflow' -and !$_.Current.IsOffscreen} | Select-Object -First 1
        if($attempt -eq 6){throw "$label tray icon not found"}
        if($more -and $more.Current.Name -notmatch '^Hide '){Click-GuestIcon $more 2}
        Start-Sleep -Milliseconds 800
    }
}
function Measure-Run($label,$folder,$raw){
    Stage "$label - measuring profile and HKCU\Software"
    $target="$folder\App\Program\$($meta.Entry)"
    $stremio=$meta.Entry -eq 'stremio-shell-ng.exe' -and (Test-Path -LiteralPath "$folder\App\Program\stremio-runtime.exe") -and (Test-Path -LiteralPath "$folder\App\Program\server.js")
    if($stremio){
        # In the offline guest only, explicitly deny inbound connections before
        # the service listens. Multiple firewall prompts can hide the tray.
        foreach($exe in $target,"$folder\App\Program\stremio-runtime.exe"){
            New-NetFirewallRule -DisplayName "Portablez offline $label $([IO.Path]::GetFileName($exe))" -Direction Inbound -Action Block -Program $exe -Profile Any | Out-Null
        }
    }
    $start=if($raw){$target}else{"$folder\$($meta.AppID).exe"}
    $before=Snapshot
    $proc=Start-Process -FilePath $start -WorkingDirectory (Split-Path -LiteralPath $start) -PassThru
    $webUI=$target -like '*\Tribler.exe' -and (Test-Path -LiteralPath "$folder\App\Program\tribler_source")
    $until=[datetime]::UtcNow.AddSeconds(60)
    do{
        Start-Sleep -Milliseconds 400
        $window=AppProcesses $target | Where-Object MainWindowHandle -ne 0 | Select-Object -First 1
        if($webUI -and (AppProcesses $target)){
            $window=Get-Process -Name msedge -ErrorAction SilentlyContinue |
                Where-Object {$_.MainWindowHandle -and $_.MainWindowTitle -like 'Tribler - *Edge'} | Select-Object -First 1
        }
    }until($window -or [datetime]::UtcNow -gt $until -or ($proc.HasExited -and !(AppProcesses $target)))
    if(!$window){
        $running=@(AppProcesses $target).Count
        Add-Type -AssemblyName UIAutomationTypes,UIAutomationClient
        [Windows.Automation.AutomationElement]::RootElement.FindAll('Children',[Windows.Automation.Condition]::TrueCondition) |
            ForEach-Object {"$($_.Current.ProcessId) $($_.Current.Name) $($_.Current.ClassName)"} | Set-Content C:\Output\windows.txt
        Get-Process | Select-Object Id,Name,MainWindowTitle,Path | Export-Csv C:\Output\processes.csv -NoTypeInformation
        if(!$raw){Get-ChildItem "$folder\Data" -File -Recurse | Select-Object FullName,Length | Export-Csv C:\Output\data.csv -NoTypeInformation}
        $events=Get-WinEvent -FilterHashtable @{LogName='Application';Level=2;StartTime=(Get-Date).AddMinutes(-2)} -ErrorAction SilentlyContinue |
            Where-Object {$_.Message -match [regex]::Escape([IO.Path]::GetFileName($target))} |
            Select-Object -First 3 -ExpandProperty Message
        if(!$raw -and !$running -and $proc.HasExited){
            # Collect diagnostics only. Never count a failed wrapper as a valid run.
            $direct="C:\Raw\App\Program\$($meta.Entry)"
            # Keep a process handle even when the Windows loader exits immediately.
            $startInfo=[Diagnostics.ProcessStartInfo]::new($direct)
            $startInfo.WorkingDirectory=Split-Path -LiteralPath $direct
            $startInfo.UseShellExecute=$false
            $probe=[Diagnostics.Process]::Start($startInfo)
            [void]$probe.WaitForExit(12000)
            if($probe.HasExited){"Direct exit = $($probe.ExitCode)" | Add-Content C:\Output\runtime.txt}
            AppProcesses $direct | Select-Object Id,MainWindowTitle,Responding | Export-Csv C:\Output\direct.csv -NoTypeInformation
        }
        throw "$label - no window before exit or 60s deadline. App processes: $running. Launcher exited: $($proc.HasExited). $events"
    }
    # Some Electron startup windows are replaced before the editor is ready.
    if($target -like '*\Zettlr.exe'){
        Start-Sleep -Seconds 15
        $window=AppProcesses $target | Where-Object MainWindowHandle -ne 0 | Select-Object -First 1
        if(!$window){throw "$label - editor window never opened"}
    }else{Start-Sleep -Seconds 4}
    $window.Refresh()
    $title=$window.MainWindowTitle
    if($window.HasExited -or !$window.Responding -or !$window.MainWindowHandle){throw "$label - application window did not remain responsive"}
    $details=Window-Details $window
    if($details.Class -match 'Splash'){
        $deadline=[datetime]::UtcNow.AddSeconds(35)
        do{
            Start-Sleep -Milliseconds 650
            $main=AppProcesses $target | Where-Object MainWindowHandle -ne 0 | Select-Object -First 1
            if($main){
                $info=Window-Details $main
                if($info.Class -notmatch 'Splash' -and $main.Responding){
                    $window=$main
                    $details=$info
                    $title=$info.Title
                    break
                }
            }
        }while([datetime]::UtcNow -lt $deadline)
        if($details.Class -match 'Splash'){throw "$label - only a splash screen appeared"}
    }
    if($target -like '*\Anki.exe' -and $details.Class -eq 'NoCloseDiag' -and $details.Title -eq 'Anki'){
        $keys=New-Object -ComObject WScript.Shell
        if(!$keys.AppActivate($window.Id)){throw 'Cannot activate Anki language selection'}
        $keys.SendKeys('{ENTER}')
        Start-Sleep -Seconds 1
        $keys.SendKeys('y')
        Start-Sleep -Seconds 7
        $window.Refresh()
        $details=Window-Details $window
        $title=$details.Title
        if($details.Class -in 'NoCloseDiag','QMessageBox' -or !$window.Responding){throw 'Anki did not leave its language dialog'}
    }
    if($target -like '*\OpenRocket.exe' -and $details.Class -like 'SunAwt*'){
        Start-Sleep -Seconds 2
        $keys=New-Object -ComObject WScript.Shell
        if($keys.AppActivate('Welcome to OpenRocket')){
            $keys.SendKeys('%{F4}')
            Start-Sleep -Seconds 1
        }
        $window.Refresh()
        $details=Window-Details $window
        $title=$details.Title
    }
    $details | ConvertTo-Json | Set-Content "C:\Output\$label-window.json" -Encoding UTF8
    if($details.Class -eq '#32770' -and "$title $($details.DialogText -join ' ')" -match 'Could not find the WebView2 Runtime|Failed to Create WebView2 Environment|Failed to launch JVM|VCRUNTIME140\.dll|ERR_INTERNET_DISCONNECTED'){
        throw "$label - startup dependency error. See $label-window.json"
    }
    $vaultVisible=$window.MainWindowTitle -like '*Portablez Vault*'
    $during=Snapshot
    $close='Close window'
    if($target -like '*\novelWriter.exe' -and $window.Name -eq 'pythonw'){
        $shell=New-Object -ComObject WScript.Shell
        if(!$shell.AppActivate($window.Id)){throw "$label - could not activate novelWriter"}
        # Welcome, then the first-run release notes. Never dismiss an unknown error.
        foreach($i in 1,2){
            $popups=[Windows.Automation.AutomationElement]::RootElement.FindAll('Children',[Windows.Automation.Condition]::TrueCondition) |
                Where-Object {$_.Current.ProcessId -eq $window.Id}
            $popups | ForEach-Object {"$($_.Current.ClassName) $($_.Current.Name)"} | Add-Content C:\Output\novelwriter-windows.txt
            if($popups.Current.Name -match 'error|failed'){throw "$label - unexpected novelWriter dialog"}
            $shell.SendKeys('{ESC}')
            Start-Sleep -Milliseconds 900
        }
    }
    # Some desktop clients hide in the tray on WM_CLOSE. Ask the app to quit.
    if($webUI){
        # Decline networking in the disposable guest. Never grant access.
        $firewall=Get-Process PickerHost -ErrorAction SilentlyContinue | Where-Object MainWindowTitle -eq 'Windows Security' | Select-Object -First 1
        if($firewall){
            $panel=[Windows.Automation.AutomationElement]::FromHandle($firewall.MainWindowHandle)
            $options=$panel.FindAll('Descendants',[Windows.Automation.Condition]::TrueCondition)
            $options.Current.Name | Add-Content C:\Output\firewall.txt
            $cancel=$options | Where-Object {$_.Current.Name -eq 'Cancel' -and $_.Current.ControlType -eq [Windows.Automation.ControlType]::Button} | Select-Object -First 1
            if($cancel -and $options.Current.Name -match 'Tribler'){
                $cancel.GetCurrentPattern([Windows.Automation.InvokePattern]::Pattern).Invoke()
            }else{
                [void]$firewall.CloseMainWindow()
            }
            Start-Sleep -Seconds 1
        }
    }
    if($meta.Lesson.Steps -and !$stremio -and !$webUI){
        . "$PSScriptRoot\DialogGuest.ps1"
        Invoke-PortablezDialog $meta.Lesson.Steps $window $target $label $folder $raw
        $close='Guest actions: '+($meta.Lesson.Steps -join ' > ')
    }elseif($stremio){
        # Stremio hides on close. Select the actual Quit command in its native menu.
        if($details.Class -eq '#32770' -or $title -notlike 'Stremio*'){throw "$label - unexpected Stremio window: $title"}
        if(!(AppProcesses "$folder\App\Program\stremio-runtime.exe")){throw "$label - Stremio runtime missing"}
        $browser=Get-CimInstance Win32_Process -Filter "Name='msedgewebview2.exe' AND ParentProcessId=$($window.Id)"
        if(!$browser){throw "$label - Stremio WebView2 missing"}
        if(!$raw){
            $webData="$folder\Data\UserData\EBWebView"
            if($browser.CommandLine -notmatch ('--user-data-dir="?'+[regex]::Escape($webData)+'"?(?:\s|$)')){
                throw "$label - WebView2 is not using $webData"
            }
            "$label WebView2 data directory verified at $webData" | Add-Content C:\Output\runtime.txt
        }
        $shell=New-Object -ComObject WScript.Shell
        [void]$shell.AppActivate($window.Id)
        Quit-TrayApp $shell 'Stremio' -owner $window
        $close='Tray > Quit Stremio'
    }elseif($webUI){
        if(!(AppProcesses $target)){throw 'Tribler exited unexpectedly'}
        # The web client closes the local server through its own shutdown endpoint.
        $roaming=if($raw){$env:APPDATA}else{"$folder\Data\Profile\AppData\Roaming"}
        $config=Get-ChildItem -Path "$roaming\.Tribler\*\configuration.json" -File | Sort-Object LastWriteTime -Descending | Select-Object -First 1
        $api=(Get-Content -LiteralPath $config.FullName -Raw|ConvertFrom-Json).api
        $port=[int]$api.http_port_running
        if($port -lt 1 -or $port -gt 65535 -or !$api.key){throw 'Tribler did not publish its local endpoint'}
        $reply=Invoke-RestMethod -Method Put -Uri "http://127.0.0.1:$port/api/shutdown" -Headers @{'X-Api-Key'=$api.key} -TimeoutSec 8 -MaximumRedirection 0
        if(!$reply.shutdown){throw 'Tribler did not acknowledge shutdown'}
        if(!$window.HasExited -and !$window.CloseMainWindow()){throw 'Unable to close the Tribler web interface'}
        Start-Sleep -Seconds 2
        if(Get-Process msedge -ErrorAction SilentlyContinue | Where-Object MainWindowTitle -like 'Tribler - *Edge'){throw 'Tribler tab remained open'}
        $close='Tribler acknowledged shutdown and browser closed'
    }elseif(($meta.TryTray -or $meta.Mode -eq 'Electron' -or $target -match '\\(spotube|yaak-app-client)\.exe$' -or $details.Class -like 'Tauri*') -and $details.Class -ne '#32770'){
        $shell=New-Object -ComObject WScript.Shell
        if(!$shell.AppActivate($window.Id)){throw "$label - could not activate application for Quit"}
        Start-Sleep -Milliseconds 300
        if($target -match '\\(ente|Soranix)\.exe$'){
            $trayName=if($target -like '*\ente.exe'){'Ente Photos'}else{'Soranix'}
            Quit-TrayApp $shell $trayName $true
            $close="Tray > Quit $trayName"
        }elseif($meta.TryTray){
            $names=@($window.Name,$title,[Diagnostics.FileVersionInfo]::GetVersionInfo($target).ProductName) | Where-Object {$_}
            Quit-TrayApp $shell $names
            $close='Tray > Quit'
        }else{
            $shell.SendKeys('^q')
            $close='Ctrl+Q'
        }
    }
    # A tray Quit may destroy the window before the process finishes saving.
    if($close -eq 'Close window' -or ($close -eq 'Ctrl+Q' -and !$proc.WaitForExit(3000))){
        $window.Refresh()
        if(!$window.HasExited -and !$window.CloseMainWindow()){throw "$label - could not request a normal close."}
        $close='Close window'
    }
    if(!$proc.WaitForExit(8000)){
        $remaining=AppProcesses $target | Where-Object MainWindowHandle -ne 0 | Select-Object -First 1
        if($remaining -and $meta.Mode -eq 'Electron' -and $remaining.Responding -and $shell -and $shell.AppActivate($remaining.Id)){
            Start-Sleep -Milliseconds 400
            $shell.SendKeys('^q')
            $close='Ctrl+Q after startup'
        }
        if(!$proc.WaitForExit(17000)){
            Get-Process | Where-Object {$_.MainWindowHandle -or $_.Path -like "$folder\*"} |
                Select-Object Name,Id,MainWindowTitle | Export-Csv "C:\Output\$label-after-close.csv" -NoTypeInformation
            if($close -like 'Tray > Quit*'){throw "$label - still running after tray Quit."}
            throw "$label - still running after close. Check for a tray process or prompt."
        }
    }
    Start-Sleep -Seconds 2
    if(AppProcesses $target){throw "$label - residual application process found."}
    if($stremio -and (AppProcesses "$folder\App\Program\stremio-runtime.exe")){throw "$label - Stremio runtime remained open"}
    $after=Snapshot
    $open=@(Delta $before $during | Sort-Object)
    $left=@(Delta $before $after | Sort-Object)
    $data=@{}
    if(!$raw){Scan-Files "$folder\Data" $data ''}
    $files=@($data.Keys | Where-Object {($_ -notlike 'settings\*' -or $_ -like 'settings\*.reg') -and $_ -notlike '*\' -and $_ -notlike 'PortableApps.comLauncher*'} | Sort-Object)
    [pscustomobject]@{Run=$label;WindowTitle=$title;WindowClass=$details.Class;CloseMethod=$close;ExitCode=$proc.ExitCode;During=$open;After=$left;DataFiles=$files;TestVaultVisible=$vaultVisible}
}
try {
    Stage 'Preparing clean guest copies'
    $meta=Get-Content C:\Input\Other\Portablez.json -Raw | ConvertFrom-Json
    $hasWebView=Test-Path "${env:ProgramFiles(x86)}\Microsoft\EdgeWebView\Application\*\msedgewebview2.exe"
    "WebView2 present in guest = $hasWebView" | Set-Content C:\Output\runtime.txt
    "VC runtime present in guest system directory = $(Test-Path C:\Windows\System32\vcruntime140.dll)" | Add-Content C:\Output\runtime.txt
    $config=Get-Content "C:\Input\App\AppInfo\Launcher\$($meta.AppID).ini"
    if($hasWebView -and $config -match '^WEBVIEW2_USER_DATA_FOLDER='){
        $wv=Get-Item "${env:ProgramFiles(x86)}\Microsoft\EdgeWebView\Application\*\msedgewebview2.exe" |
            Sort-Object LastWriteTime -Descending | Select-Object -First 1
        $env:WEBVIEW2_BROWSER_EXECUTABLE_FOLDER=$wv.DirectoryName
        "Guest runtime for both launches = $($wv.DirectoryName)" | Add-Content C:\Output\runtime.txt
    }
    $first='C:\Portable test'
    $second='C:\Moved test'
    $raw='C:\Raw'
    New-Item -ItemType Directory -Path $first,$raw | Out-Null
    Copy-Item -LiteralPath C:\Input\App -Destination $first -Recurse
    Copy-Item -LiteralPath "C:\Input\$($meta.AppID).exe" -Destination $first
    Copy-Item -LiteralPath "$first\App" -Destination $raw -Recurse
    $a=Measure-Run 'Portable' $first $false
    $obsidian=$meta.Entry -eq 'Obsidian.exe' -and $meta.Mode -eq 'Electron'
    $notes=@()
    # Exercise learned registration backups with pre-existing guest values on relocation.
    $markers=@()
    foreach($line in $config){
        if($line -match '^-=HKCU\\Software\\([a-z0-9.-]+)$'){
            $markers+=@{Key="HKCU:\Software\$($Matches[1])";Name='PortablezMarker'}
        }elseif($line -match '^\d+=HKCU\\Software\\RegisteredApplications\\([a-z0-9 .-]+)$'){
            $markers+=@{Key='HKCU:\Software\RegisteredApplications';Name=$Matches[1]}
        }
    }
    foreach($marker in $markers){
        $notes+="First exit clean for $($marker.Key) $($marker.Name) = $($marker.Key.Replace('HKCU:','HKCU') -notin $a.After)"
        if(!(Test-Path -LiteralPath $marker.Key)){New-Item -Path $marker.Key | Out-Null}
        Set-ItemProperty -LiteralPath $marker.Key -Name $marker.Name -Value 'Portablez test registration'
    }
    # Test exactly what PAL was configured to restore, including newly detected handlers.
    $schemes=@(foreach($line in Get-Content "$first\App\AppInfo\Launcher\$($meta.AppID).ini"){
        if($line -match '^-=\s*HKCU\\Software\\Classes\\([a-z][a-z0-9.+-]{1,63})$'){$Matches[1]}
    })
    $observed=@(foreach($path in $a.After){
        if($path -notmatch '^HKCU\\Software\\Classes\\([a-z][a-z0-9.+-]{1,63})\\shell\\open\\command$'){continue}
        $scheme=$Matches[1]
        $rootKey="HKCU:\Software\Classes\$scheme"
        if('URL Protocol' -notin (Get-Item -LiteralPath $rootKey).GetValueNames()){continue}
        $cmd=(Get-Item -LiteralPath "$rootKey\shell\open\command").GetValue('')
        if($cmd -match ('^"'+[regex]::Escape("$first\App\Program\$($meta.Entry)")+'"(\s|$)')){$scheme}
    })
    $clean=$true
    $java=$config | Where-Object {$_ -match '^java_prefs=HKCU\\Software\\JavaSoft\\Prefs\\[a-z0-9/]+$'} | Select-Object -First 1
    if($java){
        $javaNode=$java.Substring('java_prefs=HKCU\'.Length)
        $hkcu=[Microsoft.Win32.Registry]::CurrentUser
        $notes+="Java preferences removed on first exit = $($null -eq $hkcu.OpenSubKey($javaNode))"
        $seed=$hkcu.CreateSubKey($javaNode)
        $seed.SetValue('PortablezMarker','Preserve')
        $seed.Dispose()
    }
    foreach($scheme in $schemes){
        $key="HKCU:\Software\Classes\$scheme\shell\open\command"
        if(Test-Path "HKCU:\Software\Classes\$scheme"){$clean=$false}
        New-Item -Path $key -Force | Out-Null
        Set-Item -LiteralPath $key -Value "Portablez test handler $scheme"
    }
    if($obsidian){
        $vault="$first\Data\Portablez Vault"
        New-Item -ItemType Directory -Path "$vault\.obsidian" -Force | Out-Null
        'Portablez relocation test' | Set-Content "$vault\Welcome.md"
        $settings=@{vaults=@{abcdef1234567890=@{path=$vault;ts=1700000000000;open=$true}}}
        [IO.File]::WriteAllText("$first\Data\UserData\obsidian.json",($settings | ConvertTo-Json -Depth 5 -Compress))
    }
    # A browser or shell extension can release the last handle after window close.
    for($retry=0;;$retry++){
        try{[IO.Directory]::Move($first,$second);break}
        catch [IO.IOException],[UnauthorizedAccessException]{
            if($retry -ge 12){
                $a.After | Set-Content C:\Output\first-exit.txt
                Get-Process | Select-Object Name,Id,MainWindowTitle | Export-Csv C:\Output\locks.csv -NoTypeInformation
                Get-CimInstance Win32_Process -Filter "Name='msedge.exe'" | ForEach-Object {$_.CommandLine -replace 'https?://\S+','[url]'} | Set-Content C:\Output\edge.txt
                throw
            }
            Start-Sleep -Seconds 1
        }
    }
    $b=Measure-Run 'Relocated' $second $false
    if($java){
        $seed=$hkcu.OpenSubKey($javaNode)
        $ok=$seed -and $seed.GetValue('PortablezMarker') -eq 'Preserve' -and $seed.ValueCount -eq 1
        if($seed){$seed.Dispose()}
        $notes+="Original Java settings restored = $ok"
        $notes+="Java preferences exported = $('settings\java_prefs.reg' -in $b.DataFiles)"
    }
    if($schemes){
        $restored=$true
        foreach($scheme in $schemes){
            $key="HKCU:\Software\Classes\$scheme\shell\open\command"
            $ok=(Test-Path $key) -and (Get-Item -LiteralPath $key).GetValue('') -eq "Portablez test handler $scheme"
            if(!$ok){$restored=$false}
            $notes+="Restored $scheme = $ok"
        }
        $notes+=@("URL registration absent after first exit = $clean","Original URL handler restored after second exit = $restored")
    }
    if($obsidian){
        $json=Get-Content -LiteralPath "$second\Data\UserData\obsidian.json" -Raw | ConvertFrom-Json
        $moved=$json.vaults.abcdef1234567890.path -eq "$second\Data\Portablez Vault"
        $notes+=@("Seeded vault path rewritten = $moved","Relocated vault visible in window title = $($b.TestVaultVisible)")
    }
    foreach($marker in $markers){
        $ok=(Get-Item -LiteralPath $marker.Key).GetValue($marker.Name) -eq 'Portablez test registration'
        $notes+="Restored $($marker.Key) $($marker.Name) = $ok"
    }
    $c=Measure-Run 'Raw' $raw $true
    $registrations=@()
    $changes=@($a.After)+@($c.After)
    if('HKCU\Software\RegisteredApplications' -in $changes){
        $key=Get-Item -LiteralPath 'HKCU:\Software\RegisteredApplications'
        $registrations=@(foreach($name in $key.GetValueNames()){
            if($key.GetValue($name) -match '^Software\\([a-z0-9.-]+)\\Capabilities$' -and
               "HKCU\Software\$($Matches[1])\Capabilities" -in $changes){$name}
        })
    }
    $checks=@($a,$b,$c)
    $retained=@($a.DataFiles | Where-Object {$_ -in $b.DataFiles})
    if($a.CloseMethod -eq 'Tray > Quit Stremio'){
        $notes+='Offline only. All three runs opened the shell, WebView2 and the runtime. Catalog and playback were not tested.'
        # WebView2 can exit without creating Preferences on an unused profile.
        $notes+='Verified the running WebView2 data directory in both package locations.'
        foreach($setting in 'Profile\AppData\Roaming\stremio\window-state.json','Profile\AppData\Roaming\stremio\stremio-server\server-settings.json','UserData\EBWebView\Local State','UserData\EBWebView\Default\Web Data'){
            $notes+="Retained $setting = $($setting -in $retained)"
        }
        $notes+="No Stremio paths after portable exits = $(!(@($a.After)+@($b.After) -match 'stremio'))"
        $notes+="Direct launch wrote Stremio settings to the profile = $('Profile\AppData\Roaming\stremio\window-state.json' -in $c.After)"
    }
    $verdict=if($checks.WindowClass -contains '#32770'){'Review startup dialog'}
        elseif($notes -match '= False'){'Review application checks'}
        elseif($a.ExitCode -or $b.ExitCode -or $c.ExitCode){'Review exit codes'}
        elseif($a.After.Count -or $b.After.Count){'Review profile or registry changes'}
        elseif(!$retained.Count){'No persistence evidence'}
        else{'No residual changes observed'}
    $report=[ordered]@{
        App=$meta.AppID;Version=$meta.Version;Mode=$meta.Mode;Verdict=$verdict
        ProgramSHA256=(Get-FileHash -LiteralPath "$second\App\Program\$($meta.Entry)").Hash
        LauncherSHA256=(Get-FileHash -LiteralPath "$second\$($meta.AppID).exe").Hash
        ConfigSHA256=(Get-FileHash -LiteralPath "$second\App\AppInfo\Launcher\$($meta.AppID).ini").Hash
        Runs=$checks; RetainedPaths=$retained; Checks=$notes; ObservedProtocols=$observed; Registrations=$registrations
    }
    if($meta.VCRuntimeSHA256){
        $bin=Split-Path -LiteralPath "$second\App\Program\$($meta.Entry)"
        $report['VCRuntimeSHA256']=(Get-FileHash -LiteralPath "$bin\vcruntime140.dll").Hash
    }
    if($meta.SiYuanScriptSHA256){
        $bin=Split-Path -LiteralPath "$second\App\Program\$($meta.Entry)"
        $report['SiYuanScriptSHA256']=(Get-FileHash -LiteralPath "$bin\resources\app\electron-dist\main.js").Hash
    }
    $report | ConvertTo-Json -Depth 6 | Set-Content C:\Output\report.json -Encoding UTF8
    @(
        "# $($meta.AppID) $($meta.Version) / $($meta.Mode)",'',"**$verdict**",'',
        '| Launch | Open changes | After exit | App files in Data | Exit code |',
        '| --- | ---: | ---: | ---: | ---: |'
        foreach($r in $checks){"| $($r.Run) | $($r.During.Count) | $($r.After.Count) | $($r.DataFiles.Count) | $($r.ExitCode) |"}
        '',"$($retained.Count) Data paths remained after relocation. A retained path alone does not prove settings were read.",''
        foreach($note in $notes){"- $note"}
        ''
        foreach($r in $checks){"- $($r.Run) window = $($r.WindowTitle) ($($r.WindowClass)), $($r.CloseMethod)"}
        ''
        'Fresh guest, networking disabled. Raw ran last with a separate application copy. An error dialog can return exit code zero.',
        'Snapshots compare readable profile paths, file sizes and timestamps, and HKCU\Software keys and values. Background Windows activity can contribute. Short-lived writes, links and unreadable paths can be missed. See report.json for all paths without registry value contents.'
        foreach($r in $checks){
            '',"## $($r.Run) after exit",''
            if(!$r.After.Count){'No differences observed.'}
            else{$r.After | Select-Object -First 50 | ForEach-Object {"    $_"}}
        }
    ) | Set-Content C:\Output\report.md -Encoding UTF8
} catch {
    "$_ at $($_.InvocationInfo.PositionMessage)" | Set-Content C:\Output\failure.txt
    try{
        # Isolated desktop only. Keep diagnostic evidence for invisible first-run prompts.
        Add-Type -AssemblyName System.Windows.Forms,System.Drawing
        $bounds=[Windows.Forms.Screen]::PrimaryScreen.Bounds
        $bitmap=[Drawing.Bitmap]::new($bounds.Width,$bounds.Height)
        $graphics=[Drawing.Graphics]::FromImage($bitmap)
        $graphics.CopyFromScreen(0,0,0,0,$bounds.Size)
        $bitmap.Save('C:\Output\failure.png',[Drawing.Imaging.ImageFormat]::Png)
        $graphics.Dispose()
        $bitmap.Dispose()
    }catch{}
} finally {
    'done' | Set-Content C:\Output\done.txt
}
