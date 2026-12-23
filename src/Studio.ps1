param([string]$Source,[switch]$SmokeTest,[switch]$SandboxSmoke)
$ErrorActionPreference='Stop'
Add-Type -AssemblyName PresentationFramework,System.Windows.Forms
$root=Split-Path -Parent $PSScriptRoot
. "$PSScriptRoot\Review.ps1"
. "$PSScriptRoot\Inno.ps1"
. "$PSScriptRoot\Destination.ps1"
[xml]$markup=Get-Content -LiteralPath "$PSScriptRoot\Studio.xaml" -Raw
$window=[Windows.Markup.XamlReader]::Load([Xml.XmlNodeReader]::new($markup))
$window.Icon=[Windows.Media.Imaging.BitmapFrame]::Create([uri]"$PSScriptRoot\Portablez.ico")
$ui=@{}
foreach($node in $markup.SelectNodes('//*[@Name]')){$ui[$node.GetAttribute('Name')]=$window.FindName($node.GetAttribute('Name'))}
$state=@{source='';busy=$false;output='';job=$null}
$ui.Destination.Text=$defaultPlatform
if(!$defaultPlatform){
    $ui.State.Text='Choose PortableApps tools to get started'
    $ui.Log.Text='Select the trusted folder containing PortableApps.comLauncher and 7-ZipPortable. See Quick guide for download links.'
}
function Pick-Folder($description,$start,[bool]$allowNew=$false){
    $d=New-Object Windows.Forms.FolderBrowserDialog
    $d.Description=$description
    $d.SelectedPath=$start
    $d.ShowNewFolderButton=$allowNew
    try{if($d.ShowDialog() -eq 'OK'){$d.SelectedPath}}finally{$d.Dispose()}
}
function Select-PortablezTools {
    $folder=Pick-Folder 'Select the trusted folder containing PortableApps.comLauncher and 7-ZipPortable' $defaultPlatform
    if(!$folder){return $false}
    if(!(Test-PortablezTools $folder) -and (Test-PortablezTools "$folder\PortableApps")){$folder="$folder\PortableApps"}
    if(!(Test-PortablezTools $folder)){
        $ui.State.Text='PortableApps tools missing'
        $ui.Log.Text='Select the folder containing PortableApps.comLauncher and 7-ZipPortable. Quick guide has the requirements.'
        return $false
    }
    try{[IO.File]::WriteAllText($platformFile,$folder)}catch{$ui.State.Text='Cannot save PortableApps.txt';$ui.Log.Text=$_.Exception.Message;return $false}
    if(!$ui.Destination.Text -or $ui.Destination.Text -eq $defaultPlatform){$ui.Destination.Text=$folder}
    $script:defaultPlatform=$folder
    $ui.State.Text='PortableApps tools ready'
    $ui.Log.Text=$folder
    return $true
}
function Offer-MenuEntry($package){
    if(![IO.File]::Exists("$defaultPlatform\PortableApps.com\PortableAppsPlatform.exe")){return}
    $action=if((Split-Path -LiteralPath $package) -eq $defaultPlatform){
        'Start or refresh the PortableApps.com menu now? The platform can also discover this folder on its next scan.'
    }else{
        'Create a small launcher in PortableApps and refresh its menu? The app and its data will stay here. The link requires this path.'
    }
    $message="Package created in`r`n$package`r`n`r`n$action"
    if(!$ui.Verify.IsChecked){$message+="`r`n`r`nThis package has not been tested in Sandbox."}
    if([Windows.MessageBox]::Show($window,$message,'Add to PortableApps.com?', 'YesNo','Question','No') -eq 'Yes'){
        try{$note=Add-PortablezToMenu $package $defaultPlatform}
        catch{$note="Package saved. Menu update incomplete. $($_.Exception.Message)"}
        $ui.Log.AppendText("$note`r`n")
        $ui.Log.ScrollToEnd()
    }
}
function Select-Source($value){
    if(!$value -or $state.busy){return}
    if(!(Test-Path -LiteralPath $value)){$ui.State.Text='Source not found';return}
    $item=Get-Item -LiteralPath $value
    $state.source=$item.FullName
    $ui.Title.Text=$item.Name
    $ui.Path.Text=$ui.Path.ToolTip=$item.FullName
    $ui.Entry.Items.Clear()
    $ui.Entry.Text=''
    $ui.Build.IsEnabled=$true
    $ui.Capture.IsEnabled=(!$item.PSIsContainer -and $item.Extension -in '.exe','.msi')
    $ui.State.Text='Ready to build'
    $ui.Log.Text='Build once. Portablez checks launch, relocation and profile changes. Supported fixes are retested automatically in a fresh Sandbox.'
    $state.inno=$false
    $ui.Build.Content='Build package'
    try{$state.inno=Get-GuestInstaller $item}catch{$ui.Log.Text=$_.Exception.Message}
    if($state.inno){
        $ui.Build.Content='Build via Sandbox'
        $ui.Log.Text="$($state.inno) detected. Build runs setup inside an offline Sandbox with default options. Choose Capture in Sandbox for interactive setup."
    }
    $ui.Result.Visibility='Collapsed'
}
function Busy($on){
    $state.busy=$on
    $ui.Form.IsEnabled=$ui.Retest.IsEnabled=$ui.Tools.IsEnabled=!$on
    $ui.Build.IsEnabled=(!$on -and !!$state.source)
    $ui.Progress.Visibility=if($on){'Visible'}else{'Collapsed'}
}
function Start-JobUI($action,$settings){
    if($state.busy){return}
    Busy $true
    $ui.Result.Visibility='Collapsed'
    $ui.State.Text="$action in progress"
    $ui.Log.Clear()
    $state.action=$action
    $state.messages=[Collections.Concurrent.ConcurrentQueue[string]]::new()
    $state.job=[PowerShell]::Create()
    [void]$state.job.AddScript({
        param($file,$settings,$messages)
        $ErrorActionPreference='Stop'
        $settings.Log={param($s) $messages.Enqueue([string]$s)}
        & $file @settings
    }).AddArgument("$root\$action.ps1").AddArgument($settings).AddArgument($state.messages)
    $state.handle=$state.job.BeginInvoke()
    $timer.Start()
}
$timer=[Windows.Threading.DispatcherTimer]::new()
$timer.Interval=[TimeSpan]::FromMilliseconds(160)
$timer.Add_Tick({
    $s=''
    while($state.messages.TryDequeue([ref]$s)){$ui.Log.AppendText("$s`r`n"); $ui.Log.ScrollToEnd()}
    if(!$state.handle.IsCompleted){return}
    $timer.Stop()
    try{
        $out=$state.job.EndInvoke($state.handle)
        Busy $false
        $offer=($state.action -eq 'Build' -and !$SmokeTest -and !$ui.Verify.IsChecked)
        $ui.Result.Content='Show output'
        if($state.action -eq 'Capture'){
            Select-Source $out[0].Source
            $ui.Entry.Text=$out[0].Entry
            $ui.State.Text='Captured. Review the program folder before building.'
            $state.output=$out[0].Source
        }else{
            $state.output=[string]$out[0]
            $ui.State.Text='Package built. Runtime untested.'
            if(Test-Path -LiteralPath "$($state.output)\report.json"){
                $r=Get-Content -LiteralPath "$($state.output)\report.json" -Raw | ConvertFrom-Json
                $ui.State.Text=$r.Verdict
                if($state.action -eq 'Build'){
                    $receiptPath=if($out.Count -ge 2){"$($out[1])\Other\Portablez.json"}else{"$($state.output)\build.json"}
                    $receipt=Get-Content -LiteralPath $receiptPath -Raw | ConvertFrom-Json
                    $n=$receipt.Attempts.Count
                    $offer=(!$SmokeTest -and $out.Count -ge 2 -and $receipt.Assessment -eq 'Pass')
                    $ui.State.Text=if($receipt.Assessment -ne 'Pass'){"Needs review - $($receipt.Assessment)"}
                        elseif($n -gt 1){"Repaired and passed on attempt $n"}
                        else{'Passed the Sandbox checks on the first attempt'}
                }
                $ui.Result.Content='Compare paths'
                $ui.Log.AppendText("After exit    /    Portable  $($r.Runs[0].After.Count)    /    Moved  $($r.Runs[1].After.Count)    /    Raw  $($r.Runs[2].After.Count)`r`n")
                $ui.Log.ScrollToEnd()
            }
        }
        $ui.Result.Visibility='Visible'
        if($offer){Offer-MenuEntry ([string]$out[-1])}
    }catch{
        $msg=$_.Exception.GetBaseException().Message
        if($msg -match 'Choose the main EXE: (.+)'){
            $ui.Entry.Items.Clear()
            foreach($item in ($Matches[1] -split ' \| ')){[void]$ui.Entry.Items.Add($item)}
            $ui.State.Text='Select the main EXE above, then build again.'
            $ui.Entry.IsDropDownOpen=$true
        }else{$ui.State.Text='Action stopped'}
        $ui.Log.AppendText($msg)
        $ui.Log.ScrollToEnd()
    }finally{$state.job.Dispose(); Busy $false}
})
$ui.Browse.Add_Click({
    $dlg=New-Object Microsoft.Win32.OpenFileDialog
    $dlg.Filter='Installers and archives|*.exe;*.msi;*.zip;*.7z'
    if($dlg.ShowDialog($window)){Select-Source $dlg.FileName}
})
$ui.Folder.Add_Click({Select-Source (Pick-Folder 'Select the application folder' $root)})
$ui.PickDestination.Add_Click({
    $folder=Pick-Folder 'Choose the parent folder for your portable app' $ui.Destination.Text $true
    if($folder){$ui.Destination.Text=$folder}
})
$ui.Tools.Add_Click({[void](Select-PortablezTools)})
$ui.DefaultDestination.Add_Click({
    if($defaultPlatform -or (Select-PortablezTools)){$ui.Destination.Text=$defaultPlatform}
})
$ui.Drop.Add_PreviewDragOver({param($sender,$e)
    $e.Effects=if($e.Data.GetDataPresent([Windows.DataFormats]::FileDrop)){'Copy'}else{'None'}
    $e.Handled=$true
})
$ui.Drop.Add_PreviewDrop({param($sender,$e)
    $paths=$e.Data.GetData([Windows.DataFormats]::FileDrop)
    if($paths.Count -eq 1){Select-Source $paths[0]}else{$ui.State.Text='Drop one file or folder at a time.'}
    $e.Handled=$true
})
$ui.Packages.Add_Click({
    if(!$ui.Destination.Text -and !(Select-PortablezTools)){return}
    Start-Process explorer.exe -ArgumentList ('"'+$ui.Destination.Text+'"') -WindowStyle Normal
})
$ui.Reports.Add_Click({Show-AuditReview})
$ui.Guide.Add_Click({Start-Process notepad.exe -ArgumentList ('"'+$root+'\README.md"') -WindowStyle Normal})
$ui.Result.Add_Click({
    if($ui.Result.Content -eq 'Compare paths'){Show-AuditReview $state.output}
    else{Start-Process explorer.exe -ArgumentList ('"'+$state.output+'"') -WindowStyle Normal}
})
$ui.Build.Add_Click({
    if(!$defaultPlatform -and !(Select-PortablezTools)){return}
    Start-JobUI 'Build' @{Source=$state.source;Destination=$ui.Destination.Text;Entry=$ui.Entry.Text.Trim();Name=$ui.AppName.Text.Trim();Mode=$ui.Mode.SelectedItem.Content;Audit=[bool]$ui.Verify.IsChecked;InnoSandbox=[bool]$state.inno;AuditOnly=($SmokeTest -and $SandboxSmoke)}
})
$ui.Capture.Add_Click({Start-JobUI 'Capture' @{Source=$state.source}})
$ui.Retest.Add_Click({
    $dir=Pick-Folder 'Select a Portablez package to audit' $ui.Destination.Text
    if($dir){Start-JobUI 'Audit' @{Package=$dir}}
})
$window.Add_Closing({param($sender,$e)
    if($state.busy){$e.Cancel=$true;$ui.State.Text='Wait for the current action or close its Sandbox.'}
})
if($Source){Select-Source $Source}
if($SmokeTest){
    $window.Content.Measure([Windows.Size]::new(810,685))
    $window.Content.Arrange([Windows.Rect]::new(0,0,810,685))
    $window.Content.UpdateLayout()
    if(!$ui.Entry -or $ui.Mode.SelectedItem.Content -ne 'Auto' -or !$ui.Verify.IsChecked -or $ui.Destination.Text -ne $defaultPlatform){throw 'UI startup failed'}
    if($defaultPlatform){
        $ui.Destination.Text="$root\Packages"
        $ui.DefaultDestination.RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Button]::ClickEvent))
    }
    if($ui.Destination.Text -ne $defaultPlatform -or $ui.Destination.ActualWidth -lt 150){throw 'Destination control failed'}
    $report=Get-ChildItem -LiteralPath "$root\Reports" -Directory -Filter 'ObsidianPortable-*' -ErrorAction SilentlyContinue |
        Where-Object {Test-Path -LiteralPath "$($_.FullName)\report.json"} | Sort-Object Name -Descending | Select-Object -First 1
    if($report){Show-AuditReview $report.FullName}
    if($Source){
        if(!$ui.Build.IsEnabled){throw 'Source selection failed'}
        if($SandboxSmoke){
            $ui.Build.RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Button]::ClickEvent))
        }else{Start-JobUI 'Build' @{Source=$state.source;Destination="$root\Packages";Mode='Auto';Audit=$false}}
        while($state.busy){[Windows.Forms.Application]::DoEvents();Start-Sleep -Milliseconds 100}
        $ui.Log.Text
        $ui.State.Text
        if($SandboxSmoke -and $ui.State.Text -notmatch '^(Repaired and passed|Passed the Sandbox checks)'){throw 'Automatic build did not pass from Studio'}
    }
    'UI loaded'
    return
}
[void]$window.ShowDialog()
