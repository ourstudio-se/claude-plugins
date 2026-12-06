# SessionStart hook, Windows: the same OSC 7577 report as herdr-claude-resume.sh.
# herdr-claude-resume.sh hands the hook input here when it runs under Git Bash.
#
# On Windows herdr-core reads the report from the ConPTY output, checks that the
# pid descends from the terminal's first process, and on recovery runs argv
# through PowerShell. A hook's stdout goes to Claude, not the console, so this
# attaches to claude.exe's console and writes the report there.
#
# Every path exits 0 so Claude always starts. The token is never printed.

$ErrorActionPreference = 'Stop'
try {
    $token = $env:OSC7577_TOKEN
    if (-not $token) { exit 0 }

    $raw = [Console]::In.ReadToEnd()
    $hook = $raw | ConvertFrom-Json
    if ($hook.PSObject.Properties['agent_id']) { exit 0 }
    $sid = [string]$hook.session_id
    if ($sid -notmatch '^[0-9A-Fa-f-]+$') { exit 0 }
    $cwd = [string]$hook.cwd
    if (-not $cwd -or -not [IO.Path]::IsPathRooted($cwd) -or -not (Test-Path -LiteralPath $cwd -PathType Container)) {
        $cwd = (Get-Location).ProviderPath
    }

    Add-Type -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Text;

public static class HerdrResume {
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    struct PROCESSENTRY32W {
        public uint dwSize, cntUsage, th32ProcessID;
        public IntPtr th32DefaultHeapID;
        public uint th32ModuleID, cntThreads, th32ParentProcessID;
        public int pcPriClassBase;
        public uint dwFlags;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 260)] public string szExeFile;
    }
    [DllImport("kernel32.dll", SetLastError = true)] static extern IntPtr CreateToolhelp32Snapshot(uint flags, uint pid);
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode)] static extern bool Process32FirstW(IntPtr snap, ref PROCESSENTRY32W e);
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode)] static extern bool Process32NextW(IntPtr snap, ref PROCESSENTRY32W e);
    [DllImport("kernel32.dll")] static extern bool CloseHandle(IntPtr h);
    [DllImport("kernel32.dll")] static extern bool FreeConsole();
    [DllImport("kernel32.dll")] static extern bool AttachConsole(uint pid);
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    static extern IntPtr CreateFileW(string name, uint access, uint share, IntPtr sa, uint disposition, uint flags, IntPtr template);
    [DllImport("kernel32.dll")] static extern bool GetConsoleMode(IntPtr h, out uint mode);
    [DllImport("kernel32.dll")] static extern bool SetConsoleMode(IntPtr h, uint mode);
    [DllImport("kernel32.dll")] static extern bool WriteFile(IntPtr h, byte[] buf, uint len, out uint written, IntPtr overlapped);

    // The nearest claude.exe above this process, or 0.
    public static uint FindClaude(uint self) {
        var parent = new Dictionary<uint, uint>();
        var name = new Dictionary<uint, string>();
        IntPtr snap = CreateToolhelp32Snapshot(2 /* TH32CS_SNAPPROCESS */, 0);
        if (snap == new IntPtr(-1)) return 0;
        try {
            var e = new PROCESSENTRY32W();
            e.dwSize = (uint)Marshal.SizeOf(typeof(PROCESSENTRY32W));
            for (bool ok = Process32FirstW(snap, ref e); ok; ok = Process32NextW(snap, ref e)) {
                parent[e.th32ProcessID] = e.th32ParentProcessID;
                name[e.th32ProcessID] = e.szExeFile;
            }
        } finally { CloseHandle(snap); }
        uint pid = self;
        for (int i = 0; i < 16 && parent.ContainsKey(pid); i++) {
            pid = parent[pid];
            string n;
            if (pid == 0 || !name.TryGetValue(pid, out n)) return 0;
            if (string.Equals(n, "claude.exe", StringComparison.OrdinalIgnoreCase)) return pid;
        }
        return 0;
    }

    // Writes text to the console of process pid, as output.
    public static bool WriteToConsoleOf(uint pid, string text) {
        FreeConsole();
        if (!AttachConsole(pid)) return false;
        IntPtr h = CreateFileW("CONOUT$", 0xC0000000 /* read|write */, 3 /* share read|write */, IntPtr.Zero, 3 /* OPEN_EXISTING */, 0, IntPtr.Zero);
        if (h == new IntPtr(-1)) { FreeConsole(); return false; }
        try {
            uint mode;
            bool haveMode = GetConsoleMode(h, out mode);
            // ENABLE_PROCESSED_OUTPUT | ENABLE_VIRTUAL_TERMINAL_PROCESSING, so ConPTY passes the sequence on.
            if (haveMode) SetConsoleMode(h, mode | 0x1 | 0x4);
            byte[] bytes = Encoding.ASCII.GetBytes(text);
            uint written;
            bool ok = WriteFile(h, bytes, (uint)bytes.Length, out written, IntPtr.Zero) && written == bytes.Length;
            if (haveMode) SetConsoleMode(h, mode);
            return ok;
        } finally { CloseHandle(h); FreeConsole(); }
    }
}
'@

    $owner = [HerdrResume]::FindClaude([uint32]$PID)
    if ($owner -eq 0) { exit 0 }

    $bin = (Get-Process -Id $owner).Path
    if (-not $bin) { $bin = 'claude' }

    function B64([string]$s) { [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($s)) }
    $time = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds()
    $body = "pid=${owner}:time=${time}:argv=$(B64 $bin),$(B64 '--resume'),$(B64 $sid):cwd=$(B64 $cwd)"
    $sha = [Security.Cryptography.SHA256]::Create()
    $hash = $sha.ComputeHash([Text.Encoding]::UTF8.GetBytes("${body}:$token"))
    $mac = -join ($hash | ForEach-Object { $_.ToString('x2') })

    $esc = [char]27
    if (-not [HerdrResume]::WriteToConsoleOf($owner, "$esc]7577;${body}:mac=$mac$esc\")) { exit 0 }

    if ($env:HC_TERMINAL_ID) { & hc label $env:HC_TERMINAL_ID "claude.session=$sid" *> $null }
} catch {}
exit 0
