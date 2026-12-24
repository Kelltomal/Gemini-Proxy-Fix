using System;
using System.Diagnostics;
using System.IO;
using System.IO.Compression;
using System.Reflection;
using System.Drawing;
using System.Windows.Forms;
[assembly: AssemblyVersion("2.0.0.0")]
[assembly: AssemblyTitle("Gemini Proxy Fix Setup")]
internal static class GeminiProxyFixSetup {
    static readonly string[] Required = {"proxy-recovery-tray.ps1","github-update.ps1","version.json","update-source.json","Install.cmd","README.txt","launcher.cs"};
    static readonly string[] Owned = {"proxy-recovery-tray.ps1","proxy-recovery-tray.ps1.previous","github-update.ps1","github-update.ps1.previous","gemini-proxy-fix-launcher.exe","gemini-proxy-fix-launcher.exe.previous","gemini-install-manifest.json","gemini-tray-ready.json","gemini-proxy-mcp.ps1","gemini-mcp.key","gemini-mcp.json"};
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
    static int RunPowerShell(string script,string mode,string dir) {
        var info=new ProcessStartInfo {FileName=PS,Arguments="-NoProfile -STA -File \""+script+"\" -Mode "+mode,WorkingDirectory=dir,UseShellExecute=false,CreateNoWindow=true};
        using(Process process=Process.Start(info)) {
            if(process==null)throw new InvalidOperationException("PowerShell failed to start.");
            process.WaitForExit();
            if(process.ExitCode!=0) throw new InvalidOperationException(T("Операция не завершилась. Проверь политику PowerShell и закрой предыдущий трей.","Operation failed. Check PowerShell policy and close the previous tray.")+" ("+process.ExitCode+")");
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
            if(args.Length==1 && args[0]=="--self-test") { using(ZipArchive zip=OpenPayload())Validate(zip);return 0; }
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
        } catch(Exception e) {MessageBox.Show(e.Message,"Gemini Proxy Fix",MessageBoxButtons.OK,MessageBoxIcon.Error);return 1;}
    }
}
