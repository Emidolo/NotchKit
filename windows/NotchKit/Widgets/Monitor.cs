using System.Windows;

namespace NotchKit;

sealed class MonitorModel
{
    public static readonly MonitorModel Shared = new();
    /// Vigía was found or an address was set. Until then the widget stays out of the way.
    public bool Available => false;
    public void Start() { }
}

sealed class MonitorView : System.Windows.Controls.DockPanel
{
    public static FrameworkElement? Indicator() => null;
    /// This widget's page in Settings.
    public static FrameworkElement Settings() => Ui.Column(8);
}
