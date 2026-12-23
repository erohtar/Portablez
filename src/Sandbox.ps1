function Remove-PortablezTemporaryItem($path,[scriptblock]$log,[switch]$Tree){
    # Sandbox folder mappings can outlive the guest's completion signal.
    # Cleanup must never replace the build result or the original exception.
    foreach($delay in 0,200,400,800,1600,3000){
        if($delay){Start-Sleep -Milliseconds $delay}
        try{
            if(!(Test-Path -LiteralPath $path -ErrorAction Stop)){return}
            if($Tree -and ((Get-Item -LiteralPath $path -Force).Attributes -band [IO.FileAttributes]::ReparsePoint)){
                throw 'Unexpected directory link'
            }
            Remove-Item -LiteralPath $path -Recurse:$Tree -Force -ErrorAction Stop
            return
        }catch{
            $reason=$_.Exception.Message
        }
    }
    & $log "Cleanup warning - temporary item still present at $path. $reason"
}
function Confirm-PortablezDiscard($clientId){
    Add-Type -AssemblyName UIAutomationTypes,UIAutomationClient
    $tree=[Windows.Automation.TreeScope]
    $element=[Windows.Automation.AutomationElement]
    $filter=[Windows.Automation.PropertyCondition]::new($element::ProcessIdProperty,[int]$clientId)
    foreach($dialog in $element::RootElement.FindAll($tree::Children,$filter)){
        $items=$dialog.FindAll($tree::Descendants,[Windows.Automation.Condition]::TrueCondition)
        if($items.Current.Name -match 'Are you sure you want to close Windows Sandbox\?.*discarded'){
            foreach($button in $items){
                if($button.Current.Name -eq 'OK' -and $button.Current.ClassName -eq 'Button'){
                    if(!$button.Current.NativeWindowHandle){return}
                    if(!('Portablez.Dialog' -as [type])){
                        Add-Type -Namespace Portablez -Name Dialog -MemberDefinition '[System.Runtime.InteropServices.DllImport("user32.dll")] public static extern bool PostMessage(IntPtr hwnd, uint msg, IntPtr w, IntPtr l);'
                    }
                    return [Portablez.Dialog]::PostMessage($button.Current.NativeWindowHandle,0xF5,[IntPtr]::Zero,[IntPtr]::Zero)
                }
            }
        }
    }
}
function Get-PortablezClient($launcher){
    # Only a direct child of the launcher for this .wsb file may be closed.
    $child=Get-CimInstance Win32_Process -Filter "Name='WindowsSandboxClient.exe' AND ParentProcessId=$($launcher.Id)" -Property ProcessId
    if($child -and @($child).Count -eq 1){
        $client=Get-Process -Id $child.ProcessId -ErrorAction SilentlyContinue
        if($client -and $client.Name -eq 'WindowsSandboxClient' -and $client.StartTime -ge $launcher.StartTime){return $client}
    }
}
function Close-PortablezSandbox($launcher,$client){
    Add-Type -AssemblyName UIAutomationTypes,UIAutomationClient
    $element=[Windows.Automation.AutomationElement]
    $sessionView=[Windows.Automation.PropertyCondition]::new($element::ClassNameProperty,'UIMainClass')
    $until=[DateTime]::UtcNow.AddSeconds(25)
    $requested=$false
    do{
        if(!$client){$client=Get-PortablezClient $launcher}
        if($client -and !$client.HasExited){
            $client.Refresh()
            if($requested){
                [void](Confirm-PortablezDiscard $client.Id)
            }elseif($client.MainWindowHandle -and !$client.HasExited){
                # Only close the connected desktop. Error dialogs can have the same title.
                $window=$element::FromHandle($client.MainWindowHandle)
                if($window.Current.ProcessId -eq $client.Id -and $window.FindFirst('Descendants',$sessionView)){
                    $requested=$client.CloseMainWindow()
                }
            }
        }
        if($launcher.HasExited -and (!$client -or $client.HasExited)){return}
        Start-Sleep -Milliseconds 250
    }while([DateTime]::UtcNow -lt $until)
    throw "Could not verify closure of Sandbox launcher $($launcher.Id) and its client $($client.Id)."
}
function Start-PortablezSandbox($job,$inputPath,$outputPath,$script,$timeout){
    $errors=$null
    [void][Management.Automation.Language.Parser]::ParseFile("$PSScriptRoot\$script",[ref]$null,[ref]$errors)
    if($errors){throw $errors[0].Message}
    if(Get-Process -Name vmmemSandbox,WindowsSandbox -ErrorAction SilentlyContinue){throw 'Another Sandbox is active. Wait for it to finish before starting a new test.'}
    function XmlText($value){[Security.SecurityElement]::Escape($value)}
    $wsb="$job.wsb"
    $sandbox="$env:SystemRoot\System32\WindowsSandbox.exe"
    if(!(Test-Path -LiteralPath $sandbox)){throw 'Windows Sandbox is unavailable.'}
    @"
<Configuration>
  <Networking>Disable</Networking>
  <ClipboardRedirection>Disable</ClipboardRedirection>
  <AudioInput>Disable</AudioInput>
  <PrinterRedirection>Disable</PrinterRedirection>
  <MappedFolders>
    <MappedFolder><HostFolder>$(XmlText $inputPath)</HostFolder><SandboxFolder>C:\Input</SandboxFolder><ReadOnly>true</ReadOnly></MappedFolder>
    <MappedFolder><HostFolder>$(XmlText $PSScriptRoot)</HostFolder><SandboxFolder>C:\Tools</SandboxFolder><ReadOnly>true</ReadOnly></MappedFolder>
    <MappedFolder><HostFolder>$(XmlText $outputPath)</HostFolder><SandboxFolder>C:\Output</SandboxFolder><ReadOnly>false</ReadOnly></MappedFolder>
  </MappedFolders>
  <LogonCommand><Command>powershell.exe -NoProfile -ExecutionPolicy Bypass -File C:\Tools\$script</Command></LogonCommand>
</Configuration>
"@ | Set-Content -LiteralPath $wsb -Encoding UTF8
    $p=$null
    $client=$null
    $finished=$false
    try {
        $p=Start-Process -FilePath $sandbox -ArgumentList ('"'+$wsb+'"') -PassThru -WindowStyle Normal
        $end=[DateTime]::UtcNow.AddSeconds($timeout)
        $last=''
        while(!(Test-Path -LiteralPath "$outputPath\done.txt")){
            Start-Sleep -Seconds 1
            if(!$client){$client=Get-PortablezClient $p}
            if(Test-Path -LiteralPath "$outputPath\stage.txt"){
                $message=Get-Content -LiteralPath "$outputPath\stage.txt" -First 1 -ErrorAction SilentlyContinue
                if($message -and $message -ne $last){ & $Log $message; $last=$message }
            }
            if([DateTime]::UtcNow -gt $end){throw "Sandbox timed out. Last stage: $last"}
            if($p.HasExited -and (!$client -or $client.HasExited) -and !(Test-Path -LiteralPath "$outputPath\done.txt")){throw "Sandbox stopped early. Check $outputPath"}
        }
        if(Test-Path -LiteralPath "$outputPath\failure.txt"){throw (Get-Content -LiteralPath "$outputPath\failure.txt" -Raw)}
        $finished=$true
    } finally {
        try{if($p){Close-PortablezSandbox $p $client}}
        catch{
            if($finished){throw}
            & $Log "Sandbox cleanup warning - $_"
        }finally{Remove-PortablezTemporaryItem $wsb $Log}
    }
}
