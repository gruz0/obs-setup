# Sets the webcam. A Windows restart or replugging resets it, so launch.sh runs this on every
# start. These values suit my camera and room: change them for yours.
#   -WhiteBalance 4500   use this instead of choosing by the clock
param([int]$WhiteBalance = 0, [string]$Camera = 'C922')

# By the clock: daylight is bluer than my evening room.
if ($WhiteBalance -eq 0) {
    $hour = (Get-Date).Hour
    $WhiteBalance = if ($hour -ge 9 -and $hour -lt 17) { 5500 } else { 3000 }
}

Add-Type -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Runtime.InteropServices.ComTypes;

[ComImport, Guid("29840822-5B84-11D0-BD3B-00A0C911CE86"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
public interface ICreateDevEnum { [PreserveSig] int CreateClassEnumerator(ref Guid category, out IEnumMoniker devices, int flags); }

[ComImport, Guid("55272A00-42CB-11CE-8135-00AA004BB851"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
public interface IPropertyBag { [PreserveSig] int Read([MarshalAs(UnmanagedType.LPWStr)] string name, ref object value, IntPtr log); }

// The methods must stay in this order: it is the order Windows declares them in.
[ComImport, Guid("C6E13360-30AC-11d0-A18C-00A0C9118956"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
public interface IAMVideoProcAmp {
    [PreserveSig] int GetRange(int property, out int min, out int max, out int step, out int fallback, out int flags);
    [PreserveSig] int Set(int property, int value, int flags);
    [PreserveSig] int Get(int property, out int value, out int flags);
}

[ComImport, Guid("C6E13370-30AC-11d0-A18C-00A0C9118956"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
public interface IAMCameraControl {
    [PreserveSig] int GetRange(int property, out int min, out int max, out int step, out int fallback, out int flags);
    [PreserveSig] int Set(int property, int value, int flags);
    [PreserveSig] int Get(int property, out int value, out int flags);
}

public static class Webcam {
    // The first camera whose name contains this text, or null.
    public static object Find(string part) {
        var finder = (ICreateDevEnum)Activator.CreateInstance(
            Type.GetTypeFromCLSID(new Guid("62BE5D10-60EB-11d0-BD3B-00A0C911CE86")));
        var videoInputs = new Guid("860BB310-5D01-11d0-BD3B-00A0C911CE86");
        IEnumMoniker devices;
        finder.CreateClassEnumerator(ref videoInputs, out devices, 0);
        if (devices == null) return null;
        var device = new IMoniker[1];
        while (devices.Next(1, device, IntPtr.Zero) == 0) {
            var bagId = typeof(IPropertyBag).GUID;
            object bag, name = null, filter;
            device[0].BindToStorage(null, null, ref bagId, out bag);
            ((IPropertyBag)bag).Read("FriendlyName", ref name, IntPtr.Zero);
            if (name == null || name.ToString().IndexOf(part, StringComparison.OrdinalIgnoreCase) < 0) continue;
            var filterId = new Guid("56a86895-0ad4-11ce-b03a-0020af0ba770");
            device[0].BindToObject(null, null, ref filterId, out filter);
            return filter;
        }
        return null;
    }

    // Returns the names of the settings the camera refused or did not keep.
    public static string[] Apply(object camera, int whiteBalance) {
        const int Auto = 1, Manual = 2;
        var picture = (IAMVideoProcAmp)camera;
        var control = (IAMCameraControl)camera;
        var failed = new List<string>();
        Action<string, int, int, int> setPicture = (name, id, value, mode) => {
            int now, flags;
            if (picture.Set(id, value, mode) != 0 || picture.Get(id, out now, out flags) != 0 || now != value)
                failed.Add(name);
        };
        Action<string, int, int, int> setControl = (name, id, value, mode) => {
            int now, flags;
            // In Auto the camera picks the value itself, so only the mode can be checked.
            if (control.Set(id, value, mode) != 0 || control.Get(id, out now, out flags) != 0 ||
                (mode == Auto ? (flags & Auto) == 0 : now != value))
                failed.Add(name);
        };
        setPicture("Brightness", 0, 115, Manual);
        setPicture("Saturation", 3, 115, Manual);
        setPicture("White Balance", 7, whiteBalance, Manual);
        setPicture("Anti flicker 50 Hz", 13, 1, Manual);
        setControl("Exposure Auto", 4, -5, Auto);
        setControl("Focus", 6, 10, Manual);
        setControl("Low Light Compensation off", 19, 0, Manual);
        return failed.ToArray();
    }
}
'@

$device = [Webcam]::Find($Camera)
if (-not $device) {
    Write-Output "No camera named like '$Camera'."
    exit 1
}
$failed = [Webcam]::Apply($device, $WhiteBalance)
if ($failed) {
    Write-Output "The camera did not take: $($failed -join ', ')."
    exit 1
}
Write-Output "Camera set, White Balance $WhiteBalance."
