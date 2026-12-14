namespace Murmur.Core.Tests;

public class AccessibilityShortcutTests
{
    // windows' default for sticky keys: shortcut on (0x4), confirm dialog (0x8), sound (0x10), available (0x2)
    private const uint WindowsDefault = 0x1E;
    private const uint WithoutShortcut = 0x1A;

    [Fact]
    public void Turning_off_clears_only_the_shortcut_bit() =>
        Assert.Equal(WithoutShortcut, AccessibilityShortcut.Switched(WindowsDefault, isActive: false));

    [Fact]
    public void Turning_back_on_sets_only_the_shortcut_bit() =>
        Assert.Equal(WindowsDefault, AccessibilityShortcut.Switched(WithoutShortcut, isActive: true));

    [Fact]
    public void Shortcut_stays_while_the_feature_is_on() =>
        Assert.Null(AccessibilityShortcut.Switched(WindowsDefault | AccessibilityShortcut.FeatureOn, isActive: false));

    [Fact]
    public void Already_off_shortcut_is_left_alone() =>
        Assert.Null(AccessibilityShortcut.Switched(WithoutShortcut, isActive: false));

    [Fact]
    public void Already_on_shortcut_is_left_alone() =>
        Assert.Null(AccessibilityShortcut.Switched(WindowsDefault, isActive: true));
}
