# Relay for Windows · Preview 2.2

## Install on Windows

1. [Download Relay for Windows Preview 2.2 (x64 ZIP, 122 MB)](https://github.com/vo-ya/bbc_sounds_replacement/releases/download/windows-preview-2.2/Relay-Windows-preview-x64.zip) for a 64-bit Intel or AMD Windows PC.
2. In File Explorer, right-click the downloaded ZIP and choose **Extract All**.
3. Open the extracted **Relay-win-x64** folder and double-click **Relay.exe**. Keep the files together if you move the app.

The .NET runtime and VLC libraries are included. This build is unsigned. If Windows blocks it, please report the message and leave your security settings in place.

## Mini player

Click **Mini player** in the sidebar or click Relay’s icon in the Windows system tray. If the icon is hidden, open the tray overflow next to the clock. Minimise the main window to keep listening. Closing the main window exits Relay.

- Click the station name to switch stations. The artwork, background colour and title follow the programme at the playback position. A waveform animates during playback.
- Drag the timeline or use the 30-second buttons. The delay appears when you’re at least 35 seconds behind the broadcast. **Go live** takes you back to the live stream. The volume slider controls Relay. In the source build both windows share the level, and Relay saves it when you quit.
- In the source build, choose **Sleep** for 15, 30 or 60 minutes. Click the stop time to change or cancel it. The timer runs while the mini player is hidden.
- Click the pin to keep the player above other windows. Drag the artwork to move it. Press Escape or click the small × to hide it.
- Click the heart to follow a show when the BBC supplies a series or brand ID. **Following** in either window lets you replay the latest broadcast that started within the last six hours or unfollow a show. Relay saves the list on this PC in `%LOCALAPPDATA%\Relay\Following.json`.

### Keyboard controls in the source build

With either player focused, **Ctrl+P** plays or pauses, **Ctrl+Left** and **Ctrl+Right** skip 30 seconds, and **Ctrl+L** returns to live radio. These shortcuts leave text fields alone.

## What to try

1. Select Radio 4 and press Play. Listen for at least a minute to check that it continues across live playlist updates.
2. Pause for ten seconds, resume, then switch to 6 Music.
3. Drag the timeline back about 30 minutes. Try both 30-second buttons, then Go live.
4. Search recent programmes, then double-click a result. Playback should start within a few seconds of the scheduled start. In the source build, you can combine words from the title and episode subtitle in any order and leave out accents.
5. Open the mini player, pin it and minimise Relay. Try switching stations, changing the volume, pausing and resuming. Check that the title and artwork change when you rewind into a previous programme.
6. Follow a show, restart Relay and check **Following**. Try replaying a recent broadcast and removing the show.
7. Close the main window and check that audio stops and the tray icon disappears.

Please report your Windows version, station, local time and time zone, the last action you took, and any error message. Schedule times use your PC's local time. Rewind depends on the BBC's available stream window and uses roughly six-second steps.

This independent preview uses the BBC worldwide streams. It covers live listening and recent broadcasts. On-demand search, the full on-demand catalogue and recording are still Mac-only.

## Development

To try the latest changes since Preview 2.2, build Relay from `main`.

1. Install the [.NET 10 SDK for Windows x64](https://dotnet.microsoft.com/download/dotnet/10.0).
2. [Download the source ZIP](https://github.com/vo-ya/bbc_sounds_replacement/archive/refs/heads/main.zip) and extract the whole archive. The Windows project also uses `Stations.txt` and `Assets\Relay.png` from the project root.
3. Open PowerShell in the folder containing `Stations.txt`. Run the following commands to check the source, build Relay and start it. The first build downloads dependencies.

```powershell
dotnet run --project Windows/Checks
dotnet publish Windows -c Release -o Windows/bin/preview
.\Windows\bin\preview\Relay.exe
```

To move the app to another Windows x64 PC, copy the entire `Windows\bin\preview` folder. It includes the station list, .NET runtime and VLC libraries.

### Tests

- Run offline checks with `dotnet run --project Windows/Checks`.
- Add `-- --live` to check schedules and audio segments for all stations.
- On macOS with VLC 3 installed in Applications, run `VLC_PLUGIN_PATH=/Applications/VLC.app/Contents/MacOS/plugins dotnet run --project Windows/Checks -- --live --vlc` for muted playback tests.
- To test recovery from an invalid audio response offline on macOS, use VLC 3 and FFmpeg with a temporary silent stream.

```sh
fixture=$(mktemp -d)/silence.ts
ffmpeg -f lavfi -i anullsrc=r=48000:cl=stereo -t 8 -c:a aac -f mpegts "$fixture"
VLC_PLUGIN_PATH=/Applications/VLC.app/Contents/MacOS/plugins dotnet run --project Windows/Checks -- --segment-vlc "$fixture"
```

## Components

The preview uses [LibVLCSharp 3.10.2](https://code.videolan.org/videolan/LibVLCSharp) and [VideoLAN.LibVLC.Windows 3.0.24](https://code.videolan.org/videolan/vlc) under LGPL 2.1 or later. The libraries are separate and replaceable. The ZIP includes LGPL-2.1.txt and the Microsoft .NET runtime notices.
