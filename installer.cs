using System;
using System.Diagnostics;
using System.IO;
using System.IO.Compression;
using System.Reflection;
using System.Drawing;
using System.Windows.Forms;
[assembly: AssemblyVersion("2.0.1.0")]
[assembly: AssemblyTitle("Gemini Proxy Fix Setup")]
internal static class GeminiProxyFixSetup {
    static readonly string[] Required = {"proxy-recovery-tray.ps1","github-update.ps1","version.json","update-source.json","Install.cmd","README.txt","launcher.cs"};
    static readonly string[] Owned = {"proxy-recovery-tray.ps1","proxy-recovery-tray.ps1.previous","github-update.ps1","github-update.ps1.previous","gemini-proxy-fix-launcher.exe","gemini-proxy-fix-launcher.exe.previous","gemini-install-manifest.json","gemini-tray-ready.json","gemini-proxy-mcp.ps1","gemini-mcp.key","gemini-mcp.json","gemini-default-policy-consent.txt"};
    static string Root { get { return Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),"AGUnlocker"); } }
    static string PS { get { return Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.Windows),@"System32\WindowsPowerShell\v1.0\powershell.exe"); } }
    static bool Ru { get { return System.Globalization.CultureInfo.CurrentUICulture.TwoLetterISOLanguageName == "ru"; } }
    static string T(string ru,string en) { return Ru ? ru : en; }
    static ZipArchive OpenPayload() {
        Stream stream=Assembly.GetExecutingAssembly().GetManifestResourceStream("GeminiProxyFixPayload");
        if (stream==null) throw new InvalidDataException("Installer payload missing.");
        return new ZipArchive(stream,ZipArchiveMode.Read,false);
    }
    static void Validate(ZipArchive zip) {
        foreach (string name in Required) {
            int count=0;
            foreach (ZipArchiveEntry entry in zip.Entries) if (entry.FullName==name) { count++; if(entry.Length<=0 || entry.Length>5*1024*1024) throw new InvalidDataException("Invalid payload."); }
            if(count!=1) throw new InvalidDataException("Missing or duplicate payload entry: "+name);
        }
    }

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

    static bool ChooseScopedPolicy(string mode) {
        string policy=QueryPolicy(PS);
        if(policy=="explicit-block" || policy=="unknown") throw new InvalidOperationException(T("PowerShell запрещает запуск неподписанных сценариев явно заданной политикой. Обратись к администратору. Политика не изменена.","An explicit PowerShell policy blocks unsigned scripts. Contact your administrator. Policy was not changed."));
        if(policy!="default")return false;
        if(HasDefaultConsent(Root))return true;
        if(MessageBox.Show(T("Windows использует Restricted по умолчанию. Разрешить RemoteSigned только для процессов Gemini Proxy Fix? Настройки текущего пользователя, компьютера и групповые политики не меняются. Запускай только проверенный релиз.","Windows uses the default Restricted policy. Allow RemoteSigned only for Gemini Proxy Fix processes? User, machine and Group Policy settings are unchanged. Run only a verified release."),"Gemini Proxy Fix",MessageBoxButtons.YesNo,MessageBoxIcon.Question)!=DialogResult.Yes) throw new OperationCanceledException(T("Установка отменена.","Installation canceled."));
        return true;
    }
    static int RunPowerShell(string script,string mode,string dir) {
        bool scoped=ChooseScopedPolicy(mode);
        string args="-NoProfile -STA "+(scoped?"-ExecutionPolicy RemoteSigned ":"")+"-File \""+script+"\" -Mode "+mode;
        if(scoped && mode=="Install") args+=" -AllowDefaultPolicy";
        var info=new ProcessStartInfo {FileName=PS,Arguments=args,WorkingDirectory=dir,UseShellExecute=false,CreateNoWindow=true,RedirectStandardOutput=true,RedirectStandardError=true};
        using(Process process=Process.Start(info)) {
            if(process==null)throw new InvalidOperationException("PowerShell failed to start.");
            var output=process.StandardOutput.ReadToEndAsync(); var errors=process.StandardError.ReadToEndAsync();
            process.WaitForExit();
            if(process.ExitCode!=0) {
                string detail=errors.Result.Trim();
                if(detail.Length==0)detail=output.Result.Trim();
                if(detail.Length==0)detail=T("Подробнее в сообщении установщика или журнале.","See the installer message or log for details.");
                if(detail.Length>1200)detail=detail.Substring(0,1200)+"…";
                string log=Path.Combine(Path.GetTempPath(),"GeminiProxyFix-setup-error.log");
                try{File.WriteAllText(log,errors.Result+Environment.NewLine+output.Result);}catch{}
                throw new InvalidOperationException(T("Операция завершилась с ошибкой: ","Operation failed: ")+process.ExitCode+Environment.NewLine+detail+Environment.NewLine+log);
            }
            return 0;
        }
    }
    static void Install() {
        string dir=Path.Combine(Path.GetTempPath(),"GeminiProxyFix-"+Guid.NewGuid().ToString("N"));
        Directory.CreateDirectory(dir);
        try {
            using(ZipArchive zip=OpenPayload()) {
                Validate(zip);
                foreach(string name in Required) using(Stream source=zip.GetEntry(name).Open()) using(FileStream dest=File.Create(Path.Combine(dir,name))) source.CopyTo(dest);
            }
            RunPowerShell(Path.Combine(dir,"proxy-recovery-tray.ps1"),"Install",dir);
        } finally { try{Directory.Delete(dir,true);}catch{} }
    }
    static void Remove() {
        string script=Path.Combine(Root,"proxy-recovery-tray.ps1");
        if(!File.Exists(script)) {MessageBox.Show(T("Gemini Proxy Fix не установлен.","Gemini Proxy Fix is not installed."),"Gemini Proxy Fix");return;}
        if(MessageBox.Show(T("Удалить Gemini Proxy Fix и отключить его автозапуск? AI Unlocker, настройки VPN и локальные данные останутся.","Remove Gemini Proxy Fix and its startup task? AI Unlocker, VPN settings, and local data will be retained."),"Gemini Proxy Fix",MessageBoxButtons.YesNo,MessageBoxIcon.Question)!=DialogResult.Yes)return;
        RunPowerShell(script,"Uninstall",Root);
        foreach(string name in Owned) {string path=Path.Combine(Root,name);if(File.Exists(path))File.Delete(path);}
        MessageBox.Show(T("Gemini Proxy Fix удалён. AI Unlocker не затронут.","Gemini Proxy Fix removed. AI Unlocker was not changed."),"Gemini Proxy Fix");
    }
    static Button Btn(string text,int x,int w) {
        return new Button{Text=text,Location=new Point(x,150),Size=new Size(w,44),FlatStyle=FlatStyle.Flat,Font=new Font("Segoe UI",10,FontStyle.Bold)};
    }
    [STAThread]
    static int Main(string[] args) {
        try {
            if(args.Length==1 && args[0]=="--self-test") { 
                using(ZipArchive zip=OpenPayload())Validate(zip);
                if(ClassifyPolicy("Restricted",true)!="default" || ClassifyPolicy("Restricted",false)!="explicit-block" || ClassifyPolicy("AllSigned",false)!="explicit-block" || ClassifyPolicy("RemoteSigned",false)!="allowed")return 2;
                return 0;
            }
            Application.EnableVisualStyles();Application.SetCompatibleTextRenderingDefault(false);
            if(args.Length==1 && args[0]=="--uninstall") { Remove();return 0; }
            using(Form form=new Form{Text="Gemini Proxy Fix 2.0",ClientSize=new Size(490,218),FormBorderStyle=FormBorderStyle.FixedDialog,StartPosition=FormStartPosition.CenterScreen,MaximizeBox=false,MinimizeBox=false,AutoScaleMode=AutoScaleMode.Dpi}) {
                var title=new Label{Text="Gemini Proxy Fix 2.0",Font=new Font("Segoe UI",20,FontStyle.Bold),Location=new Point(20,20),Size=new Size(450,38)};
                var desc=new Label{Text=T("Установка для текущего пользователя Windows. Требуется установленный AI Unlocker. Системная политика PowerShell не меняется.","Install for your current Windows user. AI Unlocker must be installed. PowerShell policy is not changed."),Location=new Point(22,65),Size=new Size(446,65),Font=new Font("Segoe UI",10)};
                var install=Btn(T("Установить","Install"),20,214);var remove=Btn(T("Удалить","Uninstall"),256,214);
                install.DialogResult=DialogResult.Yes;remove.DialogResult=DialogResult.No;
                form.Controls.AddRange(new Control[]{title,desc,install,remove});
                form.AcceptButton=install;
                DialogResult answer=form.ShowDialog();
                if(answer==DialogResult.Yes)Install();else if(answer==DialogResult.No)Remove();
            }
            return 0;
        } catch(OperationCanceledException) {return 1;} catch(Exception e) {MessageBox.Show(e.Message,"Gemini Proxy Fix",MessageBoxButtons.OK,MessageBoxIcon.Error);return 1;}
    }
}
