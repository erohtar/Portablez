# Only the builder supplies the source fingerprint and executable path.
function Get-PortablezFingerprint($item){
    if(!$item.PSIsContainer){return (Get-FileHash -LiteralPath $item.FullName -Algorithm SHA256).Hash}
    # Called on the checked, copied payload. Include relative names, not the host directory.
    $manifest=[Text.StringBuilder]::new()
    [string[]]$paths=@(Get-ChildItem -LiteralPath $item.FullName -Force -Recurse -File | ForEach-Object {$_.FullName})
    [array]::Sort($paths,[StringComparer]::Ordinal)
    foreach($file in $paths){
        [void]$manifest.AppendLine((Get-FileHash -LiteralPath $file).Hash+' '+$file.Substring($item.FullName.Length+1))
    }
    $sha=[Security.Cryptography.SHA256]::Create()
    try{[BitConverter]::ToString($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($manifest.ToString()))).Replace('-','')}
    finally{$sha.Dispose()}
}

function Test-PortablezEntry($path){
    $path -is [string] -and $path.Length -le 240 -and $path -cmatch '\A[A-Za-z0-9 _.()+\\-]+\.([Ee][Xx][Ee])\z' -and
        $path -notmatch '(^|\\)\.\.?(\\|$)|^\\|\\\\|[. ]\\'
}

function Assert-PortablezFields($record,$fields){
    if($record -isnot [pscustomobject] -or !$record.PSObject.Properties.Name -or
       (Compare-Object $fields @($record.PSObject.Properties.Name) -CaseSensitive)){throw 'Unexpected JSON fields.'}
}

function Assert-PortablezSettings($record){
    if($record.Mode -isnot [string] -or $record.Mode -cnotin 'Auto','Standard','Electron','VSCode','Sumatra' -or
       $record.Fixes -isnot [array] -or $record.Fixes.Count -gt 5){throw 'Invalid profile or fixes.'}
    $seen=@()
    foreach($fix in $record.Fixes){
        if($fix -isnot [string] -or $fix -cnotin 'WebView','GLib','Java','Tray','Electron' -or $fix -in $seen){throw 'Unsupported or repeated fix.'}
        $seen+=$fix
    }
}

function Assert-PortablezSteps($steps){
    if($steps -isnot [array] -or !$steps.Count -or $steps.Count -gt 12){throw 'Expected 1 to 12 recipe steps.'}
    foreach($step in $steps){
        if($step -isnot [string] -or $step -cnotmatch '\A(?:Close|Key (?:Escape|Tab|ShiftTab|Enter|Space|CtrlQ|AltF4|Down|Up|Left|Right)|Wait [1-5]000|Click [1-9][0-9]{0,2} [1-9][0-9]{0,2}|Quit (?:--(?:quit|exit|shutdown)|-q|/exit))\z'){
            throw 'Invalid guest action.'
        }
    }
}

function Test-PortablezRule($rule,$entry){
    $stem=[IO.Path]::GetFileNameWithoutExtension($entry)
    if($rule -isnot [string] -or $stem -notmatch '\A[a-z][a-z0-9]{3,39}\z' -or
       $stem -match '^(https?|file|ftps?|mailto|shell|news|ms.*|windows.*|microsoft.*|search.*|data|about|chrome|edge|javascript|powershell|steam|sftp|classes|software|policies|registeredapplications)$'){return $false}
    if($rule -cmatch '\AClass [A-Za-z][A-Za-z0-9.]{2,62}[A-Za-z0-9]\z'){return $rule -like "Class $stem*"}
    if($rule -cmatch '\ACapabilities [A-Za-z0-9]+(?:\.[A-Za-z0-9]+){2,4}\z'){return $rule -like "*.$stem.*" -and $rule.Length -le 80}
    $rule -cmatch '\ARegistered [A-Za-z0-9]+(?: [A-Za-z0-9]+){0,3}\z' -and ($rule -eq "Registered $stem" -or $rule -like "Registered $stem *") -and $rule.Length -le 80
}

function Assert-PortablezLesson($record,$hash){
    $fields=@('Schema','InputSHA256','Entry','Mode','Fixes','Symptom')
    if($record.Schema -eq 2){
        if($record.Steps){
            $fields+='Steps'
            Assert-PortablezSteps $record.Steps
            if('Tray' -in $record.Fixes){throw 'Use steps or Tray.'}
        }
        if($record.Rules){
            $fields+='Rules'
            $seen=@()
            if($record.Rules -isnot [array] -or $record.Rules.Count -gt 12){throw 'Invalid launcher rules.'}
            foreach($rule in $record.Rules){
                if(!(Test-PortablezRule $rule $record.Entry) -or $rule -in $seen){throw 'Invalid or repeated launcher rule.'}
                $seen+=$rule
            }
        }
        if(!$record.Steps -and !$record.Rules){throw 'Empty recipe.'}
    }
    Assert-PortablezFields $record $fields
    Assert-PortablezSettings $record
    if('Electron' -in $record.Fixes -and $record.Mode -ne 'Electron'){throw 'Electron fix requires the Electron profile.'}
    if(($record.Schema -isnot [int] -and $record.Schema -isnot [long]) -or $record.Schema -notin 1,2 -or
       $record.InputSHA256 -isnot [string] -or $record.InputSHA256 -cnotmatch '\A[A-F0-9]{64}\z' -or
       $record.InputSHA256 -cne $hash -or !(Test-PortablezEntry $record.Entry) -or
       $record.Symptom -isnot [string] -or $record.Symptom -cnotin 'Entry','Startup','Exit','Residue','Storage','Build','Verified'){
        throw 'Invalid lesson or input mismatch.'
    }
}

function Read-PortablezLesson($directory,$hash,$log){
    if($hash -cnotmatch '\A[A-F0-9]{64}\z'){return}
    foreach($path in "$directory\local\$hash.json","$directory\$hash.json"){
        if(![IO.File]::Exists($path)){continue}
        try{
            $file=Get-Item -LiteralPath $path
            if($file.Length -gt 4096 -or ($file.Attributes -band [IO.FileAttributes]::ReparsePoint)){throw 'Invalid lesson file.'}
            $record=ConvertFrom-Json -InputObject ([IO.File]::ReadAllText($path))
            Assert-PortablezLesson $record $hash
            return $record
        }catch{& $log "Ignoring invalid lesson $path"}
    }
}

function New-PortablezLesson($facts,$mode,$entry,$fixes,$steps,$rules){
    $lesson=[pscustomobject][ordered]@{
        Schema=1; InputSHA256=$facts.Hash; Entry=$entry; Mode=$mode
        Fixes=@($fixes); Symptom=$facts.Symptom
    }
    if($null -ne $steps){
        Assert-PortablezSteps $steps
        $lesson.Schema=2
        $lesson | Add-Member NoteProperty Steps $steps
    }
    if($null -ne $rules){
        $lesson.Schema=2
        $lesson | Add-Member NoteProperty Rules $rules
    }
    Assert-PortablezLesson $lesson $facts.Hash
    $lesson
}

function Save-PortablezLesson($directory,$facts,$log,$record){
    if(!$facts.Passed){throw 'A passing Sandbox audit is required.'}
    $verified=New-PortablezLesson $facts $facts.Mode $facts.Entry $facts.Fixes $facts.Steps $facts.Rules
    if(!$record){$record=$verified}
    elseif(($record | ConvertTo-Json) -cne ($verified | ConvertTo-Json)){throw 'Unverified settings.'}
    $path="$directory\local\$($facts.Hash).json"
    [void][IO.Directory]::CreateDirectory("$directory\local")
    $temp="$path.$([guid]::NewGuid().ToString('N')).tmp"
    try{
        [IO.File]::WriteAllText($temp,($record | ConvertTo-Json))
        if([IO.File]::Exists($path)){[IO.File]::Replace($temp,$path,[NullString]::Value)}
        else{[IO.File]::Move($temp,$path)}
    }finally{if([IO.File]::Exists($temp)){[IO.File]::Delete($temp)}}
    $facts.Saved=$record
    & $log "Saved verified lesson in $path"
}
