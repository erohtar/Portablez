# Scope exceptions to a known executable and its expected package layout.
function Add-PortablezRuntime($stem,$folder){
    $module=@{
        AFFiNE='dist\affine.win32-x64-msvc.node'
        OpenMarch='node_modules\@bruits\satteri-win32-x64-msvc\satteri_napi.win32-x64-msvc.node'
    }[$stem]
    if(!$module -or !(Test-Path -LiteralPath "$folder\resources\app.asar.unpacked\$module")){return}
    Copy-PortablezRuntime $folder
}
function Copy-PortablezRuntime($folder){
    if(Test-Path -LiteralPath "$folder\vcruntime140.dll"){return}
    $dll="$env:windir\System32\vcruntime140.dll"
    if(![Environment]::Is64BitProcess -or !(Test-Path -LiteralPath $dll)){throw 'Missing local x64 Microsoft VC runtime. Use 64-bit Windows PowerShell on a PC with the runtime.'}
    $sig=Get-AuthenticodeSignature -LiteralPath $dll
    if($sig.Status -ne 'Valid' -or $sig.SignerCertificate.Subject -notmatch 'O=Microsoft Corporation,'){throw 'Unable to verify the Microsoft VC runtime.'}
    [IO.File]::Copy($dll,"$folder\vcruntime140.dll")
    (Get-FileHash -LiteralPath "$folder\vcruntime140.dll").Hash
}

function Get-PortablezProtocol($stem){
    @{
        'Standard Notes'='standardnotes'
        'ente'='ente'
        'OpenMarch'='openmarch'
        'Altair GraphQL Client'='altair'
        'Tropy'='tropy'
        'AFFiNE'='affine'
        'Thorium'=@('com.thoriumreader.desktop','com.thoriumreader','opds','thorium')
    }[$stem]
}

function Get-PortablezProfile($stem,$mode,$folder,[string[]]$lines){
    if($stem -eq 'Tribler' -and (Test-Path -LiteralPath "$folder\tribler_source")){
        # Python's webbrowser module accepts a command with a URL placeholder.
        # Give the local web client its own browser profile so the user's browser
        # does not get the session URL or keep the portable folder open.
        # A trailing & asks webbrowser to return immediately to the server loop.
        $lines+='BROWSER="%ProgramFiles(x86)%\Microsoft\Edge\Application\msedge.exe" "--user-data-dir=%PAL:DataDir%\Profile\AppData\Local\Microsoft\Edge\User Data" --inprivate --disable-background-mode --no-first-run %s &'
    }
    if($stem -eq 'OpenRocket' -and (Test-Path -LiteralPath "$folder\.install4j") -and (Test-Path -LiteralPath "$folder\jre\bin\java.exe")){
        $lines+=@('','[Activate]','Registry=true','','[RegistryKeys]','java_prefs=HKCU\Software\JavaSoft\Prefs\/Open/Rocket')
    }
    if($stem -eq 'rnote' -and (Test-Path -LiteralPath "$folder\..\share\glib-2.0\schemas\gschemas.compiled")){
        # Keep both Rnote and GTK preferences out of HKCU\Software\GSettings.
        $lines+=@('GSETTINGS_BACKEND=keyfile','XDG_CONFIG_HOME=%PAL:DataDir%\UserData')
    }
    if($stem -eq 'novelWriter' -and (Test-Path -LiteralPath "$folder\novelwriter\config.py")){
        $lines=$lines | ForEach-Object {
            $_
            if($_ -eq '[Launch]'){
                'CommandLineArguments=''--config="%PAL:DataDir%\UserData" --data="%PAL:DataDir%\UserData"'''
            }
        }
    }
    if($stem -eq 'Audiveris' -and (Test-Path -LiteralPath "$folder\app\Audiveris.cfg")){
        # Keep the Windows account paths used when starting the bundled JVM.
        $lines=$lines | Where-Object {$_ -notmatch '^(USERPROFILE|HOME|HOMEDRIVE|HOMEPATH)='}
        $lines+='JAVA_TOOL_OPTIONS=-Duser.home="%PAL:DataDir%\Profile"'
    }
    $protocol=Get-PortablezProtocol $stem
    if($mode -eq 'Electron' -and $protocol){
        $lines+=@('','[Activate]','Registry=true','','[RegistryKeys]')
        foreach($scheme in $protocol){$lines+="-=HKCU\Software\Classes\$scheme"}
    }
    if($stem -eq 'stremio-shell-ng' -and (Test-Path -LiteralPath "$folder\stremio-runtime.exe") -and (Test-Path -LiteralPath "$folder\server.js")){
        $lines+='WEBVIEW2_USER_DATA_FOLDER=%PAL:DataDir%\UserData'
    }
    if($stem -eq 'yaak-app-client' -and (Test-Path -LiteralPath "$folder\vendored\node\yaaknode.exe")){
        $lines+='WEBVIEW2_USER_DATA_FOLDER=%PAL:DataDir%\UserData'
    }
    if($stem -eq 'Thorium' -and (Test-Path -LiteralPath "$folder\resources\app.asar.unpacked\external-assets\lcp.node")){
        $lines=$lines | Where-Object {$_ -notlike 'CommandLineArguments=*'}
    }
    $lines
}
