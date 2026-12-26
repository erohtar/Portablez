# Offline assistant/PR doubles. -Sandbox also tests one real guest retry and replay.
param([switch]$Sandbox)
$ErrorActionPreference='Stop'
$root=Split-Path -Parent $PSScriptRoot
. "$root\src\Assistant.ps1"
function Check($ok,$message){if(!$ok){throw $message}}
function Reject($test){
    try{& $test|Out-Null}catch{return}
    throw "Accepted an unsafe or invalid case $test"
}
$case='Lesson'+[guid]::NewGuid().ToString('N')
$work="$PSScriptRoot\$case"
$originalPath=$env:Path
$generated=$null
New-Item -Path $work -ItemType Directory | Out-Null
try{
    $facts=@{Hash='A'*64;Stage='Select';Symptom='Entry';Choices=@('private\Main.exe','Tool.exe');Fixes=@()}
    $summary=(Get-PortablezQuestion $facts).Summary
    Check ($summary -notmatch 'private|AAAA' -and $summary -match 'Main.exe') 'The prompt must use basenames only'
    Check ((Get-PortablezQuestion @{Stage='Extract'}).Summary -match '"Selected":-1') 'Empty list has a selection'
    $retry='{"Action":"Retry","Index":0,"Mode":"Standard","Fixes":["WebView"]}'
    # Pin both names to test doubles for this process only. Never consult a real account.
    foreach($cli in 'codex','claude'){
        @('@echo off','set /p prompt=','if not defined prompt exit /b 9',"echo $retry") |
            Set-Content -LiteralPath "$work\$cli.cmd" -Encoding Ascii
    }
    $env:Path="$work;$originalPath"
    foreach($cli in 'Codex','Claude'){
        Check ((Find-PortablezCli $cli) -eq "$work\$cli.cmd") 'Missing CLI double'
        $answer=Get-PortablezAdvice $cli $facts
        Check ($answer.Lesson.Entry -eq 'private\Main.exe' -and $answer.Lesson.Fixes[0] -eq 'WebView') 'Bad assistant selection'
    }
    & {
        function Invoke-PortablezCli {return $reply}
        foreach($reply in 'not JSON',($retry.Replace('0','9')),($retry.Replace('WebView','Runtime')),
            ($retry.Replace('WebView','WebView","WebView')),($retry.Replace('0','"0"')),
            ($retry.Replace('Standard','Unknown')),($retry.Replace('0','0,"command":"bad"'))){
            Reject {Get-PortablezAdvice Codex $facts}
        }
        $reply=$retry.Replace('Retry','Capture')
        Check ((Get-PortablezAdvice Claude $facts).Action -eq 'Capture') 'Missing guided fallback'
        $facts.Entry='private\Main.exe'
        $facts.Mode='Standard'
        $facts.Fixes=@('WebView')
        Reject {Save-PortablezLesson $work $facts {}}
        $facts.Passed=$true
        $reply=$retry.Replace('Retry','Remember')
        Check ((Get-PortablezAdvice Claude $facts).Lesson.Entry -eq $facts.Entry) 'Verified learn failed'
        $reply=$reply.Replace('Standard','Electron')
        Reject {Get-PortablezAdvice Claude $facts}
    }
    Save-PortablezLesson $work $facts {}
    Save-PortablezLesson $work $facts {}
    $record=Read-PortablezLesson $work $facts.Hash {}
    Check ($record.Mode -eq 'Standard') 'Local replay missing'
    Check (!(Read-PortablezLesson $work ('B'*64) {})) 'Matched another input'
    foreach($bad in '..\escape.exe','C:\private\bad.exe','\\remote\bad.exe',"x.exe#bad",'Program.exe/other.exe'){
        Reject {New-PortablezLesson $facts Standard $bad @()}
    }
    $record | ConvertTo-Json | Set-Content -LiteralPath "$work\$($facts.Hash).json"
    'invalid' | Set-Content -LiteralPath "$work\local\$($facts.Hash).json"
    Check ((Read-PortablezLesson $work $facts.Hash {}).Entry -eq $facts.Entry) 'Missing community fallback'
    & {
        $calls=[Collections.ArrayList]::new()
        function Invoke-PortablezGitHub($method,$endpoint,$data){
            [void]$calls.Add(@{Method=$method;Endpoint=$endpoint;Data=$data})
            switch -Wildcard ($endpoint){
                user {return @{login='contributor'}}
                '*/git/ref/heads/main' {return @{object=@{sha='b'*40}}}
                'repos/contributor/Portablez' {return @{parent=@{full_name=$parent}}}
                '*/pulls' {return @{html_url='https://github.com/erohtar/Portablez/pull/42'}}
            }
        }
        $parent='other/project'
        Reject {Submit-PortablezLesson $record {}}
        Check (!($calls | Where-Object Method -ne GET)) 'Wrote to an unrelated repository'
        $parent='erohtar/Portablez'
        $url=Submit-PortablezLesson $record {}
        Check ($url -like '*/pull/42') 'Missing PR URL'
        $put=@($calls | Where-Object Method -eq PUT)
        Check ($put.Count -eq 1 -and $put[0].Endpoint -eq "repos/contributor/Portablez/contents/Lessons/$($facts.Hash).json") 'Wrong PR files'
        Check ([Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($put[0].Data.content)) -ceq ($record | ConvertTo-Json)) 'Unexpected PR content'
        Check ($calls[-1].Data.base -eq 'main' -and $calls[-1].Data.head -eq ('contributor:'+$put[0].Data.branch)) 'Unexpected PR base or head'
    }
    . "$root\src\Repair.ps1"
    & {
        $sample=@{Hash='B'*64;Stage='Audit';Symptom='Exit';Choices=@('Example.exe');Entry='Example.exe';Mode='Standard';Fixes=@()}
        $sample.Screenshot="$work\failure.png"
        Reject {Get-PortablezScreenshot $sample}
        function Get-PortablezScreenshot {return "$work\failure.png"}
        [IO.File]::WriteAllBytes($sample.Screenshot,[byte[]](1,2,3))
        $reply='{"Action":"Retry","Index":0,"Mode":"Standard","Fixes":[],"Steps":["Close","Wait 1000","Click 500 575"]}'
        function Invoke-PortablezCli($name,$arguments,$body){
            if($name -eq 'Claude'){
                $image=($body|ConvertFrom-Json).message.content[0].source
                Check ($image.data -ceq 'AQID' -and $image.media_type -eq 'image/png') 'Bad Claude image'
                return (@{type='result';result=$reply}|ConvertTo-Json -Compress)
            }
            Check (($arguments -like '*--image*') -eq $expectImage) 'Incorrect screenshot consent'
            $reply
        }
        $expectImage=$false
        Reject {Get-PortablezAdvice Codex $sample}
        $expectImage=$true
        Reject {Get-PortablezAdvice Codex $sample -WithScreenshot -ImageHash ('A'*64)}
        foreach($cli in 'Codex','Claude'){
            $visual=(Get-PortablezAdvice $cli $sample -WithScreenshot).Lesson
            Check ($visual.Schema -eq 2 -and $visual.Steps[2] -eq 'Click 500 575') 'Missing generated steps'
        }
        foreach($bad in 'Key Win','Click 0 2','Click 1000 1','Quit --exec','Wait 6000','Close;exit','Click 20 30 '){
            Reject {Assert-PortablezSteps @($bad)}
        }
        Reject {Assert-PortablezSteps (@('Close')*13)}
        Reject {New-PortablezLesson $sample Standard Example.exe @('Tray') @('Close')}
        $expectImage=$false
        $sample.Steps=$visual.Steps
        $raw=@('HKCU\Software\Classes\example\shell\open\command','HKCU\Software\Classes\https\shell\open\command')
        $evidence=@{Runs=@(@{After=@('HKCU\Software\app.example.chat\Capabilities')},@{},@{After=$raw})
            Registrations=@('Example Chat','Unrelated');ObservedProtocols=@('example')}
        $sample.Observed=@(Get-PortablezRules $evidence $sample.Entry)
        Check (($sample.Observed -join ',') -ceq 'Capabilities app.example.chat,Class example,Registered Example Chat') 'Unsafe registration discovery'
        Check (!(Get-PortablezFix 'URL handler left behind' $evidence $work @{} "$work\Example.exe" @())) 'Incomplete single-handler retry'
        $reply='{"Action":"Retry","Index":0,"Mode":"Standard","Fixes":[],"Rules":["Class example","Capabilities app.example.chat","Registered Example Chat"]}'
        $learned=(Get-PortablezAdvice Codex $sample).Lesson
        $sample.Rules=$learned.Rules
        $sample.Passed=$true
        Save-PortablezLesson $work $sample {} $learned
        $saved=Read-PortablezLesson $work $sample.Hash {}
        Check ($saved.Schema -eq 2 -and $saved.Steps.Count -eq 3 -and $saved.Rules.Count -eq 3) 'Visual recipe did not round trip'
        $wrong=$saved.PSObject.Copy()
        $wrong.Steps=@('Key Enter')
        Reject {Save-PortablezLesson $work $sample {} $wrong}
        $wrong.Schema=1
        Reject {Assert-PortablezLesson $wrong $sample.Hash}
        $file="$work\rules.ini"
        '[Environment]'|Set-Content -LiteralPath $file
        Set-PortablezRules $saved $file
        Reject {Set-PortablezRules $saved $file}
        $lines=Get-Content -LiteralPath $file
        Check ($lines -contains '-=HKCU\Software\Classes\example' -and $lines -contains '1=HKCU\Software\RegisteredApplications\Example Chat') 'Missing launcher rules'
        $sample.Passed=$false
        $reply=$reply.Replace('Class example','Class example2')
        Reject {Get-PortablezAdvice Codex $sample}
        foreach($bad in 'Class https','Class example\shell','Registered Example\Other','Capabilities Microsoft.Windows','Class other'){
            Reject {New-PortablezLesson $sample Standard Example.exe @() $visual.Steps @($bad)}
        }
    }
    $ini="$work\profile.ini"
    '[Launch]','CommandLineArguments=placeholder','[Environment]','HOME=test' | Set-Content -LiteralPath $ini
    $meta=[pscustomobject]@{Mode='Electron'}
    foreach($fix in 'WebView','GLib','Java','Tray','Electron'){Set-PortablezProfileFix $fix $meta $ini|Out-Null}
    $lines=Get-Content -LiteralPath $ini
    Check ($meta.TryTray -and $lines -match '^WEBVIEW2_USER_DATA_FOLDER=' -and $lines -match '^JAVA_TOOL_OPTIONS=' -and
        $lines -contains 'GSETTINGS_BACKEND=keyfile' -and !($lines -match '^HOME=|^CommandLineArguments=')) 'Profile replay incomplete'
    $app="$work\app"
    [void][IO.Directory]::CreateDirectory($app)
    if($Sandbox){
        Check (!(Get-Process -Name WindowsSandbox,WindowsSandboxClient,vmmemSandbox -ErrorAction SilentlyContinue)) 'A Sandbox is in use'
        $code=@'
using System;
using System.IO;
using System.Windows.Forms;
class Fixture {
    [STAThread] static void Main() {
        if (Environment.UserName != "WDAGUtilityAccount") return;
        string dir = Path.Combine(Environment.GetEnvironmentVariable("APPDATA"), "LessonDemo");
        Directory.CreateDirectory(dir);
        File.WriteAllText(Path.Combine(dir, "state.txt"), "saved");
        Application.Run(new Form { Text = "LessonDemo" });
    }
}
'@
        Add-Type -TypeDefinition $code -ReferencedAssemblies System.Windows.Forms -OutputAssembly "$app\LessonDemo.exe" -OutputType WindowsApplication
    }else{Copy-Item -LiteralPath "$root\Portablez.exe" -Destination "$app\LessonDemo.exe"}
    Copy-Item -LiteralPath "$app\LessonDemo.exe" -Destination "$app\Tool.exe"
    $hash=Get-PortablezFingerprint (Get-Item -LiteralPath $app)
    $local="$root\Lessons\local\$hash.json"
    Check (!(Test-Path -LiteralPath $local) -and !(Test-Path -LiteralPath "$root\Lessons\$hash.json")) 'Fixture lesson collision'
    if($Sandbox){$generated=$local}
    & {
        . "$root\src\Studio.ps1" -SmokeTest
        $SmokeTest=$false
        function Confirm-PortablezLearning($provider){return $provider -eq 'Claude'}
        function Offer-PortablezPR($record){$state.offeredLesson=$record}
        function Wait-ForStudio {
            while($state.busy){[Windows.Forms.Application]::DoEvents();Start-Sleep -Milliseconds 100}
            $ui.Log.Text
        }
        Select-Source $app
        Start-JobUI Build @{Source=$app;AuditOnly=$true}
        Wait-ForStudio
        Check ($ui.Assist.Visibility -eq 'Visible' -and $state.facts.Symptom -eq 'Entry') 'Studio did not offer help for an ambiguous EXE'
        if($Sandbox){
            $settings=$state.settings.Clone()
            $settings.Ask='Codex'
            Start-JobUI Build $settings
            Wait-ForStudio
            Check ($state.offeredLesson.InputSHA256 -eq $hash -and $state.facts.Passed) 'No verified PR offer'
            Check (Test-Path -LiteralPath $local) 'No local lesson'
            Start-JobUI Build @{Source=$app;AuditOnly=$true}
            Wait-ForStudio
            Check ($state.facts.Reused -and $state.facts.Passed -and $state.facts.Entry -eq 'LessonDemo.exe') 'Replay did not pass'
            $state.offeredLesson=$null
            $ui.Learn.SelectedIndex=2
            Check ($ui.Learn.SelectedItem.Content -eq 'Claude') 'Learning consent failed'
            @('@echo off','echo {"Action":"Remember","Index":0,"Mode":"Standard","Fixes":[]}') |
                Set-Content -LiteralPath "$work\claude.cmd" -Encoding Ascii
            Start-JobUI Build @{Source=$app;Entry='LessonDemo.exe';AuditOnly=$true}
            Wait-ForStudio
            Check ($state.offeredLesson.InputSHA256 -eq $hash -and $state.offeredLesson.Symptom -eq 'Verified' -and
                $state.offeredLesson.Fixes.Count -eq 0) 'Learning after a successful build failed'
        }
    }
    'Lesson checks passed'
}finally{
    $env:Path=$originalPath
    if($generated -and $hash -match '^[A-F0-9]{64}$' -and $generated -eq "$root\Lessons\local\$hash.json" -and (Test-Path -LiteralPath $generated)){
        Remove-Item -LiteralPath $generated
    }
    if((Resolve-Path -LiteralPath $work).Path -eq "$root\tests\$case" -and $case -match '^Lesson[0-9a-f]{32}$'){
        Remove-Item -LiteralPath $work -Recurse -Force
    }
}
