using System.Windows.Automation.Peers;
using System.Windows.Controls;

namespace Gas.Popup;

public sealed class GlyphText : TextBlock
{
    protected override AutomationPeer? OnCreateAutomationPeer() => null;
}
