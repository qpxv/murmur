namespace Murmur.Core;

/// <summary>
/// The on/off bits of a Windows keyboard accessibility feature (Sticky Keys, Filter Keys): the
/// <c>dwFlags</c> of winuser.h's STICKYKEYS and FILTERKEYS, which share these two bits.
/// </summary>
public static class AccessibilityShortcut
{
    /// <summary>SKF_STICKYKEYSON / FKF_FILTERKEYSON: the feature itself is on.</summary>
    public const uint FeatureOn = 0x1;

    /// <summary>SKF_HOTKEYACTIVE / FKF_HOTKEYACTIVE: its keyboard shortcut is on.</summary>
    public const uint ShortcutActive = 0x4;

    /// <summary>
    /// The flags with the shortcut switched on or off, or <c>null</c> when nothing should change.
    /// The shortcut is only turned off while the feature itself is off: someone who uses it needs
    /// the shortcut to turn it off again (Microsoft's "Disabling Shortcut Keys in Games" does the same).
    /// </summary>
    public static uint? Switched(uint flags, bool isActive)
    {
        var isShortcutActive = (flags & ShortcutActive) != 0;
        if (isActive)
        {
            return isShortcutActive ? null : flags | ShortcutActive;
        }
        var isFeatureOn = (flags & FeatureOn) != 0;
        return isShortcutActive && !isFeatureOn ? flags & ~ShortcutActive : null;
    }
}
