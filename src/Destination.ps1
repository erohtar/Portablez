function Test-PortablezTools([string]$path){
    if(!$path){return $false}
    foreach($tool in 'PortableApps.comLauncher\App\NSIS\makensis.exe','PortableApps.comLauncher\Other\Source\PortableApps.comLauncher.nsi','7-ZipPortable\App\7-Zip64\7z.exe'){
        if(![IO.File]::Exists("$path\$tool")){return $false}
    }
    return $true
}

$platformFile=Join-Path (Split-Path -Parent $PSScriptRoot) 'PortableApps.txt'
$defaultPlatform=''
if([IO.File]::Exists($platformFile)){
    $savedPlatform=[IO.File]::ReadAllText($platformFile).Trim()
    if(Test-PortablezTools $savedPlatform){$defaultPlatform=$savedPlatform}
}

function New-PortablezMenuLink($package,$platform){
    $id=Split-Path -Leaf $package
    $target=Join-Path $package "$id.exe"
    $linkId="PortablezLink$id"
    $dest=Join-Path $platform $linkId
    if(Test-Path -LiteralPath $dest){throw "$dest already exists. Choose a different package name to keep both links."}
    $stage=Join-Path $platform ('.portablez-'+[guid]::NewGuid().ToString('N'))
    try{
        $info="$stage\link\App\AppInfo"
        [void][IO.Directory]::CreateDirectory($info)
        $appInfo=Get-Content -LiteralPath "$package\App\AppInfo\appinfo.ini"
        $appInfo -replace '^AppID=.*$',"AppID=$linkId" -replace '^Start=.*$',"Start=$linkId.exe" -notmatch '^BaseAppID=' |
            Set-Content -LiteralPath "$info\appinfo.ini" -Encoding Ascii
        Copy-Item -LiteralPath "$package\App\AppInfo\appicon.ico" -Destination $info
        [IO.File]::WriteAllText("$info\Target.txt",$target)
        $result=& "$env:windir\Microsoft.NET\Framework64\v4.0.30319\csc.exe" /nologo /target:winexe /optimize+ "/out:$stage\link\$linkId.exe" "$PSScriptRoot\MenuLink.cs"
        if($LASTEXITCODE){throw "Could not build the menu link. $result"}
        [IO.Directory]::Move("$stage\link",$dest)
        return $linkId
    }finally{
        if([IO.Path]::GetDirectoryName($stage).TrimEnd('\') -eq $platform.TrimEnd('\') -and [IO.Path]::GetFileName($stage) -match '^\.portablez-[a-f0-9]{32}$'){
            Remove-PortablezTemporaryItem $stage {param($m) Write-Warning $m} -Tree
        }
    }
}

function Add-PortablezToMenu($package,$platform){
    $exe=Join-Path $platform 'PortableApps.com\PortableAppsPlatform.exe'
    $version=[Diagnostics.FileVersionInfo]::GetVersionInfo($exe)
    if($version.ProductName -ne 'PortableApps.com Platform' -or $version.CompanyName -ne 'PortableApps.com'){throw "PortableApps.com Platform not found at $exe"}
    $id=Split-Path -Leaf $package
    if($id -notmatch '^[a-z0-9]+Portable$' -or !(Test-Path -LiteralPath "$package\$id.exe" -PathType Leaf)){throw 'The package launcher is missing.'}
    if((Split-Path -LiteralPath $package) -ne $platform){$id=New-PortablezMenuLink $package $platform}
    $running=Get-Process -Name PortableAppsPlatform -ErrorAction SilentlyContinue | Where-Object Path -eq $exe
    if(!$running){
        Start-Process -FilePath $exe -WorkingDirectory (Split-Path -LiteralPath $exe) -WindowStyle Normal
        return 'Started PortableApps.com Platform to scan the apps folder.'
    }
    # Match PortableApps.comInstaller\App\installer\PortableApps.comInstaller.nsi.
    if(!('Portablez.Platform' -as [type])){
        Add-Type -Namespace Portablez -Name Platform -MemberDefinition @'
[System.Runtime.InteropServices.DllImport("kernel32.dll",CharSet=System.Runtime.InteropServices.CharSet.Unicode)]
public static extern bool WritePrivateProfileString(string section,string key,string value,string file);
[System.Runtime.InteropServices.DllImport("user32.dll",CharSet=System.Runtime.InteropServices.CharSet.Unicode)]
public static extern uint RegisterWindowMessage(string name);
[System.Runtime.InteropServices.DllImport("user32.dll")]
public static extern bool PostMessage(IntPtr window,uint message,IntPtr w,IntPtr l);
'@
    }
    $msg=[Portablez.Platform]::RegisterWindowMessage("PortableApps.comPlatformWindowMessageToRefresh$exe")
    if(!$msg -or ![Portablez.Platform]::WritePrivateProfileString('NewApp','AppID',$id,"$platform\PortableApps.com\Data\NewApp.ini") -or
        ![Portablez.Platform]::PostMessage([IntPtr]65535,$msg,[IntPtr]::Zero,[IntPtr]::Zero)){
        throw 'Refresh the app list in PortableApps.com Platform.'
    }
    'Requested a refresh of the PortableApps.com menu.'
}

function Publish-PortablezPackage($package,$dest,$log){
    if(Test-Path -LiteralPath $dest){throw "Destination already exists. $dest"}
    if([IO.Path]::GetPathRoot($package) -eq [IO.Path]::GetPathRoot($dest)){
        [IO.Directory]::Move($package,$dest)
        return
    }
    # Directory.Move cannot cross volumes. Publish only after the entire copy succeeds.
    $parent=Split-Path -LiteralPath $dest
    $stage=Join-Path $parent ('.portablez-'+[guid]::NewGuid().ToString('N'))
    [void][IO.Directory]::CreateDirectory($stage)
    try{
        Copy-Item -LiteralPath $package -Destination "$stage\package" -Recurse -Force -ErrorAction Stop
        [IO.Directory]::Move("$stage\package",$dest)
    }finally{
        if([IO.Path]::GetDirectoryName($stage).TrimEnd('\') -eq $parent.TrimEnd('\') -and [IO.Path]::GetFileName($stage) -match '^\.portablez-[a-f0-9]{32}$'){
            Remove-PortablezTemporaryItem $stage $log -Tree
        }
    }
}
