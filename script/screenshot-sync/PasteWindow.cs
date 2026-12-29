using System.Drawing.Imaging;
using System.Runtime.InteropServices;

// Compare visible RGB pixels, not file encoding, alpha padding, or clipboard sequence numbers.
sealed class PasteWindow : Form
{
    internal string? SourceFile;
    [DllImport("user32.dll")] static extern uint GetClipboardSequenceNumber();

    public static bool SamePixels(Bitmap a, Bitmap b)
    {
        if (a.Size != b.Size) return false;
        var rect = new Rectangle(Point.Empty, a.Size);
        var first = a.LockBits(rect, ImageLockMode.ReadOnly, PixelFormat.Format24bppRgb);
        try
        {
            var second = b.LockBits(rect, ImageLockMode.ReadOnly, PixelFormat.Format24bppRgb);
            try
            {
                var row = new byte[a.Width * 3];
                var other = new byte[row.Length];
                for (int y = 0; y < rect.Height; y++)
                {
                    Marshal.Copy(first.Scan0 + y * first.Stride, row, 0, row.Length);
                    Marshal.Copy(second.Scan0 + y * second.Stride, other, 0, row.Length);
                    if (!row.AsSpan().SequenceEqual(other)) return false;
                }
                return true;
            }
            finally { b.UnlockBits(second); }
        }
        finally { a.UnlockBits(first); }
    }

    protected override void WndProc(ref Message m)
    {
        // WM_APP + 47: requested by PastePath.ahk only on image paste.
        if (m.Msg != 0x802F) { base.WndProc(ref m); return; }
        m.Result = 0;
        if (SourceFile == null || Text.Length == 0) return;
        try
        {
            using var image = Clipboard.GetImage();
            uint seq = GetClipboardSequenceNumber();
            if (image is not Bitmap bitmap) return;
            using var source = new Bitmap(SourceFile);
            m.Result = SamePixels(source, bitmap) && seq == GetClipboardSequenceNumber() ? 1 : 2;
        }
        catch (Exception ex) when (ex is IOException or ExternalException or ArgumentException
            or UnauthorizedAccessException or OutOfMemoryException) { m.Result = 0; }
    }
}
