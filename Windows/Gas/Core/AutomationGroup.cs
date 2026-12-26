using System.Windows.Automation.Peers;
using System.Windows.Controls;

namespace Gas.Core;

/// WPF layout panels are not in the UI Automation tree, so their id and name need an element that is.
public sealed class AutomationGroup : Decorator
{
    protected override AutomationPeer OnCreateAutomationPeer() => new Peer(this);

    private sealed class Peer(AutomationGroup owner) : FrameworkElementAutomationPeer(owner)
    {
        protected override AutomationControlType GetAutomationControlTypeCore() => AutomationControlType.Group;

        protected override string GetClassNameCore() => nameof(AutomationGroup);
    }
}
