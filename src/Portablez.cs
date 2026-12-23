using System;
using System.Diagnostics;
using System.IO;
using System.Windows.Forms;
using System.Reflection;

[assembly: AssemblyTitle("Portablez")]
[assembly: AssemblyDescription("PortableApps launcher builder and Sandbox audit")]
[assembly: AssemblyVersion("1.0.0.0")]

internal static class Portablez
{
    [STAThread]
    static int Main(string[] args)
    {
        try
        {
            string root = AppDomain.CurrentDomain.BaseDirectory;
            string shell = Path.Combine(Environment.SystemDirectory, @"WindowsPowerShell\v1.0\powershell.exe");
            string script = Path.Combine(root, @"src\Studio.ps1");
            string options = "-NoProfile -STA -ExecutionPolicy RemoteSigned -File \"" + script + "\"";
            if (args.Length == 1)
            {
                string path = Path.GetFullPath(args[0]);
                if (path.Length <= 3 || (!File.Exists(path) && !Directory.Exists(path)))
                    throw new ArgumentException("Choose an installer, an archive or a single app folder.");
                options += " -Source \"" + path.TrimEnd('\\') + "\"";
            }
            var start = new ProcessStartInfo(shell, options) {
                WorkingDirectory = root, CreateNoWindow = true,
                UseShellExecute = false, RedirectStandardError = true
            };
            using (Process child = Process.Start(start))
            {
                string error = child.StandardError.ReadToEnd();
                child.WaitForExit();
                if (child.ExitCode != 0) throw new Exception(error);
            }
            return 0;
        }
        catch (Exception e)
        {
            MessageBox.Show(e.Message, "Portablez", MessageBoxButtons.OK, MessageBoxIcon.Error);
            return 1;
        }
    }
}
