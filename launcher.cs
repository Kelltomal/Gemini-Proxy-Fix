using System;
using System.Diagnostics;
using System.IO;
using System.Windows.Forms;
[assembly: System.Reflection.AssemblyVersion("2.0.0.0")]
internal static class GeminiProxyFixLauncher {
    [STAThread]
    private static int Main() {
        string dir = AppDomain.CurrentDomain.BaseDirectory;
        try {
            string script = Path.Combine(dir, "proxy-recovery-tray.ps1");
            if (!File.Exists(script)) throw new FileNotFoundException("Proxy Recovery script is missing.", script);
            string powershell = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.Windows), @"System32\WindowsPowerShell\v1.0\powershell.exe");
            var start = new ProcessStartInfo {
                FileName = powershell,
                Arguments = "-NoProfile -STA -File \"" + script + "\" -Mode Tray",
                WorkingDirectory = dir,
                UseShellExecute = false,
                CreateNoWindow = true
            };
            using (Process child = Process.Start(start)) {
                if (child == null) throw new InvalidOperationException("Failed to start PowerShell.");
                child.WaitForExit();
                return child.ExitCode;
            }
        } catch (Exception ex) {
            MessageBox.Show(ex.Message, "Gemini Proxy Fix", MessageBoxButtons.OK, MessageBoxIcon.Error);
            return 1;
        }
    }
}
