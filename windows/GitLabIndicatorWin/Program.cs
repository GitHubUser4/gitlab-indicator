namespace GitLabIndicatorWin;

internal static class Program
{
    [STAThread]
    private static void Main()
    {
        ApplicationConfiguration.Initialize();
        using var mutex = new Mutex(true, "GitLabIndicatorWin.SingleInstance", out var createdNew);
        if (!createdNew)
        {
            // A silent exit reads as "the program did not start":
            // say where the running copy lives.
            MessageBox.Show("GitLab Indicator уже запущен — иконка в трее у часов.",
                "GitLab Indicator", MessageBoxButtons.OK, MessageBoxIcon.Information);
            return;
        }

        Application.Run(new TrayApp());
    }
}
