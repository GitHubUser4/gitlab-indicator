using Microsoft.Win32;

namespace GitLabIndicatorWin;

// Windows hides new tray icons in the overflow popup by default.
// There is no supported API for an app to pin its own icon, but the
// per-icon choice lives in HKCU\Control Panel\NotifyIconSettings:
// IsPromoted=1 means "always show". We set it for our own exe's
// entries so the status circles stay visible without manual dragging.
public static class TrayPromoter
{
    private const string SettingsKeyPath = @"Control Panel\NotifyIconSettings";

    public static void PromoteOwnIcons()
    {
        try
        {
            using var root = Registry.CurrentUser.OpenSubKey(SettingsKeyPath, writable: true);
            if (root is null) return;
            var exePath = Application.ExecutablePath;
            foreach (var subKeyName in root.GetSubKeyNames())
            {
                using var subKey = root.OpenSubKey(subKeyName, writable: true);
                if (subKey is null) continue;
                var path = subKey.GetValue("ExecutablePath") as string;
                if (path is null) continue;
                if (string.Equals(path, exePath, StringComparison.OrdinalIgnoreCase))
                    subKey.SetValue("IsPromoted", 1, RegistryValueKind.DWord);
            }
        }
        catch
        {
            // Promotion is best-effort: the user can always drag the
            // icons out of the overflow popup manually.
        }
    }
}
