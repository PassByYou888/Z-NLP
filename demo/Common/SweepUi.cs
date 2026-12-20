// SweepUi.cs - the native side of the demo UI sweep.
//
// Why this exists: enumerating a Lazarus window from PowerShell costs about 300 ms per child
// control (and one-off several seconds on the first callback), because every P/Invoke and every
// object construction is interpreted.  Walking the control tree in C# and handing back a flat
// text table makes the same sweep roughly twenty times faster, which is the difference between
// an hour and a few minutes for 89 demos.
//
// Everything here is read-only except Click / Resize / Close, which exist so the sweep can take
// the mouse and drive the window the way a person would.

using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Text;

namespace NlpSweep
{
    public class SweepUi
    {
        [StructLayout(LayoutKind.Sequential)]
        public struct RECT { public int Left, Top, Right, Bottom; }

        [StructLayout(LayoutKind.Sequential)]
        public struct POINT { public int X, Y; }

        [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
        public struct LOGFONT
        {
            public int lfHeight, lfWidth, lfEscapement, lfOrientation, lfWeight;
            public byte lfItalic, lfUnderline, lfStrikeOut, lfCharSet, lfOutPrecision,
                        lfClipPrecision, lfQuality, lfPitchAndFamily;
            [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string lfFaceName;
        }

        public delegate bool EnumProc(IntPtr h, IntPtr l);

        [DllImport("user32.dll")] static extern bool EnumWindows(EnumProc cb, IntPtr l);
        [DllImport("user32.dll")] static extern bool EnumChildWindows(IntPtr p, EnumProc cb, IntPtr l);
        [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
        [DllImport("user32.dll")] static extern bool GetWindowRect(IntPtr h, out RECT r);
        [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr h);
        [DllImport("user32.dll")] public static extern bool IsWindow(IntPtr h);
        [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
        [DllImport("user32.dll")] static extern bool SetWindowPos(IntPtr h, IntPtr a, int x, int y, int cx, int cy, uint f);
        [DllImport("user32.dll")] public static extern bool PostMessage(IntPtr h, uint msg, IntPtr w, IntPtr l);
        [DllImport("user32.dll")] static extern bool SetCursorPos(int x, int y);
        [DllImport("user32.dll")] static extern void mouse_event(uint flags, int dx, int dy, uint data, IntPtr extra);
        [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetClassName(IntPtr h, StringBuilder sb, int max);
        [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetWindowText(IntPtr h, StringBuilder sb, int max);
        [DllImport("user32.dll")] static extern IntPtr SendMessage(IntPtr h, uint msg, IntPtr w, IntPtr l);
        [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern IntPtr SendMessage(IntPtr h, uint msg, IntPtr w, StringBuilder l);
        [DllImport("user32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
        static extern IntPtr SendMessageTimeout(IntPtr h, uint msg, IntPtr w, StringBuilder l, uint flags, uint timeout, out IntPtr result);
        [DllImport("user32.dll", SetLastError = true, EntryPoint = "SendMessageTimeoutW")]
        static extern IntPtr SendMessageTimeoutPtr(IntPtr h, uint msg, IntPtr w, IntPtr l, uint flags, uint timeout, out IntPtr result);
        [DllImport("user32.dll")] static extern IntPtr GetParent(IntPtr h);
        [DllImport("gdi32.dll", CharSet = CharSet.Unicode)] static extern int GetObject(IntPtr obj, int size, ref LOGFONT lf);

        const uint WM_GETTEXT = 0x000D;
        const uint WM_GETFONT = 0x0031;
        const uint WM_CLOSE = 0x0010;
        const uint WM_KEYDOWN = 0x0100;
        const uint WM_KEYUP = 0x0101;
        const uint MOUSEEVENTF_LEFTDOWN = 0x0002;
        const uint MOUSEEVENTF_LEFTUP = 0x0004;

        // Parent chain walking is needed to tell nesting (a panel holding a control) from a real
        // sibling overlap, so the parent handle has to be reachable from PowerShell.
        public static IntPtr ParentOf(IntPtr h)
        {
            return GetParent(h);
        }

        // Window rectangle as "left|top|width|height", or an empty string when the handle is gone.
        // Handed back as text because a struct out-parameter is awkward to read from PowerShell.
        public static string RectOf(IntPtr h)
        {
            RECT r;
            if (!GetWindowRect(h, out r)) return "";
            return (r.Left + "|" + r.Top + "|" + (r.Right - r.Left) + "|" + (r.Bottom - r.Top));
        }

        public static string FindMainInfo(int[] pids)
        {
            IntPtr h = FindMain(pids);
            return h == IntPtr.Zero ? "" : (h.ToInt64() + "|" + RectOf(h));
        }

        public static IntPtr FindMain(int[] pids)
        {
            var set = new HashSet<int>(pids);
            IntPtr best = IntPtr.Zero;
            long bestArea = 0;
            EnumWindows(delegate(IntPtr h, IntPtr l)
            {
                uint pid;
                GetWindowThreadProcessId(h, out pid);
                if (set.Contains((int)pid) && IsWindowVisible(h))
                {
                    RECT r;
                    if (GetWindowRect(h, out r))
                    {
                        long area = (long)(r.Right - r.Left) * (r.Bottom - r.Top);
                        if (area > bestArea) { bestArea = area; best = h; }
                    }
                }
                return true;
            }, IntPtr.Zero);
            return best;
        }

        // Geometry only: class and rectangle, no text and no font.  Text answers cost about 85 ms
        // per control on an LCL window and a first touch of a window can cost seconds, so callers
        // that only need the layout take this path and ask for text separately where it matters.
        public static string DumpRects(IntPtr root)
        {
            var sb = new StringBuilder(2048);
            EnumChildWindows(root, delegate(IntPtr h, IntPtr l)
            {
                if (!IsWindowVisible(h)) return true;
                RECT r;
                if (!GetWindowRect(h, out r)) return true;
                var cls = new StringBuilder(128);
                GetClassName(h, cls, 128);
                sb.Append(h.ToInt64()).Append('|')
                  .Append(GetParent(h).ToInt64()).Append('|')
                  .Append(Clean(cls.ToString())).Append('|')
                  .Append(r.Left).Append('|').Append(r.Top).Append('|')
                  .Append(r.Right - r.Left).Append('|').Append(r.Bottom - r.Top).Append('\n');
                return true;
            }, IntPtr.Zero);
            return sb.ToString();
        }

        // One line per visible child control:
        //   handle | parent | class | left | top | width | height | fontPt | text
        // Coordinates are screen coordinates; the caller subtracts the window origin.
        public static string Dump(IntPtr root, int dpi)
        {
            var sb = new StringBuilder(4096);
            var all = System.Diagnostics.Stopwatch.StartNew();
            int nodes = 0, vis = 0;
            EnumChildWindows(root, delegate(IntPtr h, IntPtr l)
            {
                nodes++;
                if (!IsWindowVisible(h)) return true;
                vis++;
                var one = System.Diagnostics.Stopwatch.StartNew();
                RECT r;
                if (!GetWindowRect(h, out r)) return true;
                var cls = new StringBuilder(128);
                GetClassName(h, cls, 128);
                // Only ask for text and font on the classes that carry either.  An LCL list view
                // answers WM_GETTEXT by rebuilding every row (21 s on a 400 row list) and answers
                // WM_GETFONT by recreating its handle (300 ms per panel), which together dominated
                // the whole sweep and told us nothing.
                string kNm = cls.ToString();
                bool tall = (r.Bottom - r.Top) > 60;
                // Text and font are fetched only from controls that carry a caption.  Measured on
                // these demos: an LCL combo box needs 24.8 s to answer WM_GETFONT, a list view
                // needs 21 s to answer WM_GETTEXT, and a memo pane rebuilds its whole content for
                // one text query -- all of which told us nothing and dominated the sweep.
                bool carries = (kNm.StartsWith("Edit") && !tall) ||
                               kNm.StartsWith("Static") || kNm == "Button";
                string text = carries ? TextOf(h) : "";
                double pt = 0;
                // WM_GETFONT is deliberately not queried: a freshly touched LCL window spent 24.8 s
                // answering it and every panel 300 ms, while the point size is already known from
                // the .lfm sources.  Font size therefore always reads 0 in the dump.
                sb.Append(h.ToInt64()).Append('|')
                  .Append(GetParent(h).ToInt64()).Append('|')
                  .Append(Clean(cls.ToString())).Append('|')
                  .Append(r.Left).Append('|').Append(r.Top).Append('|')
                  .Append(r.Right - r.Left).Append('|').Append(r.Bottom - r.Top).Append('|')
                  .Append(pt.ToString(System.Globalization.CultureInfo.InvariantCulture)).Append('|')
                  .Append(Clean(text)).Append('|')
                  .Append(one.ElapsedMilliseconds).Append('\n');
                return true;
            }, IntPtr.Zero);
            sb.Insert(0, "# total=" + all.ElapsedMilliseconds + "ms nodes=" + nodes + " visible=" + vis + "\n");
            return sb.ToString();
        }

        // True when the window's owner processes a trivial message within the timeout.  An LCL demo
        // that is analysing a corpus answers nothing for tens of seconds, and every synchronous call
        // we make to it (SetWindowPos above all) then blocks for exactly as long.  Asking "are you
        // responsive" is the only reliable way to know when it is safe to touch the window.
        public static bool IsResponsive(IntPtr h, int timeoutMs)
        {
            IntPtr ignored;
            IntPtr r = SendMessageTimeoutPtr(h, 0x0000 /*WM_NULL*/, IntPtr.Zero, IntPtr.Zero,
                                             0x0002 /*SMTO_ABORTIFHUNG*/, (uint)timeoutMs, out ignored);
            return r != IntPtr.Zero;
        }

        // Text via WM_GETTEXT with a hard timeout.  GetWindowText on a foreign window blocks until
        // the target answers, and a demo busy analysing a corpus answered one button caption after
        // 21 s; a 500 ms cap keeps the sweep moving and only costs a caption in the log when the
        // app happens to be busy at that instant.
        static string TextOf(IntPtr h)
        {
            IntPtr ignored;
            var sb = new StringBuilder(2048);
            SendMessageTimeout(h, WM_GETTEXT, (IntPtr)sb.Capacity, sb, 0x0002 /*SMTO_ABORTIFHUNG*/, 500, out ignored);
            return sb.ToString();
        }
        static string Clean(string s)
        {
            if (string.IsNullOrEmpty(s)) return "";
            var sb = new StringBuilder(s.Length);
            foreach (char c in s)
            {
                if (c == '\r' || c == '\n' || c == '\t' || c == '|') sb.Append(' ');
                else if (c < 32) sb.Append(' ');
                else sb.Append(c);
            }
            string t = sb.ToString();
            while (t.Contains("  ")) t = t.Replace("  ", " ");
            return t.Trim();
        }

        // Concatenated text of every edit-like control, used to see whether a click changed content.
        public static string TextSnapshot(IntPtr root)
        {
            var sb = new StringBuilder(1024);
            EnumChildWindows(root, delegate(IntPtr h, IntPtr l)
            {
                if (!IsWindowVisible(h)) return true;
                var cls = new StringBuilder(128);
                GetClassName(h, cls, 128);
                RECT rr;
                if (cls.ToString().StartsWith("Edit") && GetWindowRect(h, out rr) && (rr.Bottom - rr.Top) <= 60)
                {
                    string t = TextOf(h);
                    sb.Append(h.ToInt64()).Append('=').Append(t.Length).Append(':')
                      .Append(t.Length > 600 ? t.Substring(0, 600) : t).Append('|');
                }
                return true;
            }, IntPtr.Zero);
            return sb.ToString();
        }

        // Real mouse: move the pointer, press, release.
        public static void Click(int x, int y)
        {
            SetCursorPos(x, y);
            System.Threading.Thread.Sleep(60);
            mouse_event(MOUSEEVENTF_LEFTDOWN, 0, 0, 0, IntPtr.Zero);
            System.Threading.Thread.Sleep(40);
            mouse_event(MOUSEEVENTF_LEFTUP, 0, 0, 0, IntPtr.Zero);
        }

        public static bool Resize(IntPtr h, int x, int y, int cx, int cy)
        {
            return SetWindowPos(h, IntPtr.Zero, x, y, cx, cy, 0x0004);
        }

        public static void Close(IntPtr h)
        {
            PostMessage(h, WM_CLOSE, IntPtr.Zero, IntPtr.Zero);
        }

        // A click on "load file" or "save as" opens a modal dialog, which owns a top-level window
        // of its own.  The sweep has to notice it: the main window stops answering while the
        // dialog is up, every later click lands on the dialog instead of the toolbar, and the run
        // ends with a toolbar full of "dead" buttons that were never actually pressed.
        // Returns the smallest visible top-level window of the process that is not the main one.
        public static IntPtr FindPopup(IntPtr main)
        {
            if (main == IntPtr.Zero) return IntPtr.Zero;
            uint pid;
            GetWindowThreadProcessId(main, out pid);
            IntPtr best = IntPtr.Zero;
            long bestArea = long.MaxValue;
            EnumWindows(delegate(IntPtr h, IntPtr l)
            {
                if (h == main || !IsWindowVisible(h)) return true;
                uint p;
                GetWindowThreadProcessId(h, out p);
                if (p != pid) return true;
                RECT r;
                if (!GetWindowRect(h, out r)) return true;
                long area = (long)(r.Right - r.Left) * (r.Bottom - r.Top);
                if (area > 0 && area < bestArea) { bestArea = area; best = h; }
                return true;
            }, IntPtr.Zero);
            return best;
        }

        // Dismisses a modal dialog the way a person does it: Escape first, WM_CLOSE as the
        // fallback, so a file dialog that refuses WM_CLOSE still goes away.
        public static void ClosePopup(IntPtr h)
        {
            if (h == IntPtr.Zero) return;
            PostMessage(h, WM_KEYDOWN, (IntPtr)0x1B, IntPtr.Zero);
            PostMessage(h, WM_KEYUP, (IntPtr)0x1B, IntPtr.Zero);
            System.Threading.Thread.Sleep(250);
            if (IsWindow(h)) PostMessage(h, WM_CLOSE, IntPtr.Zero, IntPtr.Zero);
        }

        // The client area of a top-level window, in screen coordinates.
        // GetWindowRect includes the DWM resize border (about 8 px per side) and the title bar,
        // so child windows - whose coordinates start at the client origin - looked as if they
        // stuck out of the frame by exactly that border.  Every geometry check compares against
        // this rect instead, which is the space the controls actually live in.
        [DllImport("user32.dll")] static extern bool GetClientRect(IntPtr h, out RECT r);
        [DllImport("user32.dll")] static extern bool ClientToScreen(IntPtr h, ref POINT p);

        public static string ClientRectOnScreen(IntPtr h)
        {
            RECT r;
            if (!GetClientRect(h, out r)) return "";
            POINT p = new POINT();
            p.X = 0; p.Y = 0;
            if (!ClientToScreen(h, ref p)) return "";
            return (p.X + "|" + p.Y + "|" + (r.Right - r.Left) + "|" + (r.Bottom - r.Top));
        }    }
}
