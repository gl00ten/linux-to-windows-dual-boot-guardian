// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Linux-to-Windows Dual Boot Guardian contributors
using System;
using System.Text;
using System.Runtime.InteropServices;
using System.ComponentModel;

public class UefiWatch {
    const string Namespace = "{8BE4DF61-93CA-11D2-AA0D-00E098032B8C}";

    [StructLayout(LayoutKind.Sequential)]
    struct Privileges {
        public uint Count;
        public uint LuidLow;
        public int LuidHigh;
        public uint Attributes;
    }

    [DllImport("kernel32.dll")]
    static extern IntPtr GetCurrentProcess();

    [DllImport("kernel32.dll")]
    static extern bool CloseHandle(IntPtr handle);

    [DllImport("advapi32.dll", SetLastError=true)]
    static extern bool OpenProcessToken(
        IntPtr process, uint access, out IntPtr token);

    [DllImport("advapi32.dll", SetLastError=true)]
    static extern bool LookupPrivilegeValue(
        string system, string name, out long luid);

    [DllImport("advapi32.dll", SetLastError=true)]
    static extern bool AdjustTokenPrivileges(
        IntPtr token, bool disable, ref Privileges state,
        uint length, IntPtr previous, IntPtr returned);

    [DllImport("kernel32.dll", CharSet=CharSet.Unicode, SetLastError=true)]
    static extern uint GetFirmwareEnvironmentVariableEx(
        string name, string guid, byte[] buffer,
        uint size, out uint attributes);

    [DllImport("kernel32.dll", CharSet=CharSet.Unicode, SetLastError=true)]
    static extern bool SetFirmwareEnvironmentVariableEx(
        string name, string guid, byte[] buffer,
        uint size, uint attributes);

    public static void Enable() {
        IntPtr token;
        if (!OpenProcessToken(GetCurrentProcess(), 0x28, out token))
            throw new Win32Exception();

        try {
            long luid;
            if (!LookupPrivilegeValue(null, "SeSystemEnvironmentPrivilege", out luid))
                throw new Win32Exception();

            Privileges p = new Privileges();
            p.Count = 1;
            p.LuidLow = unchecked((uint)luid);
            p.LuidHigh = (int)(luid >> 32);
            p.Attributes = 2;

            if (!AdjustTokenPrivileges(token, false, ref p, 0, IntPtr.Zero, IntPtr.Zero))
                throw new Win32Exception();

            int error = Marshal.GetLastWin32Error();
            if (error != 0) throw new Win32Exception(error);

        } finally {
            CloseHandle(token);
        }
    }

    static byte[] Read(string name, bool optional, out uint attributes) {
        byte[] buffer = new byte[65536];

        uint n = GetFirmwareEnvironmentVariableEx(
            name, Namespace, buffer,
            (uint)buffer.Length, out attributes);

        if (n == 0) {
            int error = Marshal.GetLastWin32Error();
            if (optional && (error == 203 || error == 2))
                return null;
            throw new Win32Exception(error);
        }

        Array.Resize(ref buffer, (int)n);
        return buffer;
    }

    public static bool Exists(string name) {
        uint attributes;
        return Read(name, true, out attributes) != null;
    }

    public static ushort[] Numbers(string name) {
        uint attributes;
        byte[] data = Read(name, false, out attributes);

        if (data.Length % 2 != 0)
            throw new InvalidOperationException("Invalid EFI variable");

        ushort[] values = new ushort[data.Length / 2];

        for (int i = 0; i < values.Length; i++)
            values[i] = BitConverter.ToUInt16(data, i * 2);

        return values;
    }

    public class BootEntry {
        public ushort Number;
        public bool Active;
        public string Partition;
        public string Path;
    }

    public static BootEntry Entry(ushort number) {
        uint attributes;
        byte[] b = Read("Boot" + number.ToString("X4"), true, out attributes);

        if (b == null) return null;
        return ParseEntry(number, b);
    }

    public static BootEntry ParseEntry(ushort number, byte[] b) {
        if (b == null || b.Length < 8) throw new InvalidOperationException("Invalid boot entry");

        int length = BitConverter.ToUInt16(b, 4);
        int p = 6;

        while (p + 1 < b.Length && (b[p] != 0 || b[p + 1] != 0))
            p += 2;

        if (p + 1 >= b.Length)
            throw new InvalidOperationException("Invalid boot description");

        p += 2;
        int end = p + length;

        if (end > b.Length)
            throw new InvalidOperationException("Invalid device path");

        BootEntry result = new BootEntry();
        result.Number = number;
        result.Active = (BitConverter.ToUInt32(b, 0) & 1) != 0;
        result.Path = "";

        while (p + 4 <= end) {
            int type = b[p];
            int subtype = b[p + 1];
            int size = BitConverter.ToUInt16(b, p + 2);

            if (size < 4 || p + size > end)
                throw new InvalidOperationException("Invalid device node");

            if (type == 4 && subtype == 1 && size >= 42 && b[p + 41] == 2) {
                byte[] guid = new byte[16];
                Array.Copy(b, p + 24, guid, 0, 16);
                result.Partition = new Guid(guid).ToString();
            }

            if (type == 4 && subtype == 4)
                result.Path += Encoding.Unicode.GetString(
                    b, p + 4, size - 4).TrimEnd('\0');

            p += size;
        }

        if (p != end) throw new InvalidOperationException("Truncated device path");
        return result;
    }

    public static void SelfTest() {
        Guid partition = new Guid("11111111-2222-3333-4444-555555555555");
        string path = @"\EFI\Example\grubx64.efi";
        byte[] description = Encoding.Unicode.GetBytes("Example\0");
        byte[] file = Encoding.Unicode.GetBytes(path + "\0");
        int deviceLength = 42 + 4 + file.Length + 4;
        byte[] data = new byte[6 + description.Length + deviceLength];
        Array.Copy(BitConverter.GetBytes((uint)1), 0, data, 0, 4);
        Array.Copy(BitConverter.GetBytes((ushort)deviceLength), 0, data, 4, 2);
        Array.Copy(description, 0, data, 6, description.Length);
        int offset = 6 + description.Length;
        data[offset] = 4; data[offset+1] = 1; data[offset+2] = 42;
        Array.Copy(partition.ToByteArray(), 0, data, offset+24, 16);
        data[offset+40] = 2; data[offset+41] = 2;
        offset += 42;
        data[offset] = 4; data[offset+1] = 4;
        Array.Copy(BitConverter.GetBytes((ushort)(4+file.Length)), 0, data, offset+2, 2);
        Array.Copy(file, 0, data, offset+4, file.Length);
        offset += 4 + file.Length;
        data[offset] = 127; data[offset+1] = 255; data[offset+2] = 4;
        BootEntry entry = ParseEntry(0x0009, data);
        if (entry.Number != 9 || !entry.Active || entry.Partition != partition.ToString() || entry.Path != path)
            throw new InvalidOperationException("EFI load option fixture failed");
        bool invalidRejected = false;
        try { ParseEntry(9, new byte[7]); } catch (InvalidOperationException) { invalidRejected = true; }
        if (!invalidRejected) throw new InvalidOperationException("Malformed entry was not rejected");
    }

    public static void WriteOrder(ushort[] expected, ushort[] desired) {
        uint attributes;
        byte[] old = Read("BootOrder", false, out attributes);

        if (attributes != 7 || old.Length != expected.Length * 2 || desired.Length == 0 || desired.Length > 32768)
            throw new InvalidOperationException("Unexpected BootOrder state");

        for (int i = 0; i < expected.Length; i++)
            if (BitConverter.ToUInt16(old, i * 2) != expected[i] ||
                Array.IndexOf(desired, expected[i]) < 0)
                throw new InvalidOperationException("BootOrder changed unexpectedly");

        byte[] data = new byte[desired.Length * 2];

        for (int i = 0; i < desired.Length; i++)
            Array.Copy(BitConverter.GetBytes(desired[i]), 0, data, i * 2, 2);

        if (!SetFirmwareEnvironmentVariableEx(
            "BootOrder", Namespace, data, (uint)data.Length, attributes))
            throw new Win32Exception();
    }
}
