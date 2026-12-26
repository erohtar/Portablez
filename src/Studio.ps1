param([string]$Source,[switch]$SmokeTest,[switch]$SandboxSmoke)
$ErrorActionPreference='Stop'
Add-Type -AssemblyName PresentationFramework,System.Windows.Forms
$root=Split-Path -Parent $PSScriptRoot
. "$PSScriptRoot\Review.ps1"
. "$PSScriptRoot\Inno.ps1"
. "$PSScriptRoot\Destination.ps1"
. "$PSScriptRoot\Assistant.ps1"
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
    $ui.Assist.Visibility='Collapsed'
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
    $ui.Form.IsEnabled=$ui.Retest.IsEnabled=$ui.Tools.IsEnabled=$ui.Learn.IsEnabled=!$on
    $ui.Build.IsEnabled=(!$on -and !!$state.source)
    $ui.Progress.Visibility=if($on){'Visible'}else{'Collapsed'}
}
function Start-JobUI($action,$settings){
    if($state.busy){return}
    Busy $true
    $ui.Assist.Visibility='Collapsed'
    if($action -ne 'Submit'){$ui.Result.Visibility='Collapsed'}
    $ui.State.Text="$action in progress"
    if($action -ne 'Submit' -and !$settings.Ask){$ui.Log.Clear()}
    if($action -eq 'Build'){
        if(!$settings.Ask){
            $state.settings=$settings.Clone()
            $state.facts=@{}
        }
        $settings.Facts=$state.facts
        $settings.Learn=$ui.Learn.SelectedItem.Content
    }
    if($action -eq 'Capture'){$state.facts=@{Stage='Capture';Symptom='Build'}}
    $state.action=$action
    $state.messages=[Collections.Concurrent.ConcurrentQueue[string]]::new()
    $state.job=[PowerShell]::Create()
    [void]$state.job.AddScript({
        param($root,$action,$settings,$messages)
        $ErrorActionPreference='Stop'
        . "$root\src\Assistant.ps1"
        $settings.Log={param($s) $messages.Enqueue([string]$s)}
        if($action -eq 'Submit'){return Submit-PortablezLesson $settings.Record $settings.Log}
        if($action -eq 'Build'){
            $facts=$settings.Facts
            $learn=$settings.Learn
            $settings.Remove('Learn')
            if($settings.Ask){
                $messages.Enqueue("Consulting $($settings.Ask) ...")
                $answer=Get-PortablezAdvice $settings.Ask $facts -WithScreenshot:([bool]$settings.ImageHash) -ImageHash $settings.ImageHash
                $settings.Remove('ImageHash')
                switch($answer.Action){
                    Capture {throw 'Assistant suggests Capture in Sandbox. Select the original offline installer and use the guided picker.'}
                    Tools {throw 'Assistant suggests checking PortableApps tools, lessmsi and Windows Sandbox. See Quick guide.'}
                    Review {throw 'No supported automatic change suggested. Review the evidence with the agent guide in Lessons.'}
                }
                $settings.Remove('Ask')
                $settings.Proposal=$answer.Lesson
                $settings.Audit=$true
                $messages.Enqueue('Testing the proposed lesson in a new build.')
            }
        }
        & "$root\$action.ps1" @settings
        if($action -eq 'Build' -and $facts.Passed -and !$settings.Proposal -and !$facts.Reused -and $learn -in 'Codex','Claude'){
            try{
                $messages.Enqueue("Asking $learn to record the verified settings ...")
                $answer=Get-PortablezAdvice $learn $facts
                Save-PortablezLesson "$root\Lessons" $facts $settings.Log $answer.Lesson
            }catch{$messages.Enqueue("Package passed. Lesson skipped. $_")}
        }
    }).AddArgument($root).AddArgument($action).AddArgument($settings).AddArgument($state.messages)
    $state.handle=$state.job.BeginInvoke()
    $timer.Start()
}
function Offer-PortablezHelp {
    $ui.AskCodex.IsEnabled=[bool](Find-PortablezCli Codex)
    $ui.AskClaude.IsEnabled=[bool](Find-PortablezCli Claude)
    $ui.Assist.Visibility='Visible'
    if($ui.AskCodex.IsEnabled -or $ui.AskClaude.IsEnabled){
        $ui.Log.AppendText("`r`nAsk an installed CLI to design a fix. Review the evidence before sending.`r`n")
    }else{$ui.Log.AppendText("`r`nFor assistance, install Codex CLI or Claude Code and reopen Portablez. See Quick guide.`r`n")}
    $ui.Log.ScrollToEnd()
}
function Confirm-PortablezAdvice($provider,$facts,$settings){
    $summary=(Get-PortablezQuestion $facts).Summary
    $message="Send this summary to $provider using your CLI account? Usage charges may apply.`n`n$summary`n`nPortablez can retry once in a fresh offline Sandbox and save a passing lesson locally. Sharing on GitHub requires separate approval."
    try{
        $path=Get-PortablezScreenshot $facts
        $bytes=[IO.File]::ReadAllBytes($path)
        $bitmap=[Windows.Media.Imaging.BitmapFrame]::Create([IO.MemoryStream]::new($bytes), 'None', 'OnLoad')
    }catch{
        return [Windows.MessageBox]::Show($window,$message,'Ask '+$provider+'?', 'YesNo','Question','No') -eq 'Yes'
    }
    $dialog=[Windows.Markup.XamlReader]::Parse(@'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" WindowStartupLocation="CenterOwner" Width="800" Height="650">
  <DockPanel Margin="16">
    <StackPanel DockPanel.Dock="Bottom">
      <CheckBox Name="Include" Margin="0,12" Content="Include this Sandbox screenshot and let the assistant design guest dialog actions"/>
      <StackPanel Orientation="Horizontal" HorizontalAlignment="Right">
        <Button Name="Send" Padding="18,5" Margin="0,0,8,0">Send</Button>
        <Button IsCancel="True" IsDefault="True" Padding="18,5">Cancel</Button>
      </StackPanel>
    </StackPanel>
    <ScrollViewer DockPanel.Dock="Top" MaxHeight="180" VerticalScrollBarVisibility="Auto" Margin="0,0,0,10">
      <TextBlock Name="Summary" TextWrapping="Wrap"/>
    </ScrollViewer>
    <Image Name="Preview" Stretch="Uniform"/>
  </DockPanel>
</Window>
'@)
    $dialog.Owner=$window
    $dialog.Title="Ask $provider"
    $dialog.FindName('Summary').Text=$message
    $dialog.FindName('Preview').Source=$bitmap
    $dialog.FindName('Send').Add_Click({$dialog.DialogResult=$true})
    if(!$dialog.ShowDialog()){return $false}
    if($dialog.FindName('Include').IsChecked){
        $settings.ImageHash=(Get-FileHash -InputStream ([IO.MemoryStream]::new($bytes))).Hash
    }
    return $true
}
function Ask-Portablez($provider){
    if(!(Find-PortablezCli $provider)){
        $ui.Log.AppendText("$provider CLI not found on PATH. See Quick guide.`r`n")
        $ui.Log.ScrollToEnd()
        return
    }
    $settings=$state.settings.Clone()
    if(!(Confirm-PortablezAdvice $provider $state.facts $settings)){return}
    $settings.Ask=$provider
    $ui.Verify.IsChecked=$true
    Start-JobUI Build $settings
}
function Offer-PortablezPR($record){
    $message="Submit this public pull request to erohtar/Portablez on GitHub?`n`n$($record | ConvertTo-Json)`n`nUses the signed-in gh account, creates a fork if needed, and adds one JSON file on a new branch. Choose No to keep the lesson local."
    if([Windows.MessageBox]::Show($window,$message,'Share verified lesson?', 'YesNo','Question','No') -eq 'Yes'){
        Start-JobUI Submit @{Record=$record}
    }
}
$timer=[Windows.Threading.DispatcherTimer]::new()
$timer.Interval=[TimeSpan]::FromMilliseconds(160)
$timer.Add_Tick({
    $s=''
    while($state.messages.TryDequeue([ref]$s)){$ui.Log.AppendText("$s`r`n"); $ui.Log.ScrollToEnd()}
    if(!$state.handle.IsCompleted){return}
    $timer.Stop()
    $share=$null
    try{
        $out=$state.job.EndInvoke($state.handle)
        Busy $false
        if($state.action -eq 'Submit'){
            $ui.State.Text='Pull request created'
            $ui.Log.AppendText("$($out[0])`r`n")
            $ui.Log.ScrollToEnd()
            return
        }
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
        if($state.action -eq 'Build' -and !$SmokeTest){
            if($state.facts.Saved){$share=$state.facts.Saved}
            elseif($state.facts.Passed -eq $false){Offer-PortablezHelp}
        }
        if($offer){Offer-MenuEntry ([string]$out[-1])}
    }catch{
        $msg=$_.Exception.GetBaseException().Message
        if($state.action -eq 'Submit'){
            $ui.State.Text='Lesson saved locally. Check GitHub before retrying.'
            $ui.Log.AppendText("$msg See Lessons\CONTEXT.md for manual submission.`r`n")
            $ui.Log.ScrollToEnd()
            return
        }
        if($msg -match 'Choose the main EXE: (.+)'){
            $ui.Entry.Items.Clear()
            foreach($item in ($Matches[1] -split ' \| ')){[void]$ui.Entry.Items.Add($item)}
            $ui.State.Text='Select the main EXE above, then build again.'
            $ui.Entry.IsDropDownOpen=$true
        }else{$ui.State.Text='Action stopped'}
        $ui.Log.AppendText($msg)
        $ui.Log.ScrollToEnd()
        if(!$SmokeTest -and $state.action -in 'Build','Capture'){
            if($state.action -eq 'Capture'){
                $state.settings=@{Source=$state.source;Destination=$ui.Destination.Text;Audit=$true}
            }
            if($state.facts.Passed){
                $ui.Log.AppendText("`r`nThe audit passed. Check the destination and package permissions.")
                return
            }
            $state.facts.Signals+=@(foreach($signal in 'lessmsi','PortableApps component','Sandbox is unavailable','Sandbox is active','No application EXE','already exists','destination folder','failed','timed out','not found','permission'){
                if($msg -match $signal){$signal}
            })
            Offer-PortablezHelp
        }
    }finally{$state.job.Dispose(); Busy $false}
    if($share){Offer-PortablezPR $share}
})
$ui.AskCodex.Add_Click({Ask-Portablez Codex})
$ui.AskClaude.Add_Click({Ask-Portablez Claude})
function Confirm-PortablezLearning($provider){
    $message="For this session, send executable names, profile, repair names and diagnostic categories to $provider after new builds pass Sandbox? CLI account usage charges may apply. Lessons are saved locally. GitHub submission is separate."
    [Windows.MessageBox]::Show($window,$message,'Learn on pass?', 'YesNo','Question','No') -eq 'Yes'
}
$ui.Learn.Add_SelectionChanged({
    $provider=$ui.Learn.SelectedItem.Content
    if($provider -notin 'Codex','Claude'){return}
    if(!(Find-PortablezCli $provider)){
        $ui.Learn.SelectedIndex=0
        $ui.State.Text="$provider CLI not found on PATH. See Quick guide."
        return
    }
    if(!(Confirm-PortablezLearning $provider)){$ui.Learn.SelectedIndex=0}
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
