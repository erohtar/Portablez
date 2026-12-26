# Dot-source only in AuditGuest. The host never dispatches input.
function Invoke-PortablezDialog($steps,$window,$target,$label,$folder,$raw){
    if($env:USERNAME -ne 'WDAGUtilityAccount' -or $PSScriptRoot -ne 'C:\Tools'){throw 'Sandbox only'}
    . "$PSScriptRoot\Lessons.ps1"
    Assert-PortablezSteps $steps
    if($window.Path -ne $target){throw 'Guest action target mismatch'}
    if(!('Portablez.ActionWindow' -as [type])){
        Add-Type -Namespace Portablez -Name ActionWindow -MemberDefinition @'
[System.Runtime.InteropServices.DllImport("user32.dll")] static extern IntPtr GetForegroundWindow();
[System.Runtime.InteropServices.DllImport("user32.dll")] static extern int GetWindowThreadProcessId(IntPtr h, out int id);
[System.Runtime.InteropServices.DllImport("user32.dll")] static extern bool GetWindowRect(IntPtr h, out Rect r);
[System.Runtime.InteropServices.DllImport("user32.dll")] static extern IntPtr WindowFromPoint(Point p);
[System.Runtime.InteropServices.DllImport("user32.dll")] static extern bool SetCursorPos(int x,int y);
[System.Runtime.InteropServices.DllImport("user32.dll")] static extern void mouse_event(int f,int x,int y,int d,int p);
struct Rect { public int left,top,right,bottom; }
struct Point { public int x,y; }
static bool Owned(IntPtr h,int pid) {
    int id;
    return h!=IntPtr.Zero && GetWindowThreadProcessId(h,out id)!=0 && id==pid;
}
public static bool Active(int pid) { return Owned(GetForegroundWindow(),pid); }
public static bool Click(IntPtr main,int pid,int x,int y) {
    Rect r;
    if (!Owned(main,pid) || !GetWindowRect(main,out r)) return false;
    Point p = new Point { x=r.left+(r.right-r.left)*x/1000, y=r.top+(r.bottom-r.top)*y/1000 };
    if (!Owned(WindowFromPoint(p),pid) || !SetCursorPos(p.x,p.y)) return false;
    System.Threading.Thread.Sleep(125);
    if (!Active(pid) || !Owned(WindowFromPoint(p),pid)) return false;
    mouse_event(2,0,0,0,0);
    mouse_event(4,0,0,0,0);
    return true;
}
'@
    }
    $keys=@{Escape='{ESC}';Tab='{TAB}';ShiftTab='+{TAB}';Enter='{ENTER}';Space=' ';CtrlQ='^q';AltF4='%{F4}';Down='{DOWN}';Up='{UP}';Left='{LEFT}';Right='{RIGHT}'}
    $shell=New-Object -ComObject WScript.Shell
    $main=$window.MainWindowHandle
    foreach($action in $steps){
        if($window.HasExited){break}
        [IO.File]::AppendAllText('C:\Output\actions.txt',"$label $action"+[Environment]::NewLine)
        $parts=$action.Split(' ')
        if($parts[0] -eq 'Wait'){Start-Sleep -Milliseconds ([int]$parts[1]);continue}
        if($parts[0] -eq 'Quit'){
            # Run the very same guest EXE, with one exit switch and no shell.
            $start=[Diagnostics.ProcessStartInfo]::new($target,$parts[1])
            $start.UseShellExecute=$false
            $start.WorkingDirectory=[IO.Path]::GetDirectoryName($target)
            if(!$raw){
                # Single-instance IPC can use the per-profile temp directory.
                $profileDir="$folder\Data\Profile"
                $start.EnvironmentVariables['USERPROFILE']=$profileDir
                $start.EnvironmentVariables['HOME']=$profileDir
                $start.EnvironmentVariables['APPDATA']="$profileDir\AppData\Roaming"
                $start.EnvironmentVariables['LOCALAPPDATA']="$profileDir\AppData\Local"
                $start.EnvironmentVariables['TEMP']="$folder\Data\Temp"
                $start.EnvironmentVariables['TMP']="$folder\Data\Temp"
            }
            $helper=[Diagnostics.Process]::Start($start)
            if(!$helper.WaitForExit(12000)){throw "$label - guest action exit command timed out"}
            if($helper.ExitCode -ne 0){throw "$label - guest action exit command failed ($($helper.ExitCode))"}
            continue
        }
        if(![Portablez.ActionWindow]::Active($window.Id)){
            [void]$shell.AppActivate($window.Id)
            Start-Sleep -Milliseconds 300
        }
        if($window.HasExited){break}
        if(![Portablez.ActionWindow]::Active($window.Id)){throw "$label - guest action lost app focus"}
        switch($parts[0]){
            Close {if(!$window.CloseMainWindow()){throw "$label - guest action close blocked"}}
            Key {$shell.SendKeys($keys[$parts[1]])}
            Click {
                if(![Portablez.ActionWindow]::Click($main,$window.Id,$parts[1],$parts[2])){throw "$label - guest action outside target"}
            }
            default {throw 'Unknown guest action'}
        }
        Start-Sleep -Milliseconds 600
    }
}
