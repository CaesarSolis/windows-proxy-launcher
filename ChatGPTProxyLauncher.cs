using System;
using System.Diagnostics;
using System.IO;
using System.Reflection;
using System.Text;

internal static class Launcher {
    private static int Main(string[] args) {
        bool check = args.Length == 1 && args[0] == "--check";
        if (args.Length != 0 && !check) return 2;
        try {
            string script;
            using (var reader = new StreamReader(Assembly.GetExecutingAssembly().GetManifestResourceStream("LaunchScript")))
                script = reader.ReadToEnd();
            var directory = AppDomain.CurrentDomain.BaseDirectory.Replace("'", "''");
            var payload = Convert.ToBase64String(Encoding.Unicode.GetBytes(
                "$launcherDirectory='" + directory + "'\n" +
                (check ? "$checkOnly=$true\n" : "$checkOnly=$false\n") + script));
            var path = Path.Combine(Environment.SystemDirectory, @"WindowsPowerShell\v1.0\powershell.exe");
            using (var p = Process.Start(new ProcessStartInfo(path, "-NoProfile -NonInteractive -EncodedCommand " + payload) { UseShellExecute = false })) {
                p.WaitForExit();
                if (p.ExitCode == 0 || check) return p.ExitCode;
            }
        } catch (Exception ex) { Console.Error.WriteLine(ex.Message); }
        if (!check && !Console.IsInputRedirected) {
            Console.Error.WriteLine("Launch failed. Press Enter to close.");
            Console.ReadLine();
        }
        return 1;
    }
}
