// C922Led.cs - Control the activity LED on a Logitech C922 Pro Stream Webcam (Windows)
//
// Verified values for the C922 (VID_046D / PID_085C):
//   Extension Unit GUID : ffe52d21-8030-4e2c-82d9-f587d00540bd  (bUnitID 11)
//   Control selector    : 9
//   Data length         : 5 bytes
//   Mode byte           : index 1   (0=Off 1=On 2=Blinking 3=Auto)
//
// usbvideo.sys exposes every UVC Extension Unit as a KS property set on a node of
// type KSNODETYPE_DEV_SPECIFIC, where the property set GUID equals the GUID in the
// extension unit descriptor. This talks to it directly via IOCTL_KS_PROPERTY +
// KSP_NODE, so no registration, no admin rights and no driver replacement is needed.
//
// The setting is volatile: it reverts to Auto when the camera is unplugged or the
// machine reboots.
//
// Build:  csc /target:exe /out:C922Led.exe C922Led.cs
// SPDX-License-Identifier: MIT

using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;

static class Program
{
    // ---------- kernel streaming constants ----------
    const uint IOCTL_KS_PROPERTY = 0x002F0003;
    const uint TYPE_GET      = 0x00000001;
    const uint TYPE_SET      = 0x00000002;
    const uint TYPE_TOPOLOGY = 0x10000000;

    static readonly Guid PROPSET_TOPOLOGY      = new Guid("720d4ac0-7533-11d0-a5d6-28db04c10000");
    static readonly Guid NODETYPE_DEV_SPECIFIC = new Guid("941c7ac0-c559-11d0-8a2b-00a0c9255ac1");
    static readonly Guid KSCATEGORY_CAPTURE    = new Guid("65e8773d-8f56-11d0-a3b9-00a0c9223196");

    // ---------- the LED control ----------
    static readonly Guid XU_LED = new Guid("ffe52d21-8030-4e2c-82d9-f587d00540bd");
    const uint SEL_LED   = 9;
    const int  LEN_LED   = 5;
    const int  MODE_BYTE = 1;

    // ---------- P/Invoke ----------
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

    static int LastError = 0;

    // ---------- device layer ----------

    // All Logitech video capture interfaces present on the system.
    static List<string> FindCameras()
    {
        List<string> found = new List<string>();
        Guid cat = KSCATEGORY_CAPTURE;
        IntPtr h = SetupDiGetClassDevsW(ref cat, IntPtr.Zero, IntPtr.Zero, 0x12); // PRESENT | DEVICEINTERFACE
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
                    // cbSize of SP_DEVICE_INTERFACE_DETAIL_DATA_W: 8 on x64, 6 on x86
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

    // Indices of topology nodes whose type is KSNODETYPE_DEV_SPECIFIC (extension units).
    static uint[] DevSpecificNodes(IntPtr h)
    {
        KSPROPERTY p = new KSPROPERTY();
        p.Set = PROPSET_TOPOLOGY; p.Id = 1; p.Flags = TYPE_GET;  // KSPROPERTY_TOPOLOGY_NODES
        int psz = Marshal.SizeOf(typeof(KSPROPERTY));
        IntPtr pp = Marshal.AllocHGlobal(psz);
        IntPtr ob = Marshal.AllocHGlobal(8192);
        try
        {
            Marshal.StructureToPtr(p, pp, false);
            int ret = 0;
            if (!DeviceIoControl(h, IOCTL_KS_PROPERTY, pp, psz, ob, 8192, ref ret, IntPtr.Zero)) return new uint[0];
            // KSMULTIPLE_ITEM { ULONG Size; ULONG Count; } followed by Count GUIDs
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

    static byte[] XuGet(IntPtr h, uint node)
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

    static bool XuSet(IntPtr h, uint node, byte[] data)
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

    // Find a camera and a node that actually answers the LED control.
    static bool OpenLed(out IntPtr handle, out uint node)
    {
        handle = new IntPtr(-1); node = 0;
        foreach (string path in FindCameras())
        {
            IntPtr h = CreateFileW(path, 0xC0000000u, 3u, IntPtr.Zero, 3u, 0u, IntPtr.Zero);
            if (h == new IntPtr(-1)) continue;
            foreach (uint n in DevSpecificNodes(h))
            {
                if (XuGet(h, n) != null) { handle = h; node = n; return true; }
            }
            CloseHandle(h);
        }
        return false;
    }

    // ---------- operations ----------
    // Return codes: 0 ok, 1 camera not found, 2 write rejected

    static int ReadMode(out int mode)
    {
        mode = -1;
        IntPtr h; uint node;
        if (!OpenLed(out h, out node)) return 1;
        try
        {
            byte[] cur = XuGet(h, node);
            if (cur == null) return 1;
            mode = cur[MODE_BYTE];
            return 0;
        }
        finally { CloseHandle(h); }
    }

    static int ApplyMode(int mode)
    {
        IntPtr h; uint node;
        if (!OpenLed(out h, out node)) return 1;
        try
        {
            byte[] cur = XuGet(h, node);
            if (cur == null) return 1;
            // Read-modify-write: only the mode byte changes, everything else is preserved.
            byte[] next = (byte[])cur.Clone();
            next[MODE_BYTE] = (byte)mode;
            if (!XuSet(h, node, next)) return 2;
            byte[] after = XuGet(h, node);
            if (after == null || after[MODE_BYTE] != (byte)mode) return 2;
            return 0;
        }
        finally { CloseHandle(h); }
    }

    static string ModeName(int m)
    {
        switch (m) { case 0: return "Off"; case 1: return "On"; case 2: return "Blinking"; case 3: return "Auto"; }
        return "Unknown (" + m + ")";
    }

    static int ParseMode(string s)
    {
        switch (s)
        {
            case "off": case "0": return 0;
            case "on": case "1": return 1;
            case "blink": case "blinking": case "2": return 2;
            case "auto": case "3": return 3;
        }
        return -1;
    }

    // ---------- console ----------

    static void Say(string text, ConsoleColor c)
    {
        ConsoleColor old = Console.ForegroundColor;
        Console.ForegroundColor = c;
        Console.WriteLine(text);
        Console.ForegroundColor = old;
    }

    static void PrintStatus()
    {
        int mode;
        if (ReadMode(out mode) != 0)
        {
            Say("  No Logitech camera detected. Plug it in, then type 'status'.", ConsoleColor.Red);
            return;
        }

        ConsoleColor c = ConsoleColor.Gray;
        if (mode == 0) c = ConsoleColor.Green;
        else if (mode == 1 || mode == 2) c = ConsoleColor.Yellow;
        else if (mode == 3) c = ConsoleColor.Cyan;

        Console.Write("  LED is currently : ");
        ConsoleColor old = Console.ForegroundColor;
        Console.ForegroundColor = c;
        Console.WriteLine(ModeName(mode));
        Console.ForegroundColor = old;
    }

    static void PrintHelp()
    {
        Console.WriteLine();
        Say("  Commands:", ConsoleColor.White);
        Console.WriteLine("    off      LED never lights");
        Console.WriteLine("    on       LED always lit");
        Console.WriteLine("    auto     stock behaviour - lit only while streaming");
        Console.WriteLine("    blink    LED blinks");
        Console.WriteLine("    status   read the current mode");
        Console.WriteLine("    help     show this help");
        Console.WriteLine("    exit     quit");
        Console.WriteLine();
        Say("  Note: the setting resets when the camera is unplugged or the PC reboots.", ConsoleColor.DarkGray);
        Say("  Run this again to reapply it.", ConsoleColor.DarkGray);
        Console.WriteLine();
    }

    static void PrintBanner()
    {
        Console.WriteLine();
        Say("  +--------------------------------------------+", ConsoleColor.DarkCyan);
        Say("  |   Logitech C922 / C920 LED Control          |", ConsoleColor.DarkCyan);
        Say("  +--------------------------------------------+", ConsoleColor.DarkCyan);
        Console.WriteLine();
    }

    static int DoCommand(int mode)
    {
        int rc = ApplyMode(mode);
        if (rc == 0) { Say("  OK - LED set to " + ModeName(mode), ConsoleColor.Green); return 0; }
        if (rc == 1) { Say("  Failed - no Logitech camera detected.", ConsoleColor.Red); return 1; }
        Say("  Failed - the camera rejected the write (error " + LastError + ").", ConsoleColor.Red);
        return 2;
    }

    static int Main(string[] args)
    {
        // One-shot mode: C922Led.exe off
        if (args.Length > 0)
        {
            string a = args[0].Trim().ToLowerInvariant();
            if (a == "status")
            {
                int m;
                if (ReadMode(out m) != 0) { Console.WriteLine("No camera detected."); return 1; }
                Console.WriteLine(ModeName(m));
                return 0;
            }
            int want = ParseMode(a);
            if (want < 0)
            {
                Console.WriteLine("Unknown command: " + args[0]);
                Console.WriteLine("Usage: C922Led.exe [off | on | auto | blink | status]");
                return 3;
            }
            return DoCommand(want);
        }

        // Interactive mode
        Console.Title = "Logitech C922 LED Control";
        PrintBanner();
        PrintStatus();
        PrintHelp();

        while (true)
        {
            Console.ForegroundColor = ConsoleColor.White;
            Console.Write("  > ");
            Console.ResetColor();

            string line = Console.ReadLine();
            if (line == null) break;
            string cmd = line.Trim().ToLowerInvariant();
            if (cmd.Length == 0) continue;

            if (cmd == "exit" || cmd == "quit" || cmd == "q") break;
            if (cmd == "help" || cmd == "?") { PrintHelp(); continue; }
            if (cmd == "status" || cmd == "s") { PrintStatus(); continue; }
            if (cmd == "cls" || cmd == "clear") { Console.Clear(); PrintBanner(); PrintStatus(); continue; }

            int want = ParseMode(cmd);
            if (want < 0) { Say("  Unknown command: " + cmd + "   (type 'help')", ConsoleColor.Red); continue; }
            DoCommand(want);
        }

        return 0;
    }
}
