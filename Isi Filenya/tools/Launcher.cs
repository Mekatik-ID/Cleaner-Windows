using System; using System.Diagnostics; using System.IO; using System.Reflection; using System.Windows.Forms;
[assembly: AssemblyTitle("Mekatik Cleaner")][assembly: AssemblyCompany("Mekatik")][assembly: AssemblyVersion("2.0.1.0")]
static class Launcher {
    [STAThread] static void Main() {
        string script = Path.Combine(AppDomain.CurrentDomain.BaseDirectory, @"Isi Filenya\src\Main.ps1");
        if (!File.Exists(script)) { MessageBox.Show("Ekstrak seluruh isi zip dulu. File 'Isi Filenya' tidak ditemukan.", "Mekatik Cleaner"); return; }
        try {
            var p = new ProcessStartInfo("powershell.exe", "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File \"" + script + "\"");
            p.UseShellExecute = true; p.Verb = "runas"; p.WindowStyle = ProcessWindowStyle.Hidden; Process.Start(p);
        } catch (System.ComponentModel.Win32Exception) { }  // UAC ditolak
        catch (Exception e) { MessageBox.Show(e.Message, "Mekatik Cleaner"); }
    }
}
