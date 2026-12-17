using System;
using System.Linq;
using System.Threading;
using System.Windows;
using System.Windows.Input;
using System.Windows.Threading;
using LibVLCSharp.Shared;

public partial class MainWindow : Window
{
    [STAThread]
    public static void Main()
    {
        try
        {
            Core.Initialize();
            new Application().Run(new MainWindow());
        }
        catch (Exception e)
        {
            MessageBox.Show("Extract the entire Relay folder before running.\n" + e.GetBaseException().Message, "Relay");
        }
    }

    readonly LibVLC vlc = new("--no-video");
    readonly DispatcherTimer timer = new() { Interval = TimeSpan.FromSeconds(1) };
    MediaPlayer? player;
    AudioInput? input;
    CancellationTokenSource playback = new(), listings = new();
    Station Current => (Station)Stations.SelectedItem;
    Show[] shows = [];
    DateTimeOffset start, refresh;
    DateTimeOffset? pendingTarget;
    DateTimeOffset Playhead => start.AddMilliseconds(Math.Max(0, player?.Time ?? 0));
    bool loading, applyVolume;

    public MainWindow()
    {
        InitializeComponent();
        Stations.ItemsSource = Station.Load();
        Stations.SelectedIndex = 0;
        SetupTray();
        PreviewKeyDown += TransportShortcut;
        mini.PreviewKeyDown += TransportShortcut;
        timer.Tick += (_, _) => Update();
        timer.Start();
        Closed += (_, _) =>
        {
            timer.Stop();
            DisposeTray();
            listings.Cancel();
            listings.Dispose();
            Stop();
            playback.Dispose();
            vlc.Dispose();
        };
    }

    void SelectStation(object sender, RoutedEventArgs e)
    {
        replayLookup.Cancel();
        Heading.Text = Current.Name;
        shows = [];
        Search.Clear();
        Timeline.Minimum = mini.Position.Minimum = -360;
        RewindLabel.Text = "Up to 6 hours ago";
        listening = null;
        Recent.ItemsSource = null;
        Programme.Text = "";
        LoadSchedule();
        if (player != null || loading) Play(null);
        else Status.Text = "Ready";
        Update();
    }

    async void LoadSchedule()
    {
        listings.Cancel();
        listings.Dispose();
        listings = new();
        var token = listings.Token;
        Hint.Text = "Loading schedule…";
        try
        {
            refresh = Radio.NextRefresh(DateTimeOffset.UtcNow);
            var result = await Radio.Schedule(Current, token, shows);
            if (token.IsCancellationRequested) return;
            shows = result;
            Hint.Text = "Double-click a programme to play from the start. Times are local.";
            Update();
        }
        catch (Exception) when (token.IsCancellationRequested) { }
        catch (Exception)
        {
            if (refresh <= DateTimeOffset.UtcNow) refresh = DateTimeOffset.UtcNow.AddMinutes(10);
            Hint.Text = "Schedule unavailable. Live playback is still available.";
        }
    }

    void Stop()
    {
        replayLookup.Cancel();
        playback.Cancel();
        player?.Stop();
        player?.Dispose();
        player = null;
        input?.Dispose();
        input = null;
        pendingTarget = null;
        loading = false;
        Toggle.Content = "Play";
    }

    async void Play(DateTimeOffset? target, bool requireStart = false)
    {
        Stop();
        playback.Dispose();
        playback = new();
        var token = playback.Token;
        Status.Text = "Connecting…";
        pendingTarget = target;
        loading = true;
        Toggle.Content = "Cancel";
        Update();
        try
        {
            var parts = await Radio.Load(Current, token);
            if (token.IsCancellationRequested) return;
            var minutes = Radio.RewindMinutes(parts, DateTimeOffset.UtcNow);
            Timeline.Minimum = mini.Position.Minimum = -minutes;
            RewindLabel.Text = minutes >= 360 ? "6 hours ago" : $"{(int)minutes} min ago";
            if (!Radio.CanStart(parts, target, requireStart))
            {
                Stop();
                Status.Text = "Programme start unavailable in the rewind stream. If the show just began, try again shortly.";
                MessageBox.Show(Status.Text, "Relay");
                return;
            }
            var index = Radio.Position(parts, target);
            start = parts[index].Start;
            input = new(new Broadcast(Current, parts, index), token);
            using var media = new Media(vlc, input);
            media.AddOption(":demux=ts");
            player = new MediaPlayer(vlc);
            if (!player.Play(media)) throw new InvalidOperationException();
            player.Volume = volume;
            applyVolume = true;
            loading = false;
            Toggle.Content = "Pause";
        }
        catch (Exception) when (token.IsCancellationRequested) { }
        catch (Exception) { Failed(); }
    }

    void Failed()
    {
        Stop();
        Status.Text = "Playback failed. Press Play to retry.";
    }

    void FilterRecent(object sender, RoutedEventArgs e) => RefreshRecent(DateTimeOffset.UtcNow);

    void RefreshRecent(DateTimeOffset now)
    {
        var recent = Radio.Recent(shows, now, Search.Text);
        if (Recent.ItemsSource is not Show[] visible || !recent.SequenceEqual(visible))
        {
            var selection = Recent.SelectedItem;
            Recent.ItemsSource = recent.ToArray();
            Recent.SelectedItem = selection;
        }
    }

    void Update()
    {
        var now = DateTimeOffset.UtcNow;
        sleep.Tick(now, PauseForSleep);
        if (now >= refresh) LoadSchedule();
        RefreshRecent(now);
        var time = player == null ? pendingTarget ?? now : Playhead;
        listening = shows.LastOrDefault(s => s.Start <= time && time < s.End);
        Programme.Text = listening?.Title ?? "";
        if (player?.State is VLCState.Ended or VLCState.Error) { Failed(); return; }
        RefreshMini(time, (now - time).TotalSeconds);
        if (player == null) return;
        if (applyVolume && player.State == VLCState.Playing)
        {
            player.Volume = volume;
            applyVolume = false;
        }
        var behind = now - time;
        var live = behind.TotalSeconds < 35;
        if (!Timeline.IsMouseCaptureWithin && !Timeline.IsKeyboardFocusWithin)
            Timeline.Value = live ? 0 : -behind.TotalMinutes;
        Status.Text = player.State switch
        {
            VLCState.Paused => "Paused",
            VLCState.Playing => live ? "●  LIVE" : $"{time.LocalDateTime:HH:mm:ss}   ·   {Radio.Delay(behind.TotalSeconds)}",
            _ => "Connecting…"
        };
    }

    void TransportShortcut(object sender, KeyEventArgs e)
    {
        var action = PlayerShortcuts.Resolve(e.Key.ToString(), Keyboard.Modifiers == ModifierKeys.Control,
            Keyboard.FocusedElement is System.Windows.Controls.Primitives.TextBoxBase, e.IsRepeat);
        switch (action)
        {
            case PlayerAction.Toggle: PlayPause(sender, e); break;
            case PlayerAction.Back: Skip(-30); break;
            case PlayerAction.Forward: Skip(30); break;
            case PlayerAction.Live: Play(null); break;
            default: return;
        }
        e.Handled = true;
    }

    void PlayPause(object sender, RoutedEventArgs e)
    {
        replayLookup.Cancel();
        if (loading) { Stop(); Status.Text = "Ready"; }
        else if (player == null) Play(null);
        else
        {
            bool resume = player.State == VLCState.Paused;
            player.SetPause(!resume);
            Toggle.Content = resume ? "Pause" : "Resume";
        }
        Update();
    }

    void Seek(object sender, RoutedEventArgs e)
    {
        if (e is KeyEventArgs && Keyboard.Modifiers != ModifierKeys.None) return;
        if (e is KeyEventArgs k && k.Key is not (Key.Left or Key.Right or Key.Home or Key.End or Key.PageUp or Key.PageDown)) return;
        var slider = (System.Windows.Controls.Slider)sender;
        Play(slider.Value >= 0 ? null : DateTimeOffset.UtcNow.AddMinutes(slider.Value));
        (slider == Timeline ? Toggle : mini.PlayButton).Focus();
    }
    void Live(object sender, RoutedEventArgs e) => Play(null);
    void Skip(int seconds)
    {
        var now = DateTimeOffset.UtcNow;
        Play(Radio.Skip(player == null ? pendingTarget : Playhead, seconds, now));
    }
    void Back(object sender, RoutedEventArgs e) => Skip(-30);
    void Forward(object sender, RoutedEventArgs e) => Skip(30);
    void Replay(object sender, RoutedEventArgs e)
    {
        if (Recent.SelectedItem is Show show) Play(show.Start, requireStart:true);
    }
    void ReplayKey(object sender, KeyEventArgs e)
    {
        if (e.Key == Key.Enter) Replay(sender, e);
    }
}
