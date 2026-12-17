using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using LibVLCSharp.Shared;
using Forms = System.Windows.Forms;

public partial class MainWindow
{
    readonly MiniPlayer mini = new();
    readonly Forms.NotifyIcon tray = new();
    bool shuttingDown;
    readonly FollowingLibrary library = new(Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "Relay", "Following.json"));
    List<FollowedShow> followed = [];
    readonly ReplayLookup replayLookup = new();
    Show? listening;
    readonly VolumeSetting volumeSetting = new(Path.Combine(
        Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "Relay", "Volume.txt"));
    int volume;

    readonly SleepTimer sleep = new();

    void SleepMenu(object sender, RoutedEventArgs e)
    {
        var menu = MenuFor(sender);
        foreach (int? minutes in new int?[] { 15, 30, 60, null })
        {
            if (minutes == null && sleep.Deadline == null) continue;
            var item = new MenuItem { Header = minutes == null ? "Cancel timer" : $"{minutes} minutes" };
            item.Click += (_, _) =>
            {
                sleep.Set(DateTimeOffset.UtcNow, minutes);
                mini.Sleep.Content = sleep.Deadline?.LocalDateTime.ToString("HH:mm") ?? "Sleep";
            };
            menu.Items.Add(item);
        }
        menu.IsOpen = true;
    }

    void PauseForSleep()
    {
        mini.Sleep.Content = "Sleep";
        replayLookup.Cancel();
        if (player?.State == VLCState.Playing)
        {
            player.SetPause(true);
            Toggle.Content = "Resume";
        }
        else if (loading || player != null && player.State != VLCState.Paused)
        {
            Stop();
            Status.Text = "Ready";
        }
    }

    void SetupTray()
    {
        try { followed = library.Load(); }
        catch (Exception) { MessageBox.Show("Could not read Following.json. Restore it and restart Relay to save changes.", "Relay"); }
        tray.Text = "Relay";
        tray.Icon = System.Drawing.Icon.ExtractAssociatedIcon(Environment.ProcessPath!);
        tray.MouseClick += (_, e) =>
        {
            if (e.Button == Forms.MouseButtons.Left) OpenMini(this, new RoutedEventArgs());
        };
        tray.ContextMenuStrip = new Forms.ContextMenuStrip();
        tray.ContextMenuStrip.Items.Add("Show Relay", null, ShowMain);
        tray.ContextMenuStrip.Items.Add("Quit Relay", null, (_, _) => Close());
        tray.Visible = true;
        mini.PlayButton.Click += PlayPause;
        mini.Previous.Click += Back;
        mini.Next.Click += Forward;
        mini.LiveButton.Click += Live;
        mini.Position.PreviewMouseLeftButtonUp += Seek;
        mini.Position.KeyUp += Seek;
        volume = volumeSetting.Read();
        MainVolume.Value = mini.Volume.Value = volume;
        MainVolume.ValueChanged += ChangeVolume;
        mini.Volume.ValueChanged += ChangeVolume;
        mini.StationButton.Click += SwitchStation;
        mini.Heart.Click += (_, _) =>
        {
            if (listening?.SeriesId is string id)
                ToggleFollow(new(Current.Id, id, listening.Name));
        };
        mini.Sleep.Click += SleepMenu;
        mini.Following.Click += OpenFollowing;
        mini.ShowRelay.Click += ShowMain;
        mini.Quit.Click += (_, _) => Close();
        mini.Closing += (_, e) =>
        {
            if (!shuttingDown) { e.Cancel = true; mini.Hide(); }
        };
    }

    void ChangeVolume(object sender, RoutedPropertyChangedEventArgs<double> e)
    {
        int level = (int)Math.Round(e.NewValue);
        if (volume == level) return;
        volume = level;
        MainVolume.Value = mini.Volume.Value = volume;
        if (player != null) player.Volume = volume;
    }

    void DisposeTray()
    {
        shuttingDown = true;
        try { volumeSetting.Save(volume); }
        catch (Exception error) when (error is IOException or UnauthorizedAccessException)
        {
            System.Diagnostics.Trace.WriteLine(error);
        }
        tray.Visible = false;
        tray.ContextMenuStrip?.Dispose();
        tray.Icon?.Dispose();
        tray.Dispose();
        mini.Close();
    }

    void ShowMain(object? sender, EventArgs e)
    {
        Show();
        if (WindowState == WindowState.Minimized) WindowState = WindowState.Normal;
        Activate();
    }

    void OpenMini(object sender, RoutedEventArgs e)
    {
        mini.Present();
        Update();
    }

    void RefreshMini(DateTimeOffset time, double seconds)
    {
        if (!mini.IsVisible) return;
        var state = player?.State switch
        {
            VLCState.Playing => seconds < 35 ? "LIVE" : "LISTEN AGAIN",
            VLCState.Paused => "PAUSED",
            null when !loading => Status.Text.StartsWith("Playback failed") ? "RETRY PLAYBACK" : "READY",
            _ => "CONNECTING"
        };
        var saved = followed.Any(f => f.StationId == Current.Id && f.SeriesId == listening?.SeriesId);
        mini.Refresh(Current, listening, saved, state, (string)Toggle.Content, player?.State == VLCState.Playing, time, seconds);
    }

    static ContextMenu MenuFor(object sender) => new()
    {
        PlacementTarget = (Button)sender, Placement = PlacementMode.Bottom
    };

    void SwitchStation(object sender, RoutedEventArgs e)
    {
        var menu = MenuFor(sender);
        foreach (Station station in Stations.Items)
        {
            var item = new MenuItem { Header = "BBC " + station.Name, IsChecked = station == Current };
            item.Click += (_, _) =>
            {
                bool start = player == null && !loading || station == Current;
                Stations.SelectedItem = station;
                if (start) Play(null);
            };
            menu.Items.Add(item);
        }
        menu.IsOpen = true;
    }

    void ToggleFollow(FollowedShow show)
    {
        var updated = followed.ToList();
        if (updated.RemoveAll(f => f.StationId == show.StationId && f.SeriesId == show.SeriesId) == 0)
            updated.Add(show);
        try
        {
            library.Save(updated);
            followed = updated;
            Update();
        }
        catch (InvalidDataException error) { MessageBox.Show(error.Message, "Relay"); }
        catch (Exception) { MessageBox.Show("Could not save your followed shows.", "Relay"); }
    }

    void OpenFollowing(object sender, RoutedEventArgs e)
    {
        var menu = MenuFor(sender);
        foreach (var entry in followed)
        {
            var station = Stations.Items.Cast<Station>().FirstOrDefault(s => s.Id == entry.StationId);
            var item = new MenuItem { Header = $"{entry.Name}  ·  {station?.Name}" };
            var replay = new MenuItem { Header = "Play latest in rewind window", IsEnabled = station != null };
            replay.Click += async (_, _) =>
            {
                var token = replayLookup.Begin();
                try
                {
                    var schedule = station == Current && shows.Length > 0 ? shows : await Radio.Schedule(station!, token);
                    if (token.IsCancellationRequested) return;
                    if (Radio.Latest(schedule, entry.SeriesId, DateTimeOffset.UtcNow) is not Show show)
                    {
                        MessageBox.Show("No broadcast of " + entry.Name + " in the last six hours.", "Relay");
                        return;
                    }
                    Stop();
                    Stations.SelectedItem = station;
                    Play(show.Start, requireStart:true);
                }
                catch (Exception) when (token.IsCancellationRequested) { }
                catch (Exception) { MessageBox.Show("Could not load the programme schedule.", "Relay"); }
            };
            var remove = new MenuItem { Header = "Unfollow" };
            remove.Click += (_, _) => ToggleFollow(entry);
            item.Items.Add(replay);
            item.Items.Add(remove);
            menu.Items.Add(item);
        }
        if (menu.Items.Count == 0)
            menu.Items.Add(new MenuItem { Header = "Use the heart in the mini player to follow a show.", IsEnabled = false });
        menu.IsOpen = true;
    }
}
