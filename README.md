<div align="center">
  <img src="Assets/Relay.png" width="104" alt="Relay icon">
  <h1>Relay</h1>
  <p>Listen to BBC radio outside the UK on macOS or try the Windows preview.</p>
  <p><a href="#windows-preview">Windows setup</a> · <a href="#macos-setup">macOS setup</a> · <a href="#features">Features</a> · <a href="#development">Development</a></p>
</div>

Relay uses the BBC’s worldwide streams and public programme listings. You need an internet connection. No BBC account, VPN or local server is required.

## Windows preview

**[Download Relay for Windows Preview 2.2 (x64 ZIP, 122 MB)](https://github.com/vo-ya/bbc_sounds_replacement/releases/download/windows-preview-2.2/Relay-Windows-preview-x64.zip)** · [Release notes](https://github.com/vo-ya/bbc_sounds_replacement/releases/tag/windows-preview-2.2)

For 64-bit Intel or AMD Windows PCs. The ZIP includes VLC and the .NET runtime. GitHub’s **Code → Download ZIP** contains the source code.

1. In File Explorer, right-click **Relay-Windows-preview-x64.zip** and choose **Extract All**.
2. Open the extracted **Relay-win-x64** folder and double-click **Relay.exe**. Keep the whole folder together.
3. Select a station and press **Play**. Double-click a recent programme to hear it from the start, or drag the timeline back. Choose **Go live** to return to the current broadcast.

This preview is unsigned. If Windows blocks it, leave your security settings in place and report the message.

### Windows mini player

Click **Mini player** in the sidebar or click Relay’s icon in the system tray near the clock. **Minimise the main window to keep listening.** Closing it exits Relay.

- Click the pin to keep the player above other windows. Drag the artwork to move it.
- Click the station name to switch stations. Use the timeline or 30-second buttons to rewind or skip ahead. The artwork and title follow what you’re hearing.
- Click the heart to follow a show when Relay can identify the series. Open **Following** in either window to replay the latest broadcast that started within the last six hours. Relay saves your list on this PC.

See the [Windows guide](Windows/README.md) for playback controls, testing and build instructions.

## macOS setup

You’ll need macOS 14 or later. If you don’t have Apple’s Command Line Tools, open Terminal, run `xcode-select --install` and wait for installation to finish.

1. [Download the source ZIP](https://github.com/vo-ya/bbc_sounds_replacement/archive/refs/heads/main.zip) and double-click it in Finder to extract it.
2. Open Terminal, type `cd` followed by a space, drag the extracted folder containing `build.sh` into Terminal and press Return.
3. Run these commands to build and open Relay.

```sh
bash build.sh
open Relay.app
```

The build creates a locally signed `Relay.app` for your Mac’s architecture. You can drag it into Applications. For recording, install FFmpeg with [Homebrew](https://brew.sh/) using `brew install ffmpeg`. Playback works without FFmpeg.

Choose **Mini player** in the sidebar to open a floating window, or click the waveform in the macOS menu bar for the [mini player](#menu-bar-mini-player).

## Features

| Feature | macOS | Windows Preview 2.2 |
| --- | --- | --- |
| 13 live stations, pause and resume | Yes | Yes |
| Rewind up to six hours and replay recent programmes | Yes | Yes |
| Programme times in your local time zone | Yes | Yes |
| Mini player | Menu bar | System tray |
| Following | Latest on-demand episodes | Latest broadcast within the rewind window |
| Upcoming schedule | Yes | No |
| On-demand search and favourite stations | Yes | No |
| One-off and series recordings | With FFmpeg | No |

The BBC controls programme availability and the length of the rewind window. The screenshots and controls below show the Mac app.

## Live radio on macOS

![Relay playing BBC 6 Music from 13 minutes behind live, with the schedule and rewind timeline visible](docs/screenshots/live.png)

Choose a station in the sidebar and press **Listen live**. To catch the beginning of a show already on air, choose **From start**. You can keep listening while browsing another station. Relay remembers your selected station and opens silently.

- Control-click a station and choose **Pin station to top** to put it first in the sidebar and the mini player’s station menu.
- **Listen again** lists recent programmes. If the stream no longer includes a programme’s start, Relay warns you. Otherwise playback continues into the next broadcast.
- **Coming up** shows scheduled programmes through the next BBC broadcast day. Relay displays times in your Mac’s time zone.
- Click the refresh arrow beside the local time or press **⌘R** to update the guide. Your search and playback continue.
- Click a title in the schedule for programme details. When the BBC links a series, you can follow it or browse its episodes.
- **Find a show** matches words in any order across the programme title and episode subtitle. You can leave out accents.
- **Go Live** returns to the current broadcast after rewinding. The timeline shows the delay when you’re at least 30 seconds behind. Use the timeline or the 30-second buttons to move through the stream.

Use the Mac **Go** menu or press **⌘1** for the live guide, **⌘2** for On Demand or **⌘3** for Recordings. Browsing keeps the current audio playing.

With Relay active, open **Playback** in the Mac menu bar or use **⌥⌘P** to play or pause, **⌥⌘←** and **⌥⌘→** to skip 30 seconds, and **⌥⌘L** to return to live radio. Choose **Playback → Stop** or press **⌥⌘.** to save your place and disconnect without cancelling recordings. Use **⌥⌘↑** and **⌥⌘↓** to adjust Relay’s volume and **⌥⌘U** to mute or unmute.

## Menu bar mini player

Click the waveform in the macOS menu bar to control Relay even when the main window is closed. The mini player shows the programme you’re listening to and its artwork when available. If nothing is playing, choose **Listen live** to start the selected station.

![Relay mini player paused on BBC Radio 4 with the timeline, Go Live button, playback controls and volume slider](docs/screenshots/mini-player.png)

Click the station or source name to switch to another live station. The waveform animates during playback, and the background picks up colours from the artwork.

- Click the speaker to mute or unmute Relay. Both players share volume and mute settings across launches. Adjusting the volume above zero unmutes Relay.
- Choose **Sleep** here or **Sleep timer** in the main sidebar to pause after 15, 30 or 60 minutes. For live radio, **End of programme** pauses when playback reaches the scheduled end of the show you’re hearing. Click the timer in either player to change or cancel it. **Add 15 minutes** extends a timed stop from its current deadline. Scheduled recordings continue.
- Click the pin to keep a movable player above other windows. Click it again to unpin.
- While listening on demand, click the bookmark to add or remove that episode from Saved.
- Click the heart to follow or unfollow a show in **On demand → Following**. The heart appears when Relay can identify the series.
- Pause or resume, drag the timeline, skip 30 seconds or adjust the volume. Once you’re at least 30 seconds behind live radio, the timeline shows the delay. **Go Live** returns to the current broadcast.

Choose **Show Relay** to reopen the main window or **Quit Relay** to exit the app.

## On demand

Control-click an episode and choose **Episode Details** to read its summary and availability. During playback, click the title in the main player to open the same view.

Click the bookmark beside an episode to add it to **On demand → Saved**. Click it again to remove it. Relay stores the listing on this Mac and streams the audio when you play it. BBC availability limits still apply.

Type in **Find saved episodes** to narrow the list and choose **Play matches** to play the filtered selection.

Use the arrows beside a saved episode to change its position. **Play all** uses the order at the time you start listening. Choose **Skip to next** to move on immediately. **Stop after this episode** leaves the current episode playing. Switching to another source stops the sequence.

Relay remembers your place in episodes and local recordings on this Mac. It saves progress on pause, when switching items and during playback. Items within two seconds of the end restart from the beginning.

Click an episode or recording to resume it. For items with a saved position, open **Resume at** beside the title and choose **Play from Beginning** to start over. **Forget Position** removes the saved time without starting playback.

Click **1×** in either player to choose a speed from 0.75× to 2× for episodes and recordings. Relay remembers your choice. Live radio and rewound broadcasts always play at normal speed.

Open **On demand → Choose stations**, star the stations you want and click **Done → Fetch**. Relay remembers your choices. It fetches listings only when requested and starts streaming audio when you press play.

![On-demand favourites showing recent programmes from BBC Radio Scotland and Radio 1, with Edit favourites and Refresh controls](docs/screenshots/favourites.png)

**Fetch** loads up to 30 listings per favourite and previews the first three. **All episodes** opens the list with more pages available. **Refresh** updates your selections together. If a station fails to refresh, its previous results stay visible. After restarting Relay, click **Fetch** to reload the listings.

Search for a show and press **Follow** beside its title. Relay opens **Following** at launch once you follow a show. Click an episode to play it, click the show title to browse the full list, or click **Following** beside the title to unfollow. The list updates when opened and when you choose **Refresh**. Relay keeps the last known episode listing for each followed show on your Mac. Playback still requires a connection. Following a show does not schedule recordings.

![Latest episodes from three followed shows](docs/screenshots/following.png)

Browse **Stations** or enter a show name and press Return. Select a show for its episode list. **Filter loaded episodes** searches the show and episode titles on the pages already open. **Load more episodes** retrieves the next page and keeps the filter. Click an episode to play or pause it and use the timeline or 30-second controls to seek.

![Four episodes of Radio 1’s Chillest Show with Sian Eleri, with BICEP Chill Mix playing](docs/screenshots/episodes.png)

The on-demand directory covers more stations than the live sidebar. The BBC sets availability by episode. Some listings may be region-restricted or expired, and the international feed may substitute programming, especially during sports. Relay streams on-demand episodes without saving them.

## Recordings

**Keep Relay running and your Mac awake** through the end of the broadcast. You can close the main window and leave Relay in the menu bar. Relay cannot wake the Mac. Only record where permitted.

| To record | Choose |
| --- | --- |
| A recent or current broadcast | **Listen again → Save** to capture the programme from its scheduled start |
| An upcoming broadcast | **Coming up → Schedule** |
| Future episodes of a show | **Record series** beside the programme, then choose a retention limit |

Open **Recordings** to manage the queue, play completed files or reveal them in Finder. Relay saves M4A files in `~/Music/Relay` at roughly 145 MB per hour. New files include title, programme, station and broadcast time metadata. Both players show the recorded episode title when available and use the filename for untagged files. The queue survives restarts. A missed start can still be recovered while it remains in the rewind window.

If a save fails, **Recordings** keeps the error until you dismiss it or quit. Choose **Retry** while the start is still available to schedule a one-off save.

Use the refresh button in **Recordings** after moving files in Finder. If Relay can’t open the folder, resolve the folder error and click **Retry**.

Use **Find a recording** to filter saved programmes by filename. The queue and series subscriptions stay visible. Click the × beside the search field to clear it.

Relay checks recording schedules every ten minutes. A one-off recording follows revised times when the BBC keeps the same broadcast and episode IDs. Series subscriptions match the station and BBC programme identifier, falling back to the title when necessary. Relay skips previously recorded episode IDs. Schedule changes or inconsistent BBC metadata can cause missed or duplicate recordings.

Choose **Keep all** or retain the latest **7, 14 or 30** episodes. After a successful automatic save, Relay moves older recordings from that subscription to the Mac’s Trash. Manual saves are excluded. **Cancel** skips one airing. In the guide, open **In queue** to cancel a future save or view Recordings. **Unsubscribe** stops future automatic recordings. A recording in progress finishes as a one-off, and saved files stay in place.

## Development

For Windows, see [build instructions and tests](Windows/README.md#development). Start with `bash Tests/test.sh --verify` for the full offline Mac checks. The live checks use the internet. Playback tests run muted.

| Command | What it checks |
| --- | --- |
| `bash Tests/test.sh --verify` | All offline tests and signed app build checks in temporary folders. Requires Python 3.9 or later and the Mac build tools |
| `bash Tests/build.sh` | Builds a temporary app and verifies that a failed rebuild preserves the signed bundle |
| `bash Tests/test.sh --offline` | Local audio, sleep timer, resume, queue recovery, schedule parsing, favourites and pagination without BBC requests or FFmpeg |
| `bash Tests/test.sh` | Series rules, live rewind, playback and two short temporary recordings |
| `bash Tests/demand.sh` | Favourite selection, refresh, search, pagination, playback and seeking |
| `python3 -B Tests/Stations.py` | Offline station check with simulated outages and malformed responses |
| `SSL_CERT_FILE=/etc/ssl/cert.pem python3 check.py` | Live playlists, media segments and London-day schedules. Exits with a failure if any station fails |
| `python3 Tests/coverage.py` | Up to ten on-demand listings per network until a one-second sample decodes |

The [live station list](Stations.txt) stores each service ID and stream pool. If a stream address changes, check the [community stream list](https://gist.github.com/bpsib/67089b959e4fa898af69fea59ad74bc3?permalink_comment_id=6431931), update the pool in the second column and rebuild.

Relay is an independent project unaffiliated with the BBC. Schedules, audio and programme artwork come from BBC services. See the [BBC international radio directory](https://help.bbc.com/hc/en-us/articles/42652680528659-Update-on-access-to-BBC-Sounds-outside-the-UK) for official listening links and the [BBC’s explanation of the international changes](https://help.bbc.com/hc/en-us/articles/42655683267091-Information-on-Closure-of-BBC-Sounds).
