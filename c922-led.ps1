<#
    c922-led.ps1 - Control the activity LED on a Logitech C922 Pro Stream Webcam

    This is the recommended way to run this tool on Windows 11. Smart App Control
    blocks unsigned executables, so a self-built C922Led.exe will not start on a
    machine with SAC enabled. powershell.exe is signed by Microsoft, so this script
    runs fine. Same code path either way - both issue the same IOCTL_KS_PROPERTY.

    Verified values for the C922 (VID_046D / PID_085C):
      Extension Unit GUID : ffe52d21-8030-4e2c-82d9-f587d00540bd  (bUnitID 11)
      Control selector    : 9
      Data length         : 5 bytes
      Mode byte           : index 1   (0=Off 1=On 2=Blinking 3=Auto)

    No admin rights, no registry changes, no driver replacement.
    The setting is volatile: it reverts to Auto when the camera is unplugged, the
    machine reboots, or the machine resumes from sleep.

    Usage:
        .\c922-led.ps1                 # interactive console
        .\c922-led.ps1 -Mode Off       # one-shot
        .\c922-led.ps1 -Mode Status

    Exit codes (one-shot): 0 ok, 1 camera not found, 2 write rejected

    SPDX-License-Identifier: MIT
#>
[CmdletBinding()]
param(
    [ValidateSet('Off', 'On', 'Blinking', 'Auto', 'Status')]
    [string]$Mode
)

$ErrorActionPreference = 'Stop'

$cs = @'
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;

public class C922Led
{
    const uint IOCTL_KS_PROPERTY = 0x002F0003;
    const uint TYPE_GET      = 0x00000001;
    const uint TYPE_SET      = 0x00000002;
    const uint TYPE_TOPOLOGY = 0x10000000;

    static readonly Guid PROPSET_TOPOLOGY      = new Guid("720d4ac0-7533-11d0-a5d6-28db04c10000");
    static readonly Guid NODETYPE_DEV_SPECIFIC = new Guid("941c7ac0-c559-11d0-8a2b-00a0c9255ac1");
    static readonly Guid KSCATEGORY_CAPTURE    = new Guid("65e8773d-8f56-11d0-a3b9-00a0c9223196");

    static readonly Guid XU_LED = new Guid("ffe52d21-8030-4e2c-82d9-f587d00540bd");
    const uint SEL_LED   = 9;
    const int  LEN_LED   = 5;
    const int  MODE_BYTE = 1;

    public static int LastError = 0;

    [StructLayout(LayoutKind.Sequential)]
    struct KSPROPERTY { public Guid Set; public uint Id; public uint Flags; }
    [StructLayout(LayoutKind.Sequential)]
    struct KSP_NODE { public Guid Set; public uint Id; public uint Flags; public uint NodeId; public uint Reserved; }
    [StructLayout(LayoutKind.Sequential)]
    struct SP_DEVICE_INTERFACE_DATA { public int cbSize; public Guid InterfaceClassGuid; public int Flags; public IntPtr Reserved; }

    [DllImport("setupapi.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    static extern IntPtr SetupDiGetClassDevsW(ref Guid g, IntPtr e, IntPtr w, uint f);
    [DllImport("setupapi.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    static extern bool SetupDiEnumDeviceInterfaces(IntPtr s, IntPtr d, ref Guid g, uint i, ref SP_DEVICE_INTERFACE_DATA a);
    [DllImport("setupapi.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    static extern bool SetupDiGetDeviceInterfaceDetailW(IntPtr s, ref SP_DEVICE_INTERFACE_DATA a, IntPtr det, int sz, ref int req, IntPtr di);
    [DllImport("setupapi.dll", SetLastError = true)]
    static extern bool SetupDiDestroyDeviceInfoList(IntPtr s);
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    static extern IntPtr CreateFileW(string n, uint a, uint s, IntPtr sec, uint d, uint f, IntPtr t);
    [DllImport("kernel32.dll", SetLastError = true)]
    static extern bool CloseHandle(IntPtr h);
    [DllImport("kernel32.dll", SetLastError = true)]
    static extern bool DeviceIoControl(IntPtr h, uint c, IntPtr ib, int isz, IntPtr ob, int osz, ref int ret, IntPtr o);

    static List<string> FindCameras()
    {
        List<string> found = new List<string>();
        Guid cat = KSCATEGORY_CAPTURE;
        IntPtr h = SetupDiGetClassDevsW(ref cat, IntPtr.Zero, IntPtr.Zero, 0x12);
        if (h == new IntPtr(-1)) return found;
        try
        {
            SP_DEVICE_INTERFACE_DATA did = new SP_DEVICE_INTERFACE_DATA();
            did.cbSize = Marshal.SizeOf(typeof(SP_DEVICE_INTERFACE_DATA));
            uint i = 0;
            while (SetupDiEnumDeviceInterfaces(h, IntPtr.Zero, ref cat, i, ref did))
            {
                i++;
                int req = 0;
                SetupDiGetDeviceInterfaceDetailW(h, ref did, IntPtr.Zero, 0, ref req, IntPtr.Zero);
                if (req <= 0) continue;
                IntPtr buf = Marshal.AllocHGlobal(req);
                try
                {
                    Marshal.WriteInt32(buf, (IntPtr.Size == 8) ? 8 : 6);
                    int r2 = req;
                    if (SetupDiGetDeviceInterfaceDetailW(h, ref did, buf, req, ref r2, IntPtr.Zero))
                    {
                        string p = Marshal.PtrToStringUni(new IntPtr(buf.ToInt64() + 4));
                        if (p != null)
                        {
                            string lp = p.ToLowerInvariant();
                            if (lp.Contains("vid_046d") && lp.Contains("mi_00")) found.Add(p);
                        }
                    }
                }
                finally { Marshal.FreeHGlobal(buf); }
            }
        }
        finally { SetupDiDestroyDeviceInfoList(h); }
        return found;
    }

    static uint[] DevSpecificNodes(IntPtr h)
    {
        KSPROPERTY p = new KSPROPERTY();
        p.Set = PROPSET_TOPOLOGY; p.Id = 1; p.Flags = TYPE_GET;
        int psz = Marshal.SizeOf(typeof(KSPROPERTY));
        IntPtr pp = Marshal.AllocHGlobal(psz);
        IntPtr ob = Marshal.AllocHGlobal(8192);
        try
        {
            Marshal.StructureToPtr(p, pp, false);
            int ret = 0;
            if (!DeviceIoControl(h, IOCTL_KS_PROPERTY, pp, psz, ob, 8192, ref ret, IntPtr.Zero)) return new uint[0];
            int count = Marshal.ReadInt32(ob, 4);
            List<uint> res = new List<uint>();
            for (int i = 0; i < count; i++)
            {
                byte[] gb = new byte[16];
                Marshal.Copy(new IntPtr(ob.ToInt64() + 8 + i * 16), gb, 0, 16);
                if (new Guid(gb) == NODETYPE_DEV_SPECIFIC) res.Add((uint)i);
            }
            return res.ToArray();
        }
        finally { Marshal.FreeHGlobal(pp); Marshal.FreeHGlobal(ob); }
    }

    static byte[] Get(IntPtr h, uint node)
    {
        KSP_NODE p = new KSP_NODE();
        p.Set = XU_LED; p.Id = SEL_LED; p.Flags = TYPE_GET | TYPE_TOPOLOGY; p.NodeId = node; p.Reserved = 0;
        int psz = Marshal.SizeOf(typeof(KSP_NODE));
        IntPtr pp = Marshal.AllocHGlobal(psz);
        IntPtr ob = Marshal.AllocHGlobal(LEN_LED);
        try
        {
            Marshal.StructureToPtr(p, pp, false);
            for (int i = 0; i < LEN_LED; i++) Marshal.WriteByte(ob, i, 0);
            int ret = 0;
            if (!DeviceIoControl(h, IOCTL_KS_PROPERTY, pp, psz, ob, LEN_LED, ref ret, IntPtr.Zero))
            { LastError = Marshal.GetLastWin32Error(); return null; }
            byte[] d = new byte[LEN_LED];
            Marshal.Copy(ob, d, 0, LEN_LED);
            return d;
        }
        finally { Marshal.FreeHGlobal(pp); Marshal.FreeHGlobal(ob); }
    }

    static bool Set(IntPtr h, uint node, byte[] data)
    {
        KSP_NODE p = new KSP_NODE();
        p.Set = XU_LED; p.Id = SEL_LED; p.Flags = TYPE_SET | TYPE_TOPOLOGY; p.NodeId = node; p.Reserved = 0;
        int psz = Marshal.SizeOf(typeof(KSP_NODE));
        IntPtr pp = Marshal.AllocHGlobal(psz);
        IntPtr ob = Marshal.AllocHGlobal(data.Length);
        try
        {
            Marshal.StructureToPtr(p, pp, false);
            Marshal.Copy(data, 0, ob, data.Length);
            int ret = 0;
            if (!DeviceIoControl(h, IOCTL_KS_PROPERTY, pp, psz, ob, data.Length, ref ret, IntPtr.Zero))
            { LastError = Marshal.GetLastWin32Error(); return false; }
            return true;
        }
        finally { Marshal.FreeHGlobal(pp); Marshal.FreeHGlobal(ob); }
    }

    static bool OpenLed(out IntPtr handle, out uint node)
    {
        handle = new IntPtr(-1); node = 0;
        foreach (string path in FindCameras())
        {
            IntPtr h = CreateFileW(path, 0xC0000000u, 3u, IntPtr.Zero, 3u, 0u, IntPtr.Zero);
            if (h == new IntPtr(-1)) continue;
            foreach (uint n in DevSpecificNodes(h))
                if (Get(h, n) != null) { handle = h; node = n; return true; }
            CloseHandle(h);
        }
        return false;
    }

    // -1 = camera not found, otherwise 0..3
    public static int ReadMode()
    {
        IntPtr h; uint node;
        if (!OpenLed(out h, out node)) return -1;
        try
        {
            byte[] cur = Get(h, node);
            if (cur == null) return -1;
            return cur[MODE_BYTE];
        }
        finally { CloseHandle(h); }
    }

    // 0 = ok, 1 = camera not found, 2 = write rejected
    public static int ApplyMode(int mode)
    {
        IntPtr h; uint node;
        if (!OpenLed(out h, out node)) return 1;
        try
        {
            byte[] cur = Get(h, node);
            if (cur == null) return 1;
            // Read-modify-write: only the mode byte changes, the rest is preserved.
            byte[] next = (byte[])cur.Clone();
            next[MODE_BYTE] = (byte)mode;
            if (!Set(h, node, next)) return 2;
            byte[] after = Get(h, node);
            if (after == null || after[MODE_BYTE] != (byte)mode) return 2;
            return 0;
        }
        finally { CloseHandle(h); }
    }
}
'@

if (-not ('C922Led' -as [type])) { Add-Type -TypeDefinition $cs -Language CSharp | Out-Null }

$names = @{ 0 = 'Off'; 1 = 'On'; 2 = 'Blinking'; 3 = 'Auto' }
$vals = @{ 'off' = 0; 'on' = 1; 'blink' = 2; 'blinking' = 2; 'auto' = 3 }

function Show-Status {
    $m = [C922Led]::ReadMode()
    if ($m -lt 0) { Write-Host '  No Logitech camera detected.' -ForegroundColor Red; return }
    $c = 'Gray'
    if ($m -eq 0) { $c = 'Green' } elseif ($m -eq 3) { $c = 'Cyan' } else { $c = 'Yellow' }
    Write-Host '  LED is currently : ' -NoNewline
    Write-Host $names[$m] -ForegroundColor $c
}

function Set-Led([int]$m) {
    $rc = [C922Led]::ApplyMode($m)
    if ($rc -eq 0) { Write-Host ('  OK - LED set to ' + $names[$m]) -ForegroundColor Green; return 0 }
    if ($rc -eq 1) { Write-Host '  Failed - no Logitech camera detected.' -ForegroundColor Red; return 1 }
    Write-Host ('  Failed - the camera rejected the write (error ' + [C922Led]::LastError + ').') -ForegroundColor Red
    return 2
}

function Show-Help {
    Write-Host ''
    Write-Host '  Commands:' -ForegroundColor White
    Write-Host '    off      LED never lights'
    Write-Host '    on       LED always lit'
    Write-Host '    auto     stock behaviour - lit only while streaming'
    Write-Host '    blink    LED blinks'
    Write-Host '    status   read the current mode'
    Write-Host '    help     show this help'
    Write-Host '    exit     quit'
    Write-Host ''
    Write-Host '  The setting resets on unplug, reboot, or resume from sleep.' -ForegroundColor DarkGray
    Write-Host ''
}

function Show-Banner {
    Write-Host ''
    Write-Host '  +--------------------------------------------+' -ForegroundColor DarkCyan
    Write-Host '  |   Logitech C922 / C920 LED Control         |' -ForegroundColor DarkCyan
    Write-Host '  +--------------------------------------------+' -ForegroundColor DarkCyan
    Write-Host ''
}

# --- one-shot mode ---
if ($Mode) {
    if ($Mode -eq 'Status') {
        $m = [C922Led]::ReadMode()
        if ($m -lt 0) { Write-Output 'No camera detected.'; exit 1 }
        Write-Output $names[$m]
        exit 0
    }
    exit (Set-Led $vals[$Mode.ToLowerInvariant()])
}

# --- interactive mode ---
try { $Host.UI.RawUI.WindowTitle = 'Logitech C922 LED Control' } catch { }
Show-Banner
Show-Status
Show-Help

while ($true) {
    Write-Host '  > ' -NoNewline -ForegroundColor White
    $line = Read-Host
    if ($null -eq $line) { break }
    $cmd = $line.Trim().ToLowerInvariant()
    if ($cmd.Length -eq 0) { continue }

    if ($cmd -eq 'exit' -or $cmd -eq 'quit' -or $cmd -eq 'q') { break }
    if ($cmd -eq 'help' -or $cmd -eq '?') { Show-Help; continue }
    if ($cmd -eq 'status' -or $cmd -eq 's') { Show-Status; continue }
    if ($cmd -eq 'cls' -or $cmd -eq 'clear') { Clear-Host; Show-Banner; Show-Status; continue }

    if ($vals.ContainsKey($cmd)) { Set-Led $vals[$cmd] | Out-Null; continue }
    Write-Host ("  Unknown command: $cmd   (type 'help')") -ForegroundColor Red
}
