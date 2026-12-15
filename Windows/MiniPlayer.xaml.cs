using System;
using System.IO;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Interop;
using System.Windows.Media;
using System.Windows.Media.Animation;
using System.Windows.Media.Imaging;
using System.Windows.Shapes;
using Forms = System.Windows.Forms;

public partial class MiniPlayer : Window
{
    Uri? requested;
    Color stationColor;
    bool animated;

    public MiniPlayer()
    {
        InitializeComponent();
        IsVisibleChanged += (_, _) =>
        {
            if (!IsVisible) Animate(false);
        };
    }

    public void Present()
    {
        if (!IsVisible)
        {
            // Screen and cursor coordinates are physical pixels, WPF uses device-independent units.
            var handle = new WindowInteropHelper(this).EnsureHandle();
            var mouse = Forms.Cursor.Position;
            var work = Forms.Screen.FromPoint(mouse).WorkingArea;
            var transform = HwndSource.FromHwnd(handle)!.CompositionTarget.TransformFromDevice;
            var area = Rect.Transform(new Rect(work.X, work.Y, work.Width, work.Height), transform);
            var cursor = transform.Transform(new Point(mouse.X, mouse.Y));
            Left = Math.Max(area.Left, Math.Min(cursor.X - Width / 2, area.Right - Width - 8));
            Top = Math.Max(area.Top, Math.Min(cursor.Y - Height, area.Bottom - Height - 8));
            Show();
        }
        Activate();
    }

    void MovePlayer(object sender, MouseButtonEventArgs e)
    {
        if (e.ButtonState == MouseButtonState.Pressed) DragMove();
    }

    void Dismiss(object sender, EventArgs e)
    {
        if (!Topmost) Hide();
    }

    void PinPlayer(object sender, RoutedEventArgs e)
    {
        Topmost = !Topmost;
        Pin.Foreground = Topmost ? Brushes.Coral : Brushes.White;
        Pin.ToolTip = Topmost ? "Unpin mini player" : "Pin above other windows";
        System.Windows.Automation.AutomationProperties.SetName(Pin, (string)Pin.ToolTip);
    }

    void ClosePlayer(object sender, RoutedEventArgs e) => Hide();
    void KeyPressed(object sender, KeyEventArgs e)
    {
        if (e.Key == Key.Escape) Hide();
    }

    void Animate(bool playing)
    {
        if (playing == animated) return;
        animated = playing;
        int index = 0;
        foreach (Rectangle bar in Wave.Children)
        {
            bar.Height = index == 1 ? 12 : 6;
            bar.BeginAnimation(HeightProperty, playing && SystemParameters.ClientAreaAnimation ?
                new DoubleAnimation(4, 16, TimeSpan.FromMilliseconds(240 + index * 83))
                { AutoReverse = true, RepeatBehavior = RepeatBehavior.Forever } : null);
            index++;
        }
    }

    internal void Refresh(Station station, Show? show, bool followed, string state, string action,
                        bool playing, DateTimeOffset time, double seconds)
    {
        StateLabel.Text = state;
        Wave.Visibility = playing ? Visibility.Visible : Visibility.Collapsed;
        Animate(playing && IsVisible);
        StationButton.Content = "BBC " + station.Name + "  ▾";
        TitleLabel.Text = show?.Title ?? "Live radio";
        TitleLabel.ToolTip = TitleLabel.Text;
        Fallback.Text = "♫";
        Heart.Visibility = show?.SeriesId == null ? Visibility.Collapsed : Visibility.Visible;
        Heart.Content = followed ? "\uEB52" : "\uEB51";
        Heart.Foreground = followed ? Brushes.Coral : Brushes.White;
        Heart.ToolTip = (followed ? "Unfollow " : "Follow ") + show?.Name;
        System.Windows.Automation.AutomationProperties.SetName(Heart, (string)Heart.ToolTip);
        PlayButton.Content = action switch { "Pause" => "\uE769", "Cancel" => "\uE71A", _ => "\uE768" };
        PlayButton.ToolTip = action;
        System.Windows.Automation.AutomationProperties.SetName(PlayButton, action);
        if (!Position.IsMouseCaptureWithin && !Position.IsKeyboardFocusWithin)
            Position.Value = seconds < 35 ? 0 : -seconds / 60;
        if (Position.IsMouseCaptureWithin || Position.IsKeyboardFocusWithin)
        {
            seconds = -Position.Value * 60;
            time = DateTimeOffset.UtcNow.AddSeconds(-seconds);
        }
        Clock.Text = time.LocalDateTime.ToString("HH:mm");
        Delay.Text = seconds < 35 ? "" : Radio.Delay(seconds);
        stationColor = (Color)ColorConverter.ConvertFromString(station.Color);
        if (Cover.ImageSource == null) SetTint(stationColor);
        if (requested != show?.Image) LoadCover(show?.Image);
    }

    void SetTint(Color color) => Tint.Color = Color.FromRgb((byte)(color.R * .65), (byte)(color.G * .65), (byte)(color.B * .65));

    async void LoadCover(Uri? url)
    {
        requested = url;
        Cover.ImageSource = null;
        SetTint(stationColor);
        if (url == null) return;
        try
        {
            var bytes = await Radio.Client.GetByteArrayAsync(url);
            if (requested != url) return;
            using var stream = new MemoryStream(bytes);
            var image = new BitmapImage();
            image.BeginInit();
            image.CacheOption = BitmapCacheOption.OnLoad;
            image.StreamSource = stream;
            image.DecodePixelWidth = 640;
            image.EndInit();
            image.Freeze();
            Cover.ImageSource = image;
            var pixels = new FormatConvertedBitmap(image, PixelFormats.Bgra32, null, 0);
            int stride = pixels.PixelWidth * 4;
            var data = new byte[stride * pixels.PixelHeight];
            pixels.CopyPixels(data, stride, 0);
            int r = 0, g = 0, b = 0, count = 0;
            for (int i = 0; i < data.Length; i += 4 * 29)
            {
                b += data[i]; g += data[i + 1]; r += data[i + 2]; count++;
            }
            SetTint(Color.FromRgb((byte)(r / count), (byte)(g / count), (byte)(b / count)));
        }
        catch (Exception) { /* Keep the station colour when artwork is unavailable. */ }
    }
}
