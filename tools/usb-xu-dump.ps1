<#
    usb-xu-dump.ps1 - dump the UVC Extension Unit descriptors of a USB device

    Walks the USB hubs with IOCTL_USB_GET_DESCRIPTOR_FROM_NODE_CONNECTION (the same
    call USBView makes), locates the device by VID/PID, then parses every
    VC_EXTENSION_UNIT descriptor out of its configuration descriptor and prints:

        bUnitID, bNumControls, and guidExtensionCode in both byte orders

    Use the "GUID (LE)" line: UVC stores the GUID as 16 raw bytes and Windows reads
    the first three fields little-endian, so that is the GUID usbvideo.sys exposes
    as the KS property set.

    Read-only. Nothing is written to the device.

    Usage:
        .\usb-xu-dump.ps1                              # defaults to Logitech C922
        .\usb-xu-dump.ps1 -VendorId 046D -ProductId 08E5

    SPDX-License-Identifier: MIT
#>
[CmdletBinding()]
param(
    [string]$VendorId = '046D',
    [string]$ProductId = '085C'
)

$ErrorActionPreference = 'Stop'

$cs = @'
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;

public class UsbDump
{
    static readonly Guid GUID_DEVINTERFACE_USB_HUB = new Guid("f18a0e88-c30c-11d0-8815-00a0c906bed8");

    const uint IOCTL_GET_NODE_CONNECTION_INFO_EX = 0x220448;
    const uint IOCTL_GET_DESCRIPTOR_FROM_NODE    = 0x220410;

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

    static List<string> HubPaths()
    {
        List<string> result = new List<string>();
        Guid g = GUID_DEVINTERFACE_USB_HUB;
        IntPtr h = SetupDiGetClassDevsW(ref g, IntPtr.Zero, IntPtr.Zero, 0x12);
        if (h == new IntPtr(-1)) return result;
        try
        {
            SP_DEVICE_INTERFACE_DATA did = new SP_DEVICE_INTERFACE_DATA();
            did.cbSize = Marshal.SizeOf(typeof(SP_DEVICE_INTERFACE_DATA));
            uint i = 0;
            while (SetupDiEnumDeviceInterfaces(h, IntPtr.Zero, ref g, i, ref did))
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
                        if (p != null) result.Add(p);
                    }
                }
                finally { Marshal.FreeHGlobal(buf); }
            }
        }
        finally { SetupDiDestroyDeviceInfoList(h); }
        return result;
    }

    static byte[] DescRequest(IntPtr hub, uint port, int len, out int err)
    {
        err = 0;
        // USB_DESCRIPTOR_REQUEST { ULONG ConnectionIndex; USB_SETUP_PACKET SetupPacket; UCHAR Data[]; }
        int size = 12 + len;
        IntPtr buf = Marshal.AllocHGlobal(size);
        try
        {
            for (int i = 0; i < size; i++) Marshal.WriteByte(buf, i, 0);
            Marshal.WriteInt32(buf, 0, (int)port);
            Marshal.WriteByte(buf, 4, 0x80);           // bmRequest: device-to-host
            Marshal.WriteByte(buf, 5, 0x06);           // bRequest: GET_DESCRIPTOR
            Marshal.WriteInt16(buf, 6, (short)0x0200); // wValue: CONFIGURATION, index 0
            Marshal.WriteInt16(buf, 8, 0);             // wIndex
            Marshal.WriteInt16(buf, 10, (short)len);   // wLength
            int ret = 0;
            if (!DeviceIoControl(hub, IOCTL_GET_DESCRIPTOR_FROM_NODE, buf, size, buf, size, ref ret, IntPtr.Zero))
            { err = Marshal.GetLastWin32Error(); return null; }
            int dataLen = ret - 12;
            if (dataLen <= 0) return null;
            byte[] data = new byte[dataLen];
            Marshal.Copy(new IntPtr(buf.ToInt64() + 12), data, 0, dataLen);
            return data;
        }
        finally { Marshal.FreeHGlobal(buf); }
    }

    static byte[] GetConfigDescriptor(IntPtr hub, uint port, out int err)
    {
        // First 9 bytes give wTotalLength, then fetch the whole thing.
        byte[] head = DescRequest(hub, port, 9, out err);
        if (head == null) return null;
        int total = head[2] | (head[3] << 8);
        if (total <= 9 || total > 8192) return head;
        return DescRequest(hub, port, total, out err);
    }

    static Guid GuidFromRawLE(byte[] raw, int off)
    {
        byte[] b = new byte[16];
        Array.Copy(raw, off, b, 0, 16);
        return new Guid(b);
    }

    static string GuidRawOrder(byte[] raw, int off)
    {
        string s = "";
        for (int i = 0; i < 16; i++)
        {
            s += raw[off + i].ToString("x2");
            if (i == 3 || i == 5 || i == 7 || i == 9) s += "-";
        }
        return s;
    }

    public static List<string> Run(ushort vid, ushort pid)
    {
        List<string> log = new List<string>();
        List<string> hubs = HubPaths();
        log.Add("USB hubs found: " + hubs.Count);
        bool found = false;

        foreach (string hp in hubs)
        {
            IntPtr h = CreateFileW(hp, 0xC0000000u, 3u, IntPtr.Zero, 3u, 0u, IntPtr.Zero);
            if (h == new IntPtr(-1)) continue;
            try
            {
                for (uint port = 1; port <= 31; port++)
                {
                    int bufSize = 1024;
                    IntPtr buf = Marshal.AllocHGlobal(bufSize);
                    ushort dvid = 0, dpid = 0;
                    try
                    {
                        for (int i = 0; i < bufSize; i++) Marshal.WriteByte(buf, i, 0);
                        Marshal.WriteInt32(buf, 0, (int)port);
                        int ret = 0;
                        if (!DeviceIoControl(h, IOCTL_GET_NODE_CONNECTION_INFO_EX, buf, bufSize, buf, bufSize, ref ret, IntPtr.Zero))
                            continue;
                        // USB_NODE_CONNECTION_INFORMATION_EX: DeviceDescriptor starts at offset 4,
                        // idVendor at +8, idProduct at +10 within the device descriptor.
                        dvid = (ushort)(Marshal.ReadByte(buf, 12) | (Marshal.ReadByte(buf, 13) << 8));
                        dpid = (ushort)(Marshal.ReadByte(buf, 14) | (Marshal.ReadByte(buf, 15) << 8));
                    }
                    finally { Marshal.FreeHGlobal(buf); }

                    if (dvid != vid || dpid != pid) continue;

                    found = true;
                    log.Add("");
                    log.Add("=== Found VID_" + vid.ToString("X4") + " PID_" + pid.ToString("X4") + " on port " + port + " ===");
                    log.Add("Hub: " + hp);

                    int err;
                    byte[] cfg = GetConfigDescriptor(h, port, out err);
                    if (cfg == null) { log.Add("[!] Could not read config descriptor, err=" + err); continue; }
                    log.Add("Configuration descriptor: " + cfg.Length + " bytes");
                    log.Add("");

                    int xuCount = 0;
                    int p = 0;
                    while (p + 2 < cfg.Length)
                    {
                        int bLength = cfg[p];
                        int bType = cfg[p + 1];
                        if (bLength < 2) break;
                        if (bType == 0x24)                        // CS_INTERFACE
                        {
                            int sub = cfg[p + 2];
                            if (sub == 0x06 && bLength >= 21)     // VC_EXTENSION_UNIT
                            {
                                xuCount++;
                                log.Add("--- Extension Unit #" + xuCount + " ---");
                                log.Add("  bUnitID      : " + cfg[p + 3]);
                                log.Add("  bNumControls : " + cfg[p + 20]);
                                log.Add("  GUID (LE)    : " + GuidFromRawLE(cfg, p + 4).ToString());
                                log.Add("  GUID (raw)   : " + GuidRawOrder(cfg, p + 4));
                                log.Add("  bytes        : " + BitConverter.ToString(cfg, p + 4, 16));
                                log.Add("");
                            }
                        }
                        p += bLength;
                    }
                    if (xuCount == 0) log.Add("[!] No VC_EXTENSION_UNIT descriptors present.");
                    else log.Add("Total extension units: " + xuCount);
                }
            }
            finally { CloseHandle(h); }
        }

        if (!found) log.Add("[!] Device not found on any hub port.");
        return log;
    }
}
'@

Add-Type -TypeDefinition $cs -Language CSharp | Out-Null

$v = [Convert]::ToUInt16($VendorId, 16)
$p = [Convert]::ToUInt16($ProductId, 16)
[UsbDump]::Run($v, $p) | ForEach-Object { Write-Output $_ }
