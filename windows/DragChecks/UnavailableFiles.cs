using System;
using System.Runtime.InteropServices;
using System.Windows;
using Com = System.Runtime.InteropServices.ComTypes;

namespace NotchBase.DragChecks;

// Delayed rendering can fail after the source has advertised CF_HDROP.
// Expose text as well, so the test detects a fallback to the display name.
[ComVisible(true), Guid("00000121-0000-0000-C000-000000000046")]
[InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
public interface IDropSource
{
    [PreserveSig] int QueryContinueDrag([MarshalAs(UnmanagedType.Bool)] bool escape, uint keys);
    [PreserveSig] int GiveFeedback(uint effect);
}

[ComVisible(true), ClassInterface(ClassInterfaceType.None)]
public sealed class UnavailableFiles : IDropSource, Com.IDataObject
{
    private readonly Com.IDataObject payload;
    private int reads;

    public UnavailableFiles(string[] files)
    {
        var formats = new DataObject(DataFormats.FileDrop, files);
        formats.SetData(DataFormats.UnicodeText, "file display name");
        payload = (Com.IDataObject)formats;
    }

    internal DragDropEffects Send()
    {
        int hr = DoDragDrop(this, this, 1, out uint effect);
        Marshal.ThrowExceptionForHR(hr);
        if (reads == 0) throw new InvalidOperationException("The app never requested the advertised files.");
        return (DragDropEffects)effect;
    }

    [DllImport("ole32.dll")]
    private static extern int DoDragDrop(Com.IDataObject data, IDropSource source, uint allowed, out uint effect);

    public int QueryContinueDrag(bool escape, uint keys) => escape ? 0x40101 : (keys & 1) == 0 ? 0x40100 : 0;
    public int GiveFeedback(uint effect) => 0x40102;

    public void GetData(ref Com.FORMATETC format, out Com.STGMEDIUM medium)
    {
        if (format.cfFormat == 15)
        {
            reads++;
            throw new COMException("Cannot render CF_HDROP", unchecked((int)0x8007007A));
        }
        payload.GetData(ref format, out medium);
    }

    public void GetDataHere(ref Com.FORMATETC f, ref Com.STGMEDIUM m) => throw new NotSupportedException();
    public int QueryGetData(ref Com.FORMATETC f) => payload.QueryGetData(ref f);
    public int GetCanonicalFormatEtc(ref Com.FORMATETC f, out Com.FORMATETC result) =>
        payload.GetCanonicalFormatEtc(ref f, out result);
    public void SetData(ref Com.FORMATETC f, ref Com.STGMEDIUM m, bool release) => payload.SetData(ref f, ref m, release);
    public Com.IEnumFORMATETC EnumFormatEtc(Com.DATADIR direction) => payload.EnumFormatEtc(direction);
    public int DAdvise(ref Com.FORMATETC f, Com.ADVF flags, Com.IAdviseSink sink, out int connection) =>
        payload.DAdvise(ref f, flags, sink, out connection);
    public void DUnadvise(int connection) => payload.DUnadvise(connection);
    public int EnumDAdvise(out Com.IEnumSTATDATA? e) => payload.EnumDAdvise(out e);
}
