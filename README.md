<h1 align="center">Logitech C922 LED Control for Windows</h1>

<p align="center">
  <img alt="Windows 10 | 11" src="https://img.shields.io/badge/Windows-10%20%7C%2011-%230078D4.svg?style=for-the-badge">
  <img alt="PowerShell" src="https://img.shields.io/badge/PowerShell-%235391FE.svg?style=for-the-badge">
  <img alt="C#" src="https://img.shields.io/badge/C%23-%23239120.svg?style=for-the-badge">
  <img alt=".NET Framework" src="https://img.shields.io/badge/.NET-%235C2D91.svg?style=for-the-badge&logo=.net&logoColor=white">
  <a href="LICENSE"><img alt="License" src="https://img.shields.io/github/license/solareonk/logitech-c922-led-windows?style=for-the-badge"></a>
</p>

<p align="center">
  <img alt="No admin" src="https://img.shields.io/badge/no%20admin-required-%232EA043.svg?style=flat-square">
  <img alt="No driver" src="https://img.shields.io/badge/no%20driver-replacement-%232EA043.svg?style=flat-square">
  <img alt="No registry" src="https://img.shields.io/badge/no%20registry-edits-%232EA043.svg?style=flat-square">
</p>

Turn the activity LED on a **Logitech C922 Pro Stream Webcam** off (or on, or blinking) on Windows — no admin rights, no registry edits, no driver replacement, no tape over the lens.

Every guide you'll find online for this uses values that **do not work on the C922**. This repo has the correct ones, verified by observation, plus the tools used to find them so you can do the same for any other UVC webcam.

## Quick start

```powershell
.\c922-led.ps1 -Mode Off
```

That's it. Run `.\c922-led.ps1` with no arguments for an interactive console. The setting resets when the camera is unplugged or the PC sleeps or reboots; see [Important caveat](#important-caveat).

## Contents

- [The problem](#the-problem)
- [The values](#the-values-c922-pro-stream-webcam-vid_046d--pid_085c)
- [Usage](#usage)
- [Smart App Control](#smart-app-control)
- [Building the optional executable](#building-the-optional-executable)
- [Important caveat](#important-caveat)
- [How it works](#how-it-works)
- [Finding the values for a different camera](#finding-the-values-for-a-different-camera)
- [Other extension units found on the C922](#other-extension-units-found-on-the-c922)
- [Verified on](#verified-on)

---

## The problem

The C922's white LED lights whenever the camera streams. On Linux this is a solved problem — `v4l2-ctl --set-ctrl=led1_mode=0`. On Windows it has been an open question for years:

- [motioneyeos#1826 — "Can't turn LED Off HD Pro Webcam C920"](https://github.com/motioneye-project/motioneyeos/issues/1826) — closed as `invalid`, Windows never addressed
- [OBS Forums — "How to turn off led light in Logitech c922?"](https://obsproject.com/forum/threads/how-to-turn-off-led-light-in-logitech-c922.65753/) — no working answer
- Logitech Webcam Software had an LED toggle, but was never released for the C922 and is long discontinued
- G HUB and Logitech Capture have no LED control

The control exists in the camera's firmware. Windows just doesn't hand you a UI for it.

---

## The values (C922 Pro Stream Webcam, `VID_046D` / `PID_085C`)

| Field | Value |
| --- | --- |
| Extension Unit GUID | `ffe52d21-8030-4e2c-82d9-f587d00540bd` (`bUnitID` 11) |
| Control selector | `9` |
| Data length | 5 bytes |
| Mode byte | index **1** |
| Mode values | `0` = Off, `1` = On, `2` = Blinking, `3` = Auto |

Observed default: `01-03-01-18-06` — byte 1 is `03` (Auto), matching stock behaviour.

### Why every existing guide fails

Guides derived from Linux's `uvcdynctrl` / [`logitech.xml`](https://github.com/mpls/libwebcam/blob/master/uvcdynctrl/data/046d/logitech.xml) use the old Logitech "User HW Control" extension unit. The C922 does not expose it:

| | Old Logitech XU (all existing guides) | C922 actual |
| --- | --- | --- |
| GUID | `63610682-5070-49ab-b8cc-b3855e8d221f` | `ffe52d21-8030-4e2c-82d9-f587d00540bd` |
| Selector | `1` | **`9`** |
| Length | 3 bytes | **5 bytes** |
| Mode byte | index 0 | **index 1** |

Send the old GUID and `usbvideo.sys` answers `ERROR_SET_NOT_FOUND` (1170) — the property set simply isn't there.

---

## Usage

The PowerShell script is the recommended entry point — see [Smart App Control](#smart-app-control) for why a self-built `.exe` may refuse to start on Windows 11.

### Interactive console

```powershell
.\c922-led.ps1
```

```
  +--------------------------------------------+
  |   Logitech C922 / C920 LED Control          |
  +--------------------------------------------+

  LED is currently : Auto

  Commands:
    off      LED never lights
    on       LED always lit
    auto     stock behaviour - lit only while streaming
    blink    LED blinks
    status   read the current mode
    help     show this help
    exit     quit

  > off
  OK - LED set to Off
  >
```

### One-shot

```powershell
.\c922-led.ps1 -Mode Off
.\c922-led.ps1 -Mode Auto
.\c922-led.ps1 -Mode Status
```

Exit codes: `0` success, `1` camera not found, `2` camera rejected the write.

To put it on your desktop, make a shortcut to:

```
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "C:\path\to\c922-led.ps1"
```

---

## Smart App Control

On Windows 11, [Smart App Control](https://support.microsoft.com/en-us/topic/what-is-smart-app-control-285ea03d-fa88-4495-bf75-c251c8e4446a) blocks executables it cannot attribute to a trusted publisher. A `C922Led.exe` you built yourself has no code-signing certificate, so SAC refuses to run it:

> We blocked C922Led.exe because we could not verify its publisher to confirm it was safe to run.

**Use `c922-led.ps1` instead.** `powershell.exe` is signed by Microsoft, so the script runs normally. It is the same code — both issue the same `IOCTL_KS_PROPERTY` calls — only the file Windows is asked to execute differs.

**Do not turn Smart App Control off to work around this.** SAC cannot be re-enabled once disabled; the only way back is a clean Windows reinstall. It is not a reasonable trade for a small utility, and the script path works without touching it.

Signing the binary is not a practical fix either: SAC wants a commercial code-signing certificate plus established cloud reputation. A self-signed certificate does not satisfy it.

To check your own state:

```powershell
(Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\CI\Policy').VerifiedAndReputablePolicyState
```

`0` = off, `1` = enforced, `2` = evaluation mode.

---

## Building the optional executable

The `.exe` is only worth building if Smart App Control is off or in evaluation mode on your machine. It behaves identically to the script.

No release binary is published here — build it yourself in one command. No SDK needed: this compiles with the C# compiler that ships inside .NET Framework, present on every Windows install.

```powershell
.\build.ps1
```

Or directly:

```
%SystemRoot%\Microsoft.NET\Framework64\v4.0.30319\csc.exe /nologo /target:exe /optimize+ /out:C922Led.exe src\C922Led.cs
```

---

## Important caveat

**The setting is volatile.** It resets to `Auto` whenever the camera is unplugged, the machine reboots, or the machine resumes from sleep — the USB device is re-enumerated and the firmware returns to its default. Resume-from-S3 resetting the mode was confirmed by observation.

That's the camera's firmware, not a bug here — the same is true of `v4l2-ctl` on Linux. Re-run the tool afterwards, or wire it to a Scheduled Task triggered at logon.

A corollary worth stating plainly: with the LED off you lose the hardware indicator that the camera is live. Windows still shows a camera icon in the system tray while the camera is in use, and **Settings → Privacy & security → Camera → Recent activity** lists which apps used it and when.

---

## How it works

`usbvideo.sys` — the in-box Windows UVC driver — exposes every USB Video Class **Extension Unit** as a KS property set on a topology node of type `KSNODETYPE_DEV_SPECIFIC`. Microsoft's documentation is explicit about this:

> The USB Video Class driver exposes Extension Units as nodes in the USB Video KS proxy filter. The Extension Unit controls are further exposed in user mode as a property set on the node, which is of type KSNODETYPE_DEV_SPECIFIC. The GUID of the property set matches the GUID of the Extension Unit descriptor.
>
> — [Extension Unit Plug-In Architecture](https://learn.microsoft.com/en-us/windows-hardware/drivers/stream/extension-unit-plug-in-architecture)

Two consequences that make this whole thing possible:

1. **No registration is required.** The INF/`.rgs` plumbing described in those docs is only for COM plug-in DLLs that render property pages. Raw `KSPROPERTY` access needs nothing — no registry keys, no admin, no signed driver.
2. **Property ID = UVC control selector.** Extension unit control IDs map one-to-one onto KS property IDs, starting at 1. (ID 0 is `KSPROPERTY_EXTENSION_UNIT_INFO`.)

So the sequence is:

1. Enumerate `KSCATEGORY_CAPTURE` device interfaces via SetupAPI, pick the Logitech one (`vid_046d`, `mi_00`)
2. `CreateFile` on the interface path
3. `IOCTL_KS_PROPERTY` (`0x002F0003`) with `KSPROPSETID_Topology` / `KSPROPERTY_TOPOLOGY_NODES` to list node types, and collect the indices whose type GUID is `KSNODETYPE_DEV_SPECIFIC`
4. `IOCTL_KS_PROPERTY` again with a `KSP_NODE` struct — `Set` = the extension unit GUID, `Id` = the control selector, `Flags` = `KSPROPERTY_TYPE_GET|SET` **plus `KSPROPERTY_TYPE_TOPOLOGY`**, `NodeId` = the node index

```c
typedef struct {
    GUID  Set;        // extension unit GUID from the USB descriptor
    ULONG Id;         // UVC control selector
    ULONG Flags;      // KSPROPERTY_TYPE_SET | KSPROPERTY_TYPE_TOPOLOGY
    ULONG NodeId;     // index of the DEV_SPECIFIC node
    ULONG Reserved;
} KSP_NODE;
```

Read-modify-write is used for the set: the current 5 bytes are fetched, only byte 1 is changed, and the rest are preserved.

---

## Finding the values for a different camera

The two discovery tools in [`tools/`](tools) are the reusable part of this repo. They work on any UVC device, not just Logitech.

### 1. Dump the extension unit descriptors

```powershell
.\tools\usb-xu-dump.ps1 -VendorId 046D -ProductId 085C
```

This walks the USB hubs with `IOCTL_USB_GET_DESCRIPTOR_FROM_NODE_CONNECTION` (the same call USBView makes), finds your device by VID/PID, and parses every `VC_EXTENSION_UNIT` descriptor out of the configuration descriptor:

```
--- Extension Unit #5 ---
  bUnitID      : 11
  bNumControls : 2
  GUID (LE)    : ffe52d21-8030-4e2c-82d9-f587d00540bd
  GUID (raw)   : 212de5ff-3080-2c4e-82d9-f587d00540bd
  bytes        : 21-2D-E5-FF-30-80-2C-4E-82-D9-F5-87-D0-05-40-BD
```

Both byte orders are printed. UVC stores the GUID as 16 raw bytes, and Windows reads the first three fields little-endian — **use the `GUID (LE)` line**.

### 2. Map every readable control

```powershell
.\tools\xu-probe.ps1
```

For every XU GUID × every `DEV_SPECIFIC` node × selectors 1–20 × lengths 1–16, it issues a `GET_CUR` and reports what answers. `GET` only — nothing is written to your camera.

```
XU ffe52d21-8030-4e2c-82d9-f587d00540bd  -> node 6
    sel  9  len  5  = 01-03-01-18-06
    sel 15  len  2  = 00-00
```

Two responding selectors, matching `bNumControls: 2` from the descriptor. Note that `bNumControls` counts supported controls, **not** the highest selector number — Microsoft's "number them continuously from 1 to n" guidance describes the spec, not what shipping firmware actually does.

### 3. Identify the LED and confirm it

Look for a control whose current value contains a byte in `0..3`. Then verify unambiguously:

- With **no app using the camera**, set the candidate byte to `1` (On). If the LED lights while nothing is streaming, that's your control.
- Or with an app **actively streaming**, set it to `0` (Off). If the LED goes dark mid-stream, that's conclusive.

The second test is the stronger one. Don't test with a value of `3` (Auto) — it's indistinguishable from the default.

> **A word of caution.** Writing to extension unit controls you haven't identified is not risk-free; some vendor XUs handle firmware update or calibration data. Read (`GET_CUR`) freely — it's harmless — but be deliberate about what you write to. Prefer units with a small `bNumControls` and values that look like mode flags.

---

## Other extension units found on the C922

Dumped for reference — most are undocumented. Contributions welcome if you map any of them.

| bUnitID | GUID | Controls |
| --- | --- | --- |
| 6 | `23e49ed0-1178-4f31-ae52-d2fb8a8d3b48` | 10 |
| 8 | `69678ee4-410f-40db-a850-7420d7d8240e` | 7 |
| 9 | `1f5d4ca9-de11-4487-840d-50933c8ec8d1` | 17 |
| 10 | `49e40215-f434-47fe-b158-0e885023e51b` | 7 |
| **11** | **`ffe52d21-8030-4e2c-82d9-f587d00540bd`** | **2 — LED lives here** |
| 12 | `a29e7641-de04-47e3-8b2b-f4341aff003b` | 11 |

Unit 8 (`69678ee4-…`) is Logitech's known H.264/UVC video pipe extension.

---

## Verified on

- Logitech C922 Pro Stream Webcam, `USB\VID_046D&PID_085C`, driver `usbvideo` via Logitech `oem74.inf` (`lwcusb.inf`) v1.4.40.0
- Windows 11 Home Single Language 26200
- Confirmed by direct observation: the LED went dark while the camera was actively streaming to Discord

The C920 very likely uses the same unit — it shares this firmware generation — but this is **untested** there. If you try it, please open an issue with your results and the output of `usb-xu-dump.ps1`.

---

## License

MIT — see [LICENSE](LICENSE).
