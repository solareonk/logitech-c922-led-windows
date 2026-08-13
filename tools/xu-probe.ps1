<#
    xu-probe.ps1 - map every readable Extension Unit control on a UVC camera

    For each extension unit GUID x each KSNODETYPE_DEV_SPECIFIC node x selectors
    1..MaxSelector x data lengths 1..MaxLength, this issues a GET_CUR through
    IOCTL_KS_PROPERTY and reports whatever answers.

    GET only - nothing is ever written to the camera.

    Get the GUIDs from usb-xu-dump.ps1 first and pass them in, or edit the defaults.

    Usage:
        .\xu-probe.ps1                                   # C922 defaults
        .\xu-probe.ps1 -Guids 'aaaa...','bbbb...' -DeviceMatch 'vid_046d&pid_08e5'

    SPDX-License-Identifier: MIT
#>
[CmdletBinding()]
param(
    [string[]]$Guids = @(
        '23e49ed0-1178-4f31-ae52-d2fb8a8d3b48',  # C922 unit 6,  10 controls
        '69678ee4-410f-40db-a850-7420d7d8240e',  # C922 unit 8,   7 controls (Logitech H.264 pipe)
        '1f5d4ca9-de11-4487-840d-50933c8ec8d1',  # C922 unit 9,  17 controls
        '49e40215-f434-47fe-b158-0e885023e51b',  # C922 unit 10,  7 controls
        'ffe52d21-8030-4e2c-82d9-f587d00540bd',  # C922 unit 11,  2 controls - LED lives here
        'a29e7641-de04-47e3-8b2b-f4341aff003b'   # C922 unit 12, 11 controls
    ),
    [string]$DeviceMatch = 'vid_046d',
    [int]$MaxSelector = 20,
    [int]$MaxLength = 16
)

$ErrorActionPreference = 'Stop'

$cs = @'
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;

public class XuProbe
{
    const uint IOCTL_KS_PROPERTY = 0x002F0003;
    const uint TYPE_GET      = 0x00000001;
    const uint TYPE_TOPOLOGY = 0x10000000;

    static readonly Guid PROPSET_TOPOLOGY      = new Guid("720d4ac0-7533-11d0-a5d6-28db04c10000");
    static readonly Guid NODETYPE_DEV_SPECIFIC = new Guid("941c7ac0-c559-11d0-8a2b-00a0c9255ac1");
    static readonly Guid KSCATEGORY_CAPTURE    = new Guid("65e8773d-8f56-11d0-a3b9-00a0c9223196");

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

    static string FindCamera(string match)
    {
        Guid cat = KSCATEGORY_CAPTURE;
        IntPtr h = SetupDiGetClassDevsW(ref cat, IntPtr.Zero, IntPtr.Zero, 0x12);
        if (h == new IntPtr(-1)) return null;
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
                            if (lp.Contains(match) && lp.Contains("mi_00")) return p;
                        }
                    }
                }
                finally { Marshal.FreeHGlobal(buf); }
            }
        }
        finally { SetupDiDestroyDeviceInfoList(h); }
        return null;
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

    static byte[] Get(IntPtr h, Guid xu, uint node, uint id, int size)
    {
        KSP_NODE p = new KSP_NODE();
        p.Set = xu; p.Id = id; p.Flags = TYPE_GET | TYPE_TOPOLOGY; p.NodeId = node; p.Reserved = 0;
        int psz = Marshal.SizeOf(typeof(KSP_NODE));
        IntPtr pp = Marshal.AllocHGlobal(psz);
        IntPtr ob = Marshal.AllocHGlobal(size);
        try
        {
            Marshal.StructureToPtr(p, pp, false);
            for (int i = 0; i < size; i++) Marshal.WriteByte(ob, i, 0);
            int ret = 0;
            if (!DeviceIoControl(h, IOCTL_KS_PROPERTY, pp, psz, ob, size, ref ret, IntPtr.Zero)) return null;
            byte[] d = new byte[size];
            Marshal.Copy(ob, d, 0, size);
            return d;
        }
        finally { Marshal.FreeHGlobal(pp); Marshal.FreeHGlobal(ob); }
    }

    public static List<string> Run(string[] guids, string match, int maxSel, int maxLen)
    {
        List<string> log = new List<string>();
        string path = FindCamera(match);
        if (path == null) { log.Add("[!] No capture device matching '" + match + "' with mi_00."); return log; }
        log.Add("Device: " + path);

        IntPtr h = CreateFileW(path, 0xC0000000u, 3u, IntPtr.Zero, 3u, 0u, IntPtr.Zero);
        if (h == new IntPtr(-1)) { log.Add("[!] CreateFile failed, err=" + Marshal.GetLastWin32Error()); return log; }
        try
        {
            uint[] nodes = DevSpecificNodes(h);
            log.Add("DEV_SPECIFIC nodes: " + string.Join(", ", Array.ConvertAll(nodes, delegate(uint u) { return u.ToString(); })));
            log.Add("");

            foreach (string gs in guids)
            {
                Guid g;
                try { g = new Guid(gs); } catch { log.Add("[!] Bad GUID: " + gs); continue; }

                bool guidHit = false;
                foreach (uint node in nodes)
                {
                    List<string> lines = new List<string>();
                    for (uint sel = 1; sel <= maxSel; sel++)
                    {
                        for (int size = 1; size <= maxLen; size++)
                        {
                            byte[] r = Get(h, g, node, sel, size);
                            if (r != null)
                            {
                                lines.Add("    sel " + sel.ToString().PadLeft(2) + "  len " + size.ToString().PadLeft(2) + "  = " + BitConverter.ToString(r));
                                break;  // correct length found, move to the next selector
                            }
                        }
                    }
                    if (lines.Count > 0)
                    {
                        guidHit = true;
                        log.Add("XU " + gs + "  -> node " + node);
                        foreach (string l in lines) log.Add(l);
                        log.Add("");
                    }
                }
                if (!guidHit) log.Add("XU " + gs + "  -> no node responded");
            }
        }
        finally { CloseHandle(h); }
        return log;
    }
}
'@

Add-Type -TypeDefinition $cs -Language CSharp | Out-Null
[XuProbe]::Run($Guids, $DeviceMatch.ToLowerInvariant(), $MaxSelector, $MaxLength) | ForEach-Object { Write-Output $_ }
