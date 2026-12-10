// Launcher dos perfis full no Windows, compilado pelo claude-profiler com o
// Add-Type do PowerShell (lib/windows.sh, win_launcher_ensure).
//
// Toda cópia do Claude fora do pacote da Store usa a mesma identidade de janela
// (AppUserModelID "electron.app.Claude") e cria para si um atalho "Claude.lnk",
// sem ícone próprio, com essa identidade. O Windows tira o ícone e o
// agrupamento da barra de tarefas do atalho com a identidade da janela: o perfil
// perdia o ícone a partir da segunda vez que abria, e perfis diferentes se
// agrupavam. Este launcher abre o Claude e, enquanto ele roda, dá a cada janela
// do perfil a identidade do atalho do perfil.
//
// Uso: claude-profiler-launcher.exe <aumid> <claude.exe> [args...]
//      claude-profiler-launcher.exe --set-shortcut-aumid <atalho.lnk> <aumid>
using System;
using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;

public static class ClaudeProfilerLauncher
{
    [ComImport, Guid("886D8EEB-8CF2-4446-8D02-CDBA1DBDCF99"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IPropertyStore
    {
        [PreserveSig] int GetCount(out uint count);
        [PreserveSig] int GetAt(uint index, out PropertyKey key);
        [PreserveSig] int GetValue(ref PropertyKey key, out PropVariant value);
        [PreserveSig] int SetValue(ref PropertyKey key, ref PropVariant value);
        [PreserveSig] int Commit();
    }

    [StructLayout(LayoutKind.Sequential, Pack = 4)]
    struct PropertyKey { public Guid fmtid; public uint pid; }

    // PROPVARIANT com uma string (VT_LPWSTR): 16 bytes em 32 bits, 24 em 64.
    [StructLayout(LayoutKind.Explicit)]
    struct PropVariant
    {
        [FieldOffset(0)] public ushort vt;
        [FieldOffset(8)] public IntPtr ptr;
        [FieldOffset(16)] public IntPtr pad;
    }

    const ushort VT_LPWSTR = 31;
    static readonly Guid IID_IPropertyStore = new Guid("886D8EEB-8CF2-4446-8D02-CDBA1DBDCF99");
    static PropertyKey AumidKey() // PKEY_AppUserModel_ID
    {
        PropertyKey k;
        k.fmtid = new Guid("9F4C2855-9F79-4B39-A8D0-E1D42DE1D5F3");
        k.pid = 5;
        return k;
    }

    [DllImport("shell32.dll")]
    static extern int SHGetPropertyStoreForWindow(IntPtr hwnd, ref Guid riid, [MarshalAs(UnmanagedType.Interface)] out IPropertyStore store);
    [DllImport("shell32.dll", CharSet = CharSet.Unicode)]
    static extern int SHGetPropertyStoreFromParsingName(string path, IntPtr bindCtx, int flags, ref Guid riid, [MarshalAs(UnmanagedType.Interface)] out IPropertyStore store);
    [DllImport("ole32.dll")]
    static extern int PropVariantClear(ref PropVariant pv);
    delegate bool EnumWindowsProc(IntPtr hwnd, IntPtr lParam);
    [DllImport("user32.dll")]
    static extern bool EnumWindows(EnumWindowsProc callback, IntPtr lParam);
    [DllImport("user32.dll")]
    static extern uint GetWindowThreadProcessId(IntPtr hwnd, out uint pid);

    static string GetAumid(IPropertyStore store)
    {
        PropertyKey key = AumidKey();
        PropVariant pv;
        if (store.GetValue(ref key, out pv) != 0) return null;
        string s = pv.vt == VT_LPWSTR ? Marshal.PtrToStringUni(pv.ptr) : null;
        PropVariantClear(ref pv);
        return s;
    }

    static bool SetAumid(IPropertyStore store, string aumid, bool commit)
    {
        PropertyKey key = AumidKey();
        PropVariant pv = new PropVariant();
        pv.vt = VT_LPWSTR;
        pv.ptr = Marshal.StringToCoTaskMemUni(aumid);
        try { return store.SetValue(ref key, ref pv) == 0 && (!commit || store.Commit() == 0); }
        finally { Marshal.FreeCoTaskMem(pv.ptr); }
    }

    // Aspas no padrão do Windows (CommandLineToArgvW), para repassar os
    // argumentos ao claude.exe exatamente como chegaram.
    static string Quote(string s)
    {
        if (s.Length > 0 && s.IndexOfAny(new[] { ' ', '\t', '"' }) < 0) return s;
        StringBuilder sb = new StringBuilder("\"");
        int backslashes = 0;
        foreach (char c in s)
        {
            if (c == '\\') { backslashes++; continue; }
            if (c == '"') sb.Append('\\', backslashes * 2 + 1);
            else sb.Append('\\', backslashes);
            sb.Append(c);
            backslashes = 0;
        }
        return sb.Append('\\', backslashes * 2).Append('"').ToString();
    }

    public static int Main(string[] args)
    {
        Guid iid = IID_IPropertyStore;
        IPropertyStore store;

        if (args.Length == 3 && args[0] == "--set-shortcut-aumid")
        {
            if (SHGetPropertyStoreFromParsingName(args[1], IntPtr.Zero, 2 /* GPS_READWRITE */, ref iid, out store) != 0) return 1;
            try { return SetAumid(store, args[2], true) ? 0 : 1; }
            finally { Marshal.ReleaseComObject(store); }
        }
        if (args.Length < 2) return 2;

        string aumid = args[0];
        StringBuilder cmdline = new StringBuilder();
        for (int i = 2; i < args.Length; i++) cmdline.Append(i > 2 ? " " : "").Append(Quote(args[i]));
        ProcessStartInfo psi = new ProcessStartInfo(args[1], cmdline.ToString());
        psi.UseShellExecute = false;
        Process claude = Process.Start(psi);
        uint target = (uint)claude.Id;

        // As janelas do Claude pertencem ao processo principal. Se ele já estava
        // aberto, este sai logo (a instância aberta assume) e o launcher também.
        while (!claude.HasExited)
        {
            EnumWindows(delegate (IntPtr hwnd, IntPtr lParam)
            {
                uint pid;
                GetWindowThreadProcessId(hwnd, out pid);
                if (pid != target) return true;
                Guid wiid = IID_IPropertyStore;
                IPropertyStore ws;
                if (SHGetPropertyStoreForWindow(hwnd, ref wiid, out ws) != 0) return true;
                try { if (GetAumid(ws) != aumid) SetAumid(ws, aumid, false); }
                finally { Marshal.ReleaseComObject(ws); }
                return true;
            }, IntPtr.Zero);
            Thread.Sleep(300);
        }
        return 0;
    }
}
