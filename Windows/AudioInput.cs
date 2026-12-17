using System;
using System.Runtime.InteropServices;
using System.Threading;
using LibVLCSharp.Shared;

sealed class AudioInput(Broadcast source, CancellationToken token) : MediaInput
{
    byte[] data = [];
    int offset;
    public override bool Open(out ulong size) { size = ulong.MaxValue; return true; }
    public override bool Seek(ulong offset) => false;
    public override void Close() { }

    // VLC calls Read on its own thread. Never propagate exceptions across the native boundary.
    public override int Read(IntPtr buffer, uint length)
    {
        try
        {
            if (token.IsCancellationRequested) return 0;
            if (offset == data.Length)
            {
                data = source.Next(token).GetAwaiter().GetResult();
                offset = 0;
            }
            if (token.IsCancellationRequested) return 0;
            int n = (int)Math.Min(length, data.Length - offset);
            Marshal.Copy(data, offset, buffer, n);
            offset += n;
            return n;
        }
        catch (OperationCanceledException) when (token.IsCancellationRequested) { return 0; }
        catch (Exception) { return -1; }
    }
}
