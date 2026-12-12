# Relay for Windows · first preview

Extract the entire ZIP to a local folder on a 64-bit Intel or AMD Windows PC. Open Relay.exe in that folder. The .NET runtime and VLC libraries are included. This build is unsigned. If Windows blocks it, please report the message and leave your security settings in place.

## What to try

1. Select Radio 4 and press Play. Listen for at least a minute to check that it continues across live playlist updates.
2. Pause for ten seconds, resume, then switch to 6 Music.
3. Drag the timeline back about 30 minutes. Try both 30-second buttons, then Go live.
4. Double-click a recent programme. Its beginning should play within a few seconds of the scheduled start.
5. Close the window and check that audio stops.

Please report your Windows version, station, local time and time zone, the last action you took, and any error message. Schedule times use your PC's local time. Rewind depends on the BBC's available stream window and uses roughly six-second steps.

This independent preview uses the BBC worldwide streams. It covers live listening and recent broadcasts. On-demand search, following, and recording are still Mac-only.

## Development

From the repository root with the .NET 10 SDK, run these commands.

- Build the self-contained app with `dotnet publish Windows -c Release`.
- Run offline checks with `dotnet run --project Windows/Checks`.
- Add `-- --live` to check schedules and audio segments for all stations.
- On macOS with VLC 3 installed in Applications, run `VLC_PLUGIN_PATH=/Applications/VLC.app/Contents/MacOS/plugins dotnet run --project Windows/Checks -- --live --vlc` for muted playback tests.

## Components

The preview uses [LibVLCSharp 3.10.2](https://code.videolan.org/videolan/LibVLCSharp) and [VideoLAN.LibVLC.Windows 3.0.24](https://code.videolan.org/videolan/vlc) under LGPL 2.1 or later. The libraries are separate and replaceable. The ZIP includes LGPL-2.1.txt and the Microsoft .NET runtime notices.
