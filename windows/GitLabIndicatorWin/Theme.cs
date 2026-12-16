using System.Drawing;
using Microsoft.Win32;

namespace GitLabIndicatorWin;

// Follows the Windows app theme, like the macOS panel follows the
// system appearance.
public static class Theme
{
    public static bool IsDark
    {
        get
        {
            try
            {
                using var key = Registry.CurrentUser.OpenSubKey(
                    @"Software\Microsoft\Windows\CurrentVersion\Themes\Personalize");
                return key?.GetValue("AppsUseLightTheme") is int value && value == 0;
            }
            catch
            {
                return false;
            }
        }
    }

    public static Color Background => IsDark ? Color.FromArgb(0x20, 0x20, 0x20) : Color.White;
    public static Color PrimaryText => IsDark ? Color.FromArgb(0xF0, 0xF0, 0xF0) : Color.FromArgb(0x1A, 0x1A, 0x1A);
    public static Color SecondaryText => IsDark ? Color.FromArgb(0xA8, 0xA8, 0xA8) : Color.FromArgb(0x66, 0x66, 0x66);
    public static Color Border => IsDark ? Color.FromArgb(0x3A, 0x3A, 0x3A) : Color.FromArgb(0xD0, 0xD0, 0xD0);
    public static Color Hover => IsDark ? Color.FromArgb(0x14, 0xFF, 0xFF, 0xFF) : Color.FromArgb(0x14, 0x00, 0x00, 0x00);
    public static Color ControlBackground => IsDark ? Color.FromArgb(0x2B, 0x2B, 0x2B) : Color.White;
}
