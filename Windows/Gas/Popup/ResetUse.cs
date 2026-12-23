using Gas.Protocol;

namespace Gas.Popup;

public interface IResetPrompt
{
    event Action? Confirmed;
    event Action? Dismissed;

    void Open();
    void BringToFront();
    void Disarm();
    void Dismiss();
}

public sealed class ResetUse
{
    public const string NotSentText = "Couldn't use the reset from gas.";

    private readonly Func<EngineCommand, bool> _send;
    private readonly Func<ResetsState, IResetPrompt> _makePrompt;
    private readonly Func<bool> _running;
    private Asked? _asked;

    public ResetUse(Func<EngineCommand, bool> send, Func<ResetsState, IResetPrompt> makePrompt, Func<bool>? running = null)
    {
        _send = send;
        _makePrompt = makePrompt;
        _running = running ?? (() => true);
    }

    public event Action? NotSent;

    public bool Asking => _asked is not null;

    public string? AskingFor => _asked?.Provider;

    public bool Request(StateMessage? state, string provider)
    {
        if (!_running() || Offered(state, provider) is not { } resets) return false;
        var offer = resets.Offer!;
        if (_asked is { } asked)
        {
            if (asked.Provider == provider && asked.Offer == offer)
            {
                asked.Prompt.BringToFront();
                return false;
            }
            Close();
        }
        var prompt = _makePrompt(resets);
        var current = new Asked(provider, offer, prompt);
        _asked = current;
        prompt.Confirmed += () =>
        {
            if (!ReferenceEquals(_asked, current)) return;
            _asked = null;
            var sent = _running() && _send(new UseResetCommand(current.Provider, current.Offer));
            prompt.Dismiss();
            if (!sent) NotSent?.Invoke();
        };
        prompt.Dismissed += () =>
        {
            if (ReferenceEquals(_asked, current)) _asked = null;
        };
        prompt.Open();
        return true;
    }

    public void Accept(StateMessage? state)
    {
        if (_asked is not { } asked) return;
        if (_running() && Offered(state, asked.Provider) is { } resets && resets.Offer == asked.Offer) return;
        Close();
    }

    public void Disarm() => _asked?.Prompt.Disarm();

    public void Close()
    {
        if (_asked is not { } asked) return;
        _asked = null;
        asked.Prompt.Dismiss();
    }

    public static bool Offers(ResetsState? resets) => resets is { CanUse: true, Working: false, Offer.Length: > 0 };

    public static bool Offers(StateMessage? state, string provider) => Offered(state, provider) is not null;

    private static ResetsState? Offered(StateMessage? state, string provider) =>
        state?.Providers.FirstOrDefault(candidate => candidate.Id == provider)?.Resets is { } resets && Offers(resets) ? resets : null;

    private sealed record Asked(string Provider, string Offer, IResetPrompt Prompt);
}

public static class ResetsSeen
{
    // The engine ends the glow at the first resetsSeen and clears New: at the next, so one per opening.
    public static ResetsSeenCommand? ForOpening(StateMessage? state) =>
        state?.Providers.FirstOrDefault(provider => provider.Resets is not null) is { } provider
            ? new ResetsSeenCommand(provider.Id)
            : null;
}
