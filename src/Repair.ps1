# Validate guest observations on the host before applying launcher changes.
function Test-PortablezVCRuntime($exe){
    $f=[IO.File]::OpenRead($exe)
    try{
        $reader=[IO.BinaryReader]::new($f)
        if($f.Length -lt 128 -or $reader.ReadUInt16() -ne 0x5a4d){return $false}
        $f.Position=60
        $offset=$reader.ReadUInt32()
        if($offset+6 -gt $f.Length){return $false}
        $f.Position=$offset
        if($reader.ReadUInt32() -ne 0x4550 -or $reader.ReadUInt16() -ne 0x8664){return $false}
        $tail=''
        while($f.Position -lt $f.Length){
            $s=$tail+[Text.Encoding]::ASCII.GetString($reader.ReadBytes(1MB))
            if($s.IndexOf("vcruntime140.dll`0",[StringComparison]::OrdinalIgnoreCase) -ge 0){return $true}
            $tail=$s.Substring([Math]::Max(0,$s.Length-17))
        }
        return $false
    }finally{$f.Dispose()}
}

function Get-PortablezAssessment($report,$meta,$ini){
    if(!$report){return 'Sandbox did not complete'}
    if($report.App -ne $meta.AppID -or $report.ProgramSHA256 -ne $meta.ProgramSHA256 -or
       $report.LauncherSHA256 -ne $meta.LauncherSHA256 -or $report.VCRuntimeSHA256 -ne $meta.VCRuntimeSHA256 -or
       $report.SiYuanScriptSHA256 -ne $meta.SiYuanScriptSHA256 -or
       $report.ConfigSHA256 -ne (Get-FileHash -LiteralPath $ini).Hash){return 'Package and Sandbox hashes differ'}
    if(($report.Runs.Run -join ',') -ne 'Portable,Relocated,Raw'){return 'Incomplete launch sequence'}
    foreach($run in $report.Runs){
        if(!$run.WindowClass -or $run.WindowClass -match 'Splash|^#32770$|^NoCloseDiag$|^QMessageBox$' -or $run.WindowTitle -match '^(Fatal Error|Error|Application Error)$' -or $run.ExitCode -ne 0){return "Startup dialog or bad exit during $($run.Run)"}
    }
    if($report.Checks -match '= False'){return 'Application restoration check failed'}
    if($meta.Lesson.Rules){
        $observed=@(Get-PortablezRules $report $meta.Entry)
        foreach($rule in $meta.Lesson.Rules){
            if($rule -notin $observed){return 'Registration not confirmed by the audit'}
        }
    }
    $wrapped=@($report.Runs[0..1].After)
    if($report.ObservedProtocols -or $wrapped -match '^HKCU\\Software\\Classes\\[^\\]+\\shell\\open\\command$'){return 'URL handler left behind'}
    if($wrapped -match '^HKCU\\Software\\GSettings\\'){return 'GSettings registry changes'}
    if($wrapped -match '^HKCU\\Software\\ej-technologies\\exe4j\\jvms2\\'){return 'install4j path cache left behind'}
    $stem=[IO.Path]::GetFileNameWithoutExtension($meta.Entry)
    $name=$stem -replace '[^a-z0-9]',''
    $pattern=if($name.Length -ge 4){[regex]::Escape($name)}else{'^$'}
    $raw=@($report.Runs[2].After | Where-Object {$_ -and $_ -notmatch '^(removed |HKCU\\Software\\(Microsoft|Classes\\Local Settings)\\)|\\(Microsoft|MicrosoftWindows|D3DSCache|Temp)\\|\\Intel\\ShaderCache\\|\\ntuser\.|\\Packages\\Microsoft\.'})
    foreach($path in $wrapped){
        if(!$path){continue}
        if(($path -replace '[^a-z0-9]','') -match $pattern -or $path -in $raw){return "Possible app residue - $path"}
    }
    $kept=@($report.RetainedPaths | Where-Object {$_ -and $_ -notmatch '^(Cache|Temp)\\|\\(Cache|GPUCache|Code Cache|Microsoft|Temp|ShaderCache)\\|^Profile\\\.dbus-keyrings\\'})
    if(!$kept.Count){return 'No retained application data observed'}
    if(!$raw.Count){return 'No distinct raw profile change observed'}
    'Pass'
}

function Get-PortablezFix($result,$report,$dir,$meta,$target,$lines){
    $bin=Split-Path -LiteralPath $target
    $stem=[IO.Path]::GetFileNameWithoutExtension($target)
    $runtime=Get-Content -LiteralPath "$dir\runtime.txt" -ErrorAction SilentlyContinue
    $failure=Get-Content -LiteralPath "$dir\failure.txt" -First 1 -ErrorAction SilentlyContinue
    $detail=Get-Content -LiteralPath "$dir\Portable-window.json" -Raw -ErrorAction SilentlyContinue
    if($result -eq 'Pass'){return}
    if($result -like 'Possible app residue*' -and $stem -eq 'SiYuan' -and !$meta.SiYuanScriptSHA256 -and
       'Profile\.config\siyuan\app.log' -in $report.Runs[0].After -and (Test-Path -LiteralPath "$bin\resources\app\electron-dist\main.js")){
        if((Get-FileHash -LiteralPath "$bin\resources\app\electron-dist\main.js").Hash -eq '3BDC7494FAD1794CAA66510513FE332514D07861089C9A45C6D6DD93D64B6CEE'){return 'SiYuanHome'}
    }
    if($result -like 'Possible app residue*' -and $stem -match '^[A-Za-z][A-Za-z0-9]{3,40}$' -and
        $lines -notcontains '[RegistryKeys]'){
        $javaKey='HKCU\Software\JavaSoft\Prefs\'+($stem -creplace '([A-Z])','/$1')
        if($javaKey -in $report.Runs[0].After -and ((Test-Path -LiteralPath "$bin\jre\bin\java.dll") -or
            (Test-Path -LiteralPath "$bin\runtime\bin\java.dll"))){return 'JavaPrefs'}
    }
    if($result -eq 'GSettings registry changes' -and !($lines -match '^GSETTINGS_BACKEND=|^XDG_CONFIG_HOME=')){return 'GLib'}
    if($result -eq 'URL handler left behind'){
        # A single scheme backup cannot restore a multi-class registration.
        if($report.ObservedProtocols.Count -gt 1 -or $report.Registrations){return}
        # Only an exact application-specific scheme, never arbitrary keys supplied by a guest.
        $name=$stem -replace '[^a-z0-9]',''
        if($name -match '^[a-z][a-z0-9]{3,47}$' -and $name -notmatch '^(https?|file|ftp[s]?|mailto|shell|tel|news|ms.*|windows.*|search.*|data|about|chrome|edge|javascript|powershell|cmd|steam|ssh|smb|sftp)$' -and
            $name -in $report.ObservedProtocols -and !($lines -contains '[RegistryKeys]')){return 'Protocol'}
    }
    if($result -notmatch '^Startup dialog|^Sandbox did not complete'){return}
    if($stem -eq 'Altair GraphQL Client' -and $detail -match 'ERR_INTERNET_DISCONNECTED' -and
       (Test-Path -LiteralPath "$bin\resources\app-update.yml") -and !$meta.OfflineUpdater){return 'OfflineUpdater'}
    if($runtime -contains 'VC runtime present in guest system directory = False' -and
        ($runtime -contains 'Direct exit = -1073741515' -or $detail -match 'vcruntime140\.dll') -and
        !(Test-Path -LiteralPath "$bin\vcruntime140.dll") -and (Test-PortablezVCRuntime $target)){return 'Runtime'}
    if($detail -match 'Failed to launch JVM|Java Virtual Machine' -and (Test-Path -LiteralPath "$bin\runtime\bin\java.dll") -and !($lines -match '^JAVA_TOOL_OPTIONS=')){return 'Java'}
    if($detail -match 'WebView2' -and $runtime -contains 'WebView2 present in guest = True' -and !($lines -match '^WEBVIEW2_USER_DATA_FOLDER=')){return 'WebView'}
    if($failure -match '^Portable - no window' -and $meta.Mode -eq 'Electron' -and $lines -match '^CommandLineArguments='){return 'Electron'}
    if($failure -match 'still running after close' -and !$meta.TryTray -and !$meta.Lesson.Steps -and $detail -notmatch 'NoCloseDiag|#32770|Splash|SunAwt'){return 'Tray'}
}

function Get-PortablezRules($report,$entry){
    if(!$report){return}
    $rules=@(foreach($path in (@($report.Runs[0].After)+@($report.Runs[2].After))){
        if($path -match '^HKCU\\Software\\Classes\\([a-z0-9.]+)\\shell\\open\\command$'){"Class $($Matches[1])"}
        if($path -match '^HKCU\\Software\\([a-z0-9.]+)\\Capabilities$'){"Capabilities $($Matches[1])"}
    })
    foreach($name in $report.ObservedProtocols){$rules+="Class $name"}
    foreach($name in $report.Registrations){$rules+="Registered $name"}
    $rules | Where-Object {Test-PortablezRule $_ $entry} | Sort-Object -Unique | Select-Object -First 12
}

function Set-PortablezRules($lesson,$ini){
    $lines=@(Get-Content -LiteralPath $ini)
    if($lines -contains '[RegistryKeys]' -or $lines -contains '[Activate]'){throw 'Existing registry profile requires manual review.'}
    $keys=@()
    $values=@()
    foreach($rule in $lesson.Rules){
        if(!(Test-PortablezRule $rule $lesson.Entry)){throw 'Unsafe launcher rule.'}
        $type,$name=$rule -split ' ',2
        switch($type){
            Class {$keys+="-=HKCU\Software\Classes\$name"}
            Capabilities {$keys+="-=HKCU\Software\$name"}
            Registered {$values+="$($values.Count+1)=HKCU\Software\RegisteredApplications\$name"}
        }
    }
    $lines+=@('','[Activate]','Registry=true')
    if($keys){$lines+=@('','[RegistryKeys]')+$keys}
    if($values){$lines+=@('','[RegistryValueBackupDelete]')+$values}
    $lines | Set-Content -LiteralPath $ini -Encoding Ascii
}

function Set-PortablezProfileFix($fix,$meta,$ini){
    $lines=Get-Content -LiteralPath $ini
    $envLines=@()
    switch($fix){
        Tray {
            $meta | Add-Member -Force NoteProperty TryTray $true
            return 'Retry with the application notification menu'
        }
        GLib {
            $envLines=@('GSETTINGS_BACKEND=keyfile','XDG_CONFIG_HOME=%PAL:DataDir%\UserData')
            $reason='Save GLib preferences in Data'
        }
        Java {
            $lines=$lines|Where-Object {$_ -notmatch '^(USERPROFILE|HOME|HOMEDRIVE|HOMEPATH)='}
            $envLines=@('JAVA_TOOL_OPTIONS=-Duser.home="%PAL:DataDir%\Profile"')
            $reason='Use the JVM home setting'
        }
        WebView {
            $envLines=@('WEBVIEW2_USER_DATA_FOLDER=%PAL:DataDir%\UserData')
            $reason='Redirect WebView2 data and use the guest runtime'
        }
        Electron {
            if($meta.Mode -ne 'Electron'){throw 'Electron fix requires the Electron profile.'}
            $lines=$lines | Where-Object {$_ -notmatch '^CommandLineArguments='}
            $reason='Retry Electron with redirected profile only'
        }
        default {throw 'Unsupported profile fix'}
    }
    foreach($line in $envLines){
        $key=$line.Split('=')[0]
        if(!($lines -match "^$key=")){$lines=$lines|ForEach-Object {$_;if($_ -eq '[Environment]'){$line}}}
    }
    $lines | Set-Content -LiteralPath $ini -Encoding Ascii
    $reason
}

function Invoke-PortablezChecks($packagePath,$log,$facts){
    $root=Split-Path -Parent $PSScriptRoot
    $receipt="$packagePath\Other\Portablez.json"
    $meta=Get-Content -LiteralPath $receipt -Raw | ConvertFrom-Json
    $target="$packagePath\App\Program\$($meta.Entry)"
    $ini="$packagePath\App\AppInfo\Launcher\$($meta.AppID).ini"
    $history=@()
    $fixes=@()
    for($round=1;$round -le 4;$round++){
        $attempt=@{}
        $report=$null
        $failure=''
        & $log "Sandbox test $round of 4"
        try{
            $dir=& "$root\Audit.ps1" -Package $packagePath -Attempt $attempt -Log $log
            $report=Get-Content -LiteralPath "$dir\report.json" -Raw | ConvertFrom-Json
        }catch{
            $dir=$attempt.Run
            if(!$dir -or !(Test-Path -LiteralPath "$dir\failure.txt")){throw}
            $failure=($_.Exception.Message -split '[\r\n]')[0]
        }
        $lines=Get-Content -LiteralPath $ini
        $result=Get-PortablezAssessment $report $meta $ini
        $fix=Get-PortablezFix $result $report $dir $meta $target $lines
        if(!$fix -or $round -eq 4 -or $fix -in $fixes){$fix=$null}
        $history+=[pscustomobject]@{Attempt=$round;Run=(Split-Path -Leaf $dir);Result=$result;Failure=$failure;Repair=$fix}
        ConvertTo-Json -InputObject $history | Set-Content -LiteralPath "$dir\attempts.json" -Encoding UTF8
        & $log "$result $failure"
        if($facts -and $result -ne 'Pass'){
            $facts.Symptom=switch -Regex ("$result $failure"){
                'still running|after close|close request|could not close|normal close|tray icon|guest action' {'Exit';break}
                'residue|left behind|registry changes|restoration' {'Residue';break}
                'retained|raw profile' {'Storage';break}
                default {'Startup'}
            }
            $facts.Tried=@($fixes)
            $facts.Observed=@(($facts.Observed + @(Get-PortablezRules $report $meta.Entry)) | Sort-Object -Unique | Select-Object -First 12)
            $facts.Screenshot=$null
            if([IO.File]::Exists("$dir\failure.png")){$facts.Screenshot="$dir\failure.png"}
            $diagnostic="$result $failure "+(Get-Content -LiteralPath "$dir\Portable-window.json" -Raw -ErrorAction SilentlyContinue)
            $facts.Signals=@(foreach($signal in 'WebView2','JVM','Java','VCRUNTIME140','GSettings','URL handler','no window','startup dialog','still running','normal close','tray icon','timed out','offline','exit command failed','outside target','lost app focus','close blocked'){
                if($diagnostic -match $signal){$signal}
            })
        }
        if(!$fix){
            if(!$report){throw "No further safe automatic fix. $failure  Evidence in $dir"}
            $meta | Add-Member -Force NoteProperty Attempts $history
            $meta | Add-Member -Force NoteProperty Assessment $result
            $meta | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath $receipt -Encoding UTF8
            return $dir
        }
        $fixes+=$fix
        $envLines=@()
        switch($fix){
            OfflineUpdater {
                # Altair checks for this manifest before starting electron-updater.
                $manifest=Join-Path (Split-Path -LiteralPath $target) 'resources\app-update.yml'
                [IO.File]::Move($manifest,"$packagePath\Other\app-update.yml")
                $meta | Add-Member -Force NoteProperty OfflineUpdater $true
                $meta | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath $receipt -Encoding UTF8
                $reason='Preserved the Altair update manifest in Other to disable in-place updates'
            }
            SiYuanHome {
                # The packaged, unpacked JS asks the OS for the real home directory.
                # Keep the original default for the raw run. Never patch a signed executable.
                $js=Join-Path (Split-Path -LiteralPath $target) 'resources\app\electron-dist\main.js'
                $original=[IO.File]::ReadAllText($js)
                $find='external_electron_namespaceObject.app.getPath("home"), ".config", "siyuan"'
                if([regex]::Matches($original,[regex]::Escape($find)).Count -ne 1){throw 'Unexpected SiYuan configuration'}
                [IO.File]::WriteAllText($js,$original.Replace($find,'process.env.PORTABLEZ_HOME || '+$find))
                $meta | Add-Member -Force NoteProperty SiYuanScriptSHA256 (Get-FileHash -LiteralPath $js).Hash
                $meta | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath $receipt -Encoding UTF8
                $envLines=@('PORTABLEZ_HOME=%PAL:DataDir%\Profile')
                $reason='Direct the SiYuan 3.9.0 configuration folder to the package'
            }
            JavaPrefs {
                # Windows Java Preferences encodes uppercase letters with a slash.
                $node=[IO.Path]::GetFileNameWithoutExtension($target) -creplace '([A-Z])','/$1'
                $lines+=@('','[Activate]','Registry=true','','[RegistryKeys]',"java_prefs=HKCU\Software\JavaSoft\Prefs\$node")
                $reason='Persist the matching Java Preferences node with the app'
            }
            Runtime {
                $hash=Copy-PortablezRuntime (Split-Path -LiteralPath $target)
                if(!$hash){throw 'Runtime could not be added.'}
                $meta | Add-Member -Force NoteProperty VCRuntimeSHA256 $hash
                $meta | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath $receipt -Encoding UTF8
                $reason='Added signed Microsoft vcruntime140.dll beside the x64 executable'
            }
            Protocol {
                $name=[IO.Path]::GetFileNameWithoutExtension($target) -replace '[^a-z0-9]',''
                $lines+=@('','[Activate]','Registry=true','','[RegistryKeys]',"-=HKCU\Software\Classes\$name")
                $reason="Protect and restore the $name URL handler"
            }
            default {
                $reason=Set-PortablezProfileFix $fix $meta $ini
                if($fix -eq 'Tray'){$meta | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath $receipt -Encoding UTF8}
                $lines=Get-Content -LiteralPath $ini
            }
        }
        if($envLines.Count){$lines=$lines|ForEach-Object {$_;if($_ -eq '[Environment]'){$envLines}}}
        $lines | Set-Content -LiteralPath $ini -Encoding Ascii
        & $log "$reason. Retesting in a fresh guest."
        Start-Sleep -Seconds 2
    }
}
