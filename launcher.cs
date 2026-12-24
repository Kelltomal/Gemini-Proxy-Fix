using System;
using System.Diagnostics;
using System.IO;
using System.Windows.Forms;
[assembly: System.Reflection.AssemblyVersion("2.0.1.0")]
internal static class GeminiProxyFixLauncher {

    static string ClassifyPolicy(string effective, bool allUndefined) {
        if (effective == "Restricted" && allUndefined) return "default";
        if (effective == "Restricted" || effective == "AllSigned") return "explicit-block";
        if (effective == "RemoteSigned" || effective == "Unrestricted" || effective == "Bypass") return "allowed";
        return "unknown";
    }
    static string QueryPolicy(string powershell) {
        // A read-only inline command works even when script execution is disabled.
        var start=new ProcessStartInfo {
            FileName=powershell,
            Arguments="-NoProfile -NonInteractive -Command \"$p=Get-ExecutionPolicy -List; $effective=Get-ExecutionPolicy; $persistent=@($p|Where-Object {$_.Scope -ne 'Process' -and $_.ExecutionPolicy -ne 'Undefined'}|Select-Object -First 1); if($persistent.Count -and $persistent[0].ExecutionPolicy -in @('Restricted','AllSigned')){$effective=$persistent[0].ExecutionPolicy}; $all=(@($p|Where-Object {$_.ExecutionPolicy -ne 'Undefined'}).Count -eq 0); Write-Output ($effective.ToString()+'|'+$all.ToString())\"",
            UseShellExecute=false,CreateNoWindow=true,RedirectStandardOutput=true,RedirectStandardError=true
        };
        using (Process proc=Process.Start(start)) {
            if(proc==null) throw new InvalidOperationException("Cannot inspect PowerShell policy.");
            var output=proc.StandardOutput.ReadToEndAsync(); var errors=proc.StandardError.ReadToEndAsync();
            if(!proc.WaitForExit(15000)) { try {proc.Kill();} catch {} throw new InvalidOperationException("PowerShell policy check timed out."); }
            if(proc.ExitCode!=0) throw new InvalidOperationException("Could not read PowerShell policy.");
            string line=output.Result.Trim();
            string[] fields=line.Split('|');
            bool all;
            if(fields.Length!=2 || !Boolean.TryParse(fields[1],out all)) throw new InvalidOperationException("PowerShell policy check returned an unexpected result.");
            return ClassifyPolicy(fields[0],all);
        }
    }
    static bool HasDefaultConsent(string dir) {
        try { return File.ReadAllText(Path.Combine(dir,"gemini-default-policy-consent.txt")).Trim()=="RemoteSigned"; }
        catch {return false;}
    }
    [STAThread]
    private static int Main() {
        string dir = AppDomain.CurrentDomain.BaseDirectory;
        try {
            string script = Path.Combine(dir, "proxy-recovery-tray.ps1");
            if (!File.Exists(script)) throw new FileNotFoundException("Proxy Recovery script is missing.", script);
            string powershell = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.Windows), @"System32\WindowsPowerShell\v1.0\powershell.exe");
            string policy=QueryPolicy(powershell);
            bool scoped=policy=="default" && HasDefaultConsent(dir);
            if(policy=="explicit-block" || policy=="unknown" || (policy=="default" && !scoped)) throw new InvalidOperationException("PowerShell policy blocks this installation. Run verified Setup and approve the process-only option, or contact your administrator if an explicit policy is configured.");
            var start = new ProcessStartInfo {
                FileName = powershell,
                Arguments = "-NoProfile -STA " + (scoped ? "-ExecutionPolicy RemoteSigned " : "") + "-File \"" + script + "\" -Mode Tray",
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
