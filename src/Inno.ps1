function Get-GuestInstaller($file) {
    if($file.PSIsContainer -or $file.Extension -ne '.exe'){return}
    $reader=[IO.File]::OpenRead($file.FullName)
    try{
        $buffer=New-Object byte[] 2097152
        $count=$reader.Read($buffer,0,$buffer.Length)
        $header=[Text.Encoding]::ASCII.GetString($buffer,0,$count)
        if($header.Contains('Inno Setup Setup Data (')){return 'Inno Setup'}
        if($header.Contains('com/install4j/runtime/installer/platform/win32/') -and $header.Contains('exe4j.isInstall4j')){return 'install4j'}
    }finally{$reader.Dispose()}
}

function Get-PortablezDisplayEntry($icons){
    # Inno's DisplayIcon may include quotes and a resource index.
    $paths=@(foreach($icon in $icons){
        if($icon -match '^\s*"?C:\\PZApp\\([^":]+\.exe)"?\s*(?:,\s*-?\d+)?\s*$'){
            $relative=$Matches[1]
            if($relative -notmatch '(^|\\)\.\.?(\\|$)|^[\\/]|/'){ $relative }
        }
    })
    $distinct=@($paths|Sort-Object -Unique)
    if($distinct.Count -eq 1){return $distinct[0]}
}
