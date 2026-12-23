using System;
using System.Diagnostics;
using System.IO;
using System.Windows.Forms;

// The Platform scans its own apps folder. Keep an external package in place.
internal static class MenuLink
{
    static int Main()
    {
        try
        {
            string file = Path.Combine(AppDomain.CurrentDomain.BaseDirectory, @"App\AppInfo\Target.txt");
            string launcher = File.ReadAllText(file);
            if (!File.Exists(launcher))
                throw new FileNotFoundException("The portable app has moved or its drive is disconnected.\r\n" + launcher);
            Process.Start(new ProcessStartInfo(launcher) {
                WorkingDirectory = Path.GetDirectoryName(launcher), UseShellExecute = false
            });
            return 0;
        }
        catch (Exception e)
        {
            MessageBox.Show(e.Message, "Portablez", MessageBoxButtons.OK, MessageBoxIcon.Warning);
            return 1;
        }
    }
}
