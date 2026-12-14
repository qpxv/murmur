using System.Runtime.InteropServices;
using Murmur.Core;

namespace Murmur.Services;

/// <summary>
/// Windows' keyboard accessibility shortcuts that Shift sets off: Shift pressed five times turns on
/// Sticky Keys, Right Shift held for 8 seconds Filter Keys (keys then need holding and repeat slowly,
/// which feels like the whole pc lagging). Windows handles them before any keyboard hook, so
/// swallowing the key can't stop them. While a Shift key dictates, their shortcuts are turned off,
/// for this session only (a crash can't change the saved setting), and put back afterwards.
/// </summary>
public sealed unsafe partial class AccessibilityShortcuts
{
    private const string Category = "keys";
    private const uint GetFilterKeys = 0x0032;
    private const uint SetFilterKeys = 0x0033;
    private const uint GetStickyKeys = 0x003A;
    private const uint SetStickyKeys = 0x003B;
    // no SPIF_UPDATEINIFILE: the change lasts until sign-out and never reaches the saved settings
    private const uint SessionOnly = 0;
    // STICKYKEYS is cbSize + dwFlags; FILTERKEYS adds four timings, so its size fits both
    private const int StickyKeysFieldCount = 2;
    private const int FilterKeysFieldCount = 6;

    private bool _hasTurnedOffStickyKeys;
    private bool _hasTurnedOffFilterKeys;

    /// <summary>Turns both shortcuts off (unless that feature is on). Calling it again changes nothing.</summary>
    public void TurnOff()
    {
        _hasTurnedOffStickyKeys = _hasTurnedOffStickyKeys || Switch(StickyKeys, isActive: false);
        _hasTurnedOffFilterKeys = _hasTurnedOffFilterKeys || Switch(FilterKeys, isActive: false);
    }

    /// <summary>Turns back on what <see cref="TurnOff"/> turned off.</summary>
    public void Restore()
    {
        if (_hasTurnedOffStickyKeys)
        {
            Switch(StickyKeys, isActive: true);
            _hasTurnedOffStickyKeys = false;
        }
        if (_hasTurnedOffFilterKeys)
        {
            Switch(FilterKeys, isActive: true);
            _hasTurnedOffFilterKeys = false;
        }
    }

    private static Feature StickyKeys => new("sticky keys", GetStickyKeys, SetStickyKeys, StickyKeysFieldCount);

    private static Feature FilterKeys => new("filter keys", GetFilterKeys, SetFilterKeys, FilterKeysFieldCount);

    // returns whether the shortcut was switched. both structs start with cbSize and dwFlags; the rest
    // is written back as it was read
    private static bool Switch(Feature feature, bool isActive)
    {
        var fields = stackalloc uint[FilterKeysFieldCount];
        var size = (uint)(feature.FieldCount * sizeof(uint));
        fields[0] = size;
        if (!NativeMethods.SystemParametersInfoW(feature.GetAction, size, fields, SessionOnly))
        {
            Log.Error(Category, $"reading the {feature.Name} settings failed with win32 error {Marshal.GetLastPInvokeError()}");
            return false;
        }
        if (AccessibilityShortcut.Switched(fields[1], isActive) is not { } flags)
        {
            return false;
        }
        fields[1] = flags;
        if (!NativeMethods.SystemParametersInfoW(feature.SetAction, size, fields, SessionOnly))
        {
            Log.Error(Category, $"switching the {feature.Name} shortcut failed with win32 error {Marshal.GetLastPInvokeError()}");
            return false;
        }
        Log.Info(Category, $"{feature.Name} shortcut {(isActive ? "turned back on" : "turned off while shift dictates")}");
        return true;
    }

    private readonly record struct Feature(string Name, uint GetAction, uint SetAction, int FieldCount);

    private static partial class NativeMethods
    {
        [LibraryImport("user32.dll", SetLastError = true)]
        [return: MarshalAs(UnmanagedType.Bool)]
        public static partial bool SystemParametersInfoW(uint action, uint parameter, uint* value, uint update);
    }
}
