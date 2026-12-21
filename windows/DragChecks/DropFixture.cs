using System;
using System.Threading;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Threading;
using Point = System.Drawing.Point;

namespace NotchBase.DragChecks;

/// An independent OLE source and destination window. The test uses the same file drop
/// format as Explorer and has no reference to any product assembly.
internal sealed class DropFixture : IDisposable
{
    private readonly TaskCompletionSource<Point> location = new(TaskCreationOptions.RunContinuationsAsynchronously);
    private readonly TaskCompletionSource<DragDropEffects> sent = new(TaskCreationOptions.RunContinuationsAsynchronously);
    private readonly TaskCompletionSource<string[]> received = new(TaskCreationOptions.RunContinuationsAsynchronously);
    private readonly Thread ui;
    private Dispatcher? dispatcher;
    public Task<Point> Location => location.Task;
    public Task<DragDropEffects> Sent => sent.Task;
    public Task<string[]> Received => received.Task;
    public ManualResetEventSlim Started { get; } = new();

    public DropFixture(string[] files)
    {
        ui = new Thread(() => Show(files)) { IsBackground = true };
        ui.SetApartmentState(ApartmentState.STA);
        ui.Start();
    }

    private void Show(string[] files)
    {
        try
        {
            dispatcher = Dispatcher.CurrentDispatcher;
            var work = SystemParameters.WorkArea;
            var zone = new Border
            {
                AllowDrop = true,
                Background = Brushes.WhiteSmoke,
                Child = new TextBlock
                {
                    Text = "File drop test",
                    HorizontalAlignment = HorizontalAlignment.Center,
                    VerticalAlignment = VerticalAlignment.Center
                }
            };
            var window = new Window
            {
                Title = "External OLE fixture", Content = zone, Topmost = true,
                WindowStyle = WindowStyle.None, ResizeMode = ResizeMode.NoResize,
                Width = 160, Height = 88, Left = work.Left + 12, Top = work.Bottom - 100
            };
            window.ContentRendered += (_, _) =>
            {
                var position = zone.PointToScreen(new System.Windows.Point(36, 50));
                location.TrySetResult(new Point((int)position.X, (int)position.Y));
            };
            zone.PreviewMouseLeftButtonDown += (_, e) =>
            {
                e.Handled = true;
                Started.Set();
                var data = new DataObject(DataFormats.FileDrop, files);
                sent.TrySetResult(DragDrop.DoDragDrop(zone, data, DragDropEffects.Copy));
            };
            static void AcceptFiles(object sender, DragEventArgs e)
            {
                e.Effects = e.Data.GetDataPresent(DataFormats.FileDrop) ? DragDropEffects.Copy : DragDropEffects.None;
                e.Handled = true;
            }
            zone.PreviewDragEnter += AcceptFiles;
            zone.PreviewDragOver += AcceptFiles;
            zone.PreviewDrop += (_, e) =>
            {
                var paths = e.Data.GetData(DataFormats.FileDrop) as string[];
                e.Effects = paths == null ? DragDropEffects.None : DragDropEffects.Copy;
                e.Handled = true;
                received.TrySetResult(paths ?? []);
            };
            window.Show();
            Dispatcher.Run();
            window.Close();
        }
        catch (Exception e)
        {
            location.TrySetException(e);
            sent.TrySetException(e);
            received.TrySetException(e);
        }
    }

    public void Dispose()
    {
        dispatcher?.BeginInvokeShutdown(DispatcherPriority.Normal);
        ui.Join(TimeSpan.FromSeconds(3));
        Started.Dispose();
    }
}
