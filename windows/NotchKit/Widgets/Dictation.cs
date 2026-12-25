using System.Windows;

namespace NotchKit;

sealed class DictationView : System.Windows.Controls.DockPanel
{
    public static FrameworkElement? Indicator() => null;
    /// This widget's page in Settings.
    public static FrameworkElement Settings() => Ui.Column(8);
}
