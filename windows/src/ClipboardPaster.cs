using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;
using System.Windows.Forms;

namespace HotPaste
{
    /// <summary>
    /// Inserts text into the focused field of the foreground app: puts it on the clipboard, sends
    /// Ctrl+V, then brings the user's previous clipboard back. The text is offered with delayed
    /// rendering, so we know when the target app has actually read it and restore only after that.
    /// Lives on the UI thread (a message-only window receives the clipboard messages).
    /// </summary>
    internal sealed class ClipboardPaster : NativeWindow, IDisposable
    {
        private const int MinRestoreMs = 500;    // never earlier than this after Ctrl+V
        private const int AfterReadMs = 150;     // ...and this long after the app read the text
        private const int MaxRestoreMs = 3000;   // the app never read it (field does not take text)
        private const int ModifierWaitMs = 600;  // waiting for the user to release Ctrl/Shift/Alt

        private static readonly uint FmtExcludeFromMonitor = Native.RegisterClipboardFormat("ExcludeClipboardContentFromMonitorProcessing");
        private static readonly uint FmtViewerIgnore = Native.RegisterClipboardFormat("Clipboard Viewer Ignore");
        private static readonly uint FmtHistory = Native.RegisterClipboardFormat("CanIncludeInClipboardHistory");
        private static readonly uint FmtCloud = Native.RegisterClipboardFormat("CanUploadToCloudClipboard");

        private sealed class SavedFormat
        {
            public uint Format;
            public byte[] Data;
        }

        private readonly System.Windows.Forms.Timer restoreTimer = new System.Windows.Forms.Timer();
        private List<SavedFormat> saved;     // the user's clipboard while one of our pastes is in flight
        private string pendingText;          // rendered on demand (WM_RENDERFORMAT)
        private DateTime pasteStart;

        public ClipboardPaster()
        {
            CreateHandle(new CreateParams { Parent = Native.HWND_MESSAGE });
            restoreTimer.Tick += (s, e) => Restore();
        }

        public void Insert(string text)
        {
            var deadline = DateTime.UtcNow.AddMilliseconds(ModifierWaitMs);
            WhenModifiersReleased(deadline, () => Paste(PhraseText.ToCrLf(text)));
        }

        /// <summary>Ctrl+V sent while the user still holds Shift/Alt would become another shortcut.</summary>
        private static void WhenModifiersReleased(DateTime deadline, Action action)
        {
            bool held = Native.IsDown(Native.VK_SHIFT) || Native.IsDown(Native.VK_CONTROL) || Native.IsDown(Native.VK_MENU)
                        || Native.IsDown(Native.VK_LWIN) || Native.IsDown(Native.VK_RWIN);
            if (!held || DateTime.UtcNow >= deadline)
            {
                action();
                return;
            }
            var timer = new System.Windows.Forms.Timer { Interval = 15 };
            timer.Tick += (s, e) =>
            {
                timer.Dispose();
                WhenModifiersReleased(deadline, action);
            };
            timer.Start();
        }

        private void Paste(string text)
        {
            if (saved == null)
            {
                // Password managers mark secrets and clear them later; bringing one back would defeat that.
                // The marker is checked first, so such content is not even copied.
                bool sensitive = Native.IsClipboardFormatAvailable(FmtExcludeFromMonitor) || Native.IsClipboardFormatAvailable(FmtViewerIgnore);
                saved = sensitive ? new List<SavedFormat>() : Snapshot();
            }
            if (!OpenClipboardRetry())
            {
                Log.Write("clipboard is locked by another app, paste skipped");
                System.Media.SystemSounds.Beep.Play();
                return;
            }
            try
            {
                Native.EmptyClipboard(); // we are the owner from here on
                Native.SetClipboardData(Native.CF_UNICODETEXT, IntPtr.Zero); // delayed rendering
                SetBytes(FmtExcludeFromMonitor, new byte[] { 0 }); // clipboard managers skip it
                SetBytes(FmtHistory, BitConverter.GetBytes(0));    // not in Win+V history
                SetBytes(FmtCloud, BitConverter.GetBytes(0));      // not synced to other devices
            }
            finally
            {
                Native.CloseClipboard();
            }
            pendingText = text;
            pasteStart = DateTime.UtcNow;
            ScheduleRestore(MaxRestoreMs);

            var m = Native.Marker;
            Native.Send(
                Native.Key(Native.VK_CONTROL, false, m), Native.Key(Native.VK_V, false, m),
                Native.Key(Native.VK_V, true, m), Native.Key(Native.VK_CONTROL, true, m));
        }

        private void ScheduleRestore(int delayMs)
        {
            restoreTimer.Stop();
            restoreTimer.Interval = Math.Max(1, delayMs);
            restoreTimer.Start();
        }

        protected override void WndProc(ref Message m)
        {
            if (m.Msg == Native.WM_RENDERFORMAT && (uint)m.WParam.ToInt64() == Native.CF_UNICODETEXT)
            {
                // The clipboard is already open on behalf of the reader: just hand over the data.
                if (pendingText != null) SetUnicodeText(pendingText);
                var sinceStart = (int)(DateTime.UtcNow - pasteStart).TotalMilliseconds;
                ScheduleRestore(Math.Max(MinRestoreMs - sinceStart, AfterReadMs));
                return;
            }
            if (m.Msg == Native.WM_RENDERALLFORMATS)
            {
                // We are going away while still owning delayed data: render it so it is not lost.
                if (Native.OpenClipboard(Handle))
                {
                    if (Native.GetClipboardOwner() == Handle && pendingText != null) SetUnicodeText(pendingText);
                    Native.CloseClipboard();
                }
                return;
            }
            base.WndProc(ref m);
        }

        /// <summary>Full copy of the current clipboard (used by the self-test to leave the user's clipboard intact).</summary>
        public object Backup()
        {
            return Snapshot();
        }

        public void RestoreBackup(object backup)
        {
            var items = (List<SavedFormat>)backup;
            if (!OpenClipboardRetry()) return;
            try
            {
                Native.EmptyClipboard();
                foreach (var item in items) SetBytes(item.Format, item.Data);
            }
            finally
            {
                Native.CloseClipboard();
            }
        }

        /// <summary>Restores right away if a restore is pending (used on exit).</summary>
        public void Flush()
        {
            if (restoreTimer.Enabled) Restore();
        }

        private void Restore()
        {
            restoreTimer.Stop();
            var items = saved;
            saved = null;
            pendingText = null;
            // Someone copied something new in the meantime: theirs wins.
            if (items == null || Native.GetClipboardOwner() != Handle) return;
            if (!OpenClipboardRetry())
            {
                Log.Write("clipboard is locked by another app, previous contents not restored");
                return;
            }
            try
            {
                Native.EmptyClipboard();
                foreach (var item in items) SetBytes(item.Format, item.Data);
                // The original is already in Win+V history: do not add it twice.
                if (items.Count > 0 && !items.Exists(f => f.Format == FmtHistory)) SetBytes(FmtHistory, BitConverter.GetBytes(0));
            }
            finally
            {
                Native.CloseClipboard();
            }
        }

        // MARK: clipboard helpers

        private bool OpenClipboardRetry()
        {
            for (int i = 0; i < 20; i++)
            {
                if (Native.OpenClipboard(Handle)) return true;
                Thread.Sleep(15);
            }
            return false;
        }

        /// <summary>Formats whose data is not a plain memory block (GDI handles, private data).</summary>
        private static bool IsHandleFormat(uint format)
        {
            switch (format)
            {
                case 2: case 3: case 9: case 14:            // CF_BITMAP, CF_METAFILEPICT, CF_PALETTE, CF_ENHMETAFILE
                case 0x80: case 0x82: case 0x83: case 0x8E: // CF_OWNERDISPLAY, CF_DSP*
                    return true;
            }
            return format >= 0x0200 && format <= 0x03FF;   // CF_PRIVATEFIRST..CF_GDIOBJLAST
        }

        private List<SavedFormat> Snapshot()
        {
            var result = new List<SavedFormat>();
            if (!OpenClipboardRetry()) return result;
            try
            {
                uint format = 0;
                while ((format = Native.EnumClipboardFormats(format)) != 0)
                {
                    if (IsHandleFormat(format)) continue;
                    var handle = Native.GetClipboardData(format);
                    if (handle == IntPtr.Zero) continue;
                    var size = (long)Native.GlobalSize(handle).ToUInt64();
                    if (size <= 0 || size > 256L * 1024 * 1024) continue;
                    var pointer = Native.GlobalLock(handle);
                    if (pointer == IntPtr.Zero) continue;
                    try
                    {
                        var data = new byte[size];
                        Marshal.Copy(pointer, data, 0, (int)size);
                        result.Add(new SavedFormat { Format = format, Data = data });
                    }
                    finally
                    {
                        Native.GlobalUnlock(handle);
                    }
                }
            }
            finally
            {
                Native.CloseClipboard();
            }
            return result;
        }

        private static void SetUnicodeText(string text)
        {
            SetBytes(Native.CF_UNICODETEXT, Encoding.Unicode.GetBytes(text + "\0"));
        }

        /// <summary>Clipboard must be open. Ownership of the memory passes to the system on success.</summary>
        private static void SetBytes(uint format, byte[] data)
        {
            var handle = Native.GlobalAlloc(Native.GMEM_MOVEABLE, new UIntPtr((ulong)Math.Max(1, data.Length)));
            if (handle == IntPtr.Zero) return;
            var pointer = Native.GlobalLock(handle);
            if (pointer == IntPtr.Zero)
            {
                Native.GlobalFree(handle);
                return;
            }
            Marshal.Copy(data, 0, pointer, data.Length);
            Native.GlobalUnlock(handle);
            if (Native.SetClipboardData(format, handle) == IntPtr.Zero) Native.GlobalFree(handle);
        }

        public void Dispose()
        {
            Flush();
            restoreTimer.Dispose();
            DestroyHandle();
        }
    }
}
