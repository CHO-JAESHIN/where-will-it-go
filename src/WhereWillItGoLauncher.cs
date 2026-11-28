using System;
using System.Diagnostics;
using System.IO;
using System.Reflection;
using System.Windows.Forms;

internal static class WhereWillItGoLauncher
{
    private const string BuildId = "SYSTEMMONITOR_20261031_H";
    private const string ScriptResource = "WhereWillItGo.Script";
    private const string IconResource = "WhereWillItGo.Icon";

    [STAThread]
    private static void Main()
    {
        try
        {
            string appFolder = Path.Combine(
                Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),
                "WhereWillItGo");
            Directory.CreateDirectory(appFolder);

            string scriptPath = Path.Combine(appFolder, "app-" + BuildId + ".ps1");
            string iconPath = Path.Combine(appFolder, "어디까지올라가는거에요-icon.ico");
            ExtractResourceIfMissing(ScriptResource, scriptPath);
            ExtractResourceIfMissing(IconResource, iconPath);

            string powershellPath = Path.Combine(
                Environment.GetFolderPath(Environment.SpecialFolder.System),
                "WindowsPowerShell", "v1.0", "powershell.exe");

            var startInfo = new ProcessStartInfo
            {
                FileName = powershellPath,
                Arguments = "-NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File \"" + scriptPath + "\"",
                WorkingDirectory = appFolder,
                UseShellExecute = false,
                CreateNoWindow = true,
                WindowStyle = ProcessWindowStyle.Hidden
            };

            Process.Start(startInfo);
        }
        catch (Exception error)
        {
            MessageBox.Show(
                "앱을 실행하지 못했습니다.\n\n" + error.Message,
                "어디까지올라가는거에요?",
                MessageBoxButtons.OK,
                MessageBoxIcon.Error);
        }
    }

    private static void ExtractResourceIfMissing(string resourceName, string destinationPath)
    {
        if (File.Exists(destinationPath) && new FileInfo(destinationPath).Length > 0)
            return;

        string temporaryPath = destinationPath + ".tmp-" + Guid.NewGuid().ToString("N");
        Assembly assembly = Assembly.GetExecutingAssembly();
        using (Stream input = assembly.GetManifestResourceStream(resourceName))
        {
            if (input == null)
                throw new InvalidOperationException("실행에 필요한 내부 파일을 찾지 못했습니다.");

            using (FileStream output = new FileStream(
                temporaryPath, FileMode.CreateNew, FileAccess.Write, FileShare.None))
            {
                input.CopyTo(output);
            }
        }

        try
        {
            File.Move(temporaryPath, destinationPath);
            File.SetAttributes(destinationPath, File.GetAttributes(destinationPath) | FileAttributes.Hidden);
        }
        catch
        {
            if (File.Exists(temporaryPath))
                File.Delete(temporaryPath);
            if (!File.Exists(destinationPath))
                throw;
        }
    }
}
