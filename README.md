<div align="center">
  <img src="Assets/Relay.png" width="104" alt="Relay icon">
  <h1>Relay</h1>
  <p>Listen to BBC radio outside the UK. Tune in live, rewind up to six hours or start a programme from the beginning.</p>
  <p><a href="#macos-setup">Set up on Mac</a> · <a href="#windows-preview">Download for Windows</a> · <a href="#features">Compare features</a> · <a href="#mac-keyboard-shortcuts">Shortcuts</a> · <a href="#development">Development</a></p>
</div>

Relay plays [13 live stations](Stations.txt) using the BBC’s worldwide streams. Streaming requires an internet connection. You can listen without a BBC account, VPN or local server.

On Mac, [find episodes on demand](#on-demand), [build a playlist](#saved-episodes) or [choose what plays next](#change-what-plays-next). For offline listening, [record a broadcast](#recordings) from the live guide.

## macOS setup

You’ll need **macOS 14 or later** and Apple’s **Command Line Tools**. If the tools are missing, run `xcode-select --install` in Terminal and wait for the installation to finish.

1. [Download the Mac source ZIP](https://github.com/vo-ya/bbc_sounds_replacement/archive/refs/heads/main.zip) and extract it in Finder.
2. In Terminal, type `cd` followed by a space. Drag the extracted folder containing `build.sh` into Terminal and press Return.
3. Build and open the app.

```sh
bash build.sh
open Relay.app
```

The build creates a locally signed `Relay.app` in the source folder for your Mac’s architecture. You can move it to Applications. To update, quit Relay after any recordings finish, build the latest source and replace your previous copy.

Choose a station in the sidebar and click **Listen live**. Relay remembers the selected station and opens silently on the next launch. You only need FFmpeg if you want to [record broadcasts](#recordings).

## Features

| Feature | macOS | Windows Preview 2.2 |
| --- | --- | --- |
| Live radio, pause and rewind | 13 stations, up to six hours | 13 stations, up to six hours |
| Programme guide in local time | Recent, current and upcoming | Recent and current |
| Mini player | Menu bar or floating window | System tray or floating window |
| Following | Latest on-demand episode per show | Latest broadcast within the rewind window |
| On-demand search and favourite stations | Yes | No |
| Saved episode playlists, resume and playback speed | Yes | No |
| One-off and series recordings | With FFmpeg | No |

The BBC determines how far back you can rewind and which episodes are available in your region. International streams sometimes carry different programmes, particularly during sports coverage.

## Live radio on macOS

![Relay playing BBC 6 Music from 13 minutes behind live, with the schedule and rewind timeline visible](docs/screenshots/live.png)

- **Catch the beginning.** Click **From start** for the current show, or choose a recent programme under **Listen again**. Playback continues into the next broadcast. Drag the timeline or skip 30 seconds at a time. **Go Live** returns to the current broadcast.
- **Browse while listening.** Selecting a station changes the guide. Click the programme title in the bottom player to return to the station you’re hearing. Control-click a station and choose **Pin station to top** to put it first in both players.
- **Search the guide.** Type words from the title or subtitle into **Find a show** in any order. You can leave out accents. Click a title for its synopsis and broadcast times. When the BBC links a series, you can follow it or choose **Browse episodes**.
- **Plan ahead.** **Coming up** covers the rest of today and the next BBC broadcast day. Times use your Mac’s time zone. Click the refresh arrow beside the local time or press **⌘R** to update the listings while keeping your search.

## Menu bar mini player

Click the waveform in the menu bar for quick controls. Choose **Mini player** in the sidebar or click the pin in the menu bar player to keep a floating window above other apps. If you disconnect a display, Relay moves the floating player back into view. Closing the main window leaves playback and scheduled recordings running.

<img src="docs/screenshots/mini-player.png" width="344" alt="Relay mini player paused on BBC Radio 4 with the timeline, Go Live button, playback controls and volume slider">

- Click the station or source name to switch live stations. When you rewind, the player shows the programme you’re hearing and displays the delay once you’re at least 30 seconds behind.
- Click the heart to follow a linked show or the bookmark to save the current on-demand episode. Both players share volume, mute and playback speed settings.
- Choose **Sleep** here or **Sleep timer** in the sidebar to pause after 15, 30 or 60 minutes. Click the stop time to **Add 15 minutes** or **Cancel timer**. For radio, **End of programme** pauses at the end of the show you’re hearing, even after rewinding. For a [playlist](#change-what-plays-next), choose **End of episode**. Recordings continue.
- Choose **Show Relay** to reopen the main window. During a recording, click the recording count to open the queue. **Quit Relay** exits the app.

## On demand

Open **On demand** with **⌘2**. Search for a show or episode and press Return, or open **Stations** to browse a wider directory than the live sidebar. Click an episode to play or pause it. For its summary and availability, Control-click the episode and choose **Episode Details**, or click its title in the bottom player.

If you start a new search from a list of results, **Cancel** brings the previous list back. If the search fails, choose **Retry** or click **Results** to go back. The search field keeps what you typed.

| To keep track of | Choose | Where to find it |
| --- | --- | --- |
| A show’s latest episode | **Follow** beside the show | **Following** |
| Recent episodes from a station | **Add favourite** on the station’s episode list | **Favourites** |
| An individual episode | The bookmark beside the episode | **Saved** |
| A local audio file | **Save**, **Schedule** or **Record series** in the live guide | [**Recordings**](#recordings) |

### Saved episodes

**Saved** keeps bookmarks on this Mac. Relay streams the audio when you play it, so an expired or region-restricted episode may become unavailable.

1. Bookmark two or more episodes and open **On demand → Saved**.
2. Use the up/down menu beside an episode to move it. Clear the search field if the menu is hidden.
3. Choose **Play all** to play the list in its current order. To play a selection, use **Find saved episodes** and choose **Play matches** when at least two episodes match.

### Change what plays next

While an on-demand episode is playing, Control-click another episode and choose **Play Next**. You can also do this in **Episode Details**, even for an episode you haven’t bookmarked. If it’s already in the queue, Relay moves it to the front. Your **Saved** list stays in the same order.

| What you want to do | How |
| --- | --- |
| See the queue or skip an episode this time | In **Saved**, open **Queue** beside **Up next**. Choose **Remove** for the episode you want to skip. Its bookmark stays in **Saved**. |
| Start the next episode now | In **Saved**, click **Skip to next**. |
| Clear the queue and finish the current episode | In **Saved**, click **Stop after this episode**. The queue clears immediately. |
| Stop at the end but keep the option to continue | Choose **Sleep → End of episode** in the mini player while another episode is queued. Choose **Cancel timer** before the episode ends to keep the queue. |

Starting another source clears the queue. If you cancel while another episode is loading or Relay can’t find its stream, the current episode and queue stay in place.

### Following and favourite stations

**Following** opens at launch when you follow at least one show. Click a show title to browse its episodes or **Following** beside it to unfollow. If an update fails, Relay shows the last known listing when available. **Retry** updates just that show. To record future broadcasts, choose **Record series** in the live guide.

For several stations at once, open **On demand → Favourites → Choose stations**. Star the stations you want, click **Done**, then **Fetch**. Relay remembers your choices. **Edit favourites** changes the selection.

**Fetch** loads up to 30 listings per station and previews the first three. Choose **All episodes** to browse further. **Filter loaded episodes** searches the pages you’ve opened. **Load more episodes** keeps the filter. If the BBC repeats a page, Relay stops loading duplicates. Click the refresh arrow to check again.

Back in **Favourites**, use **Refresh** to update all favourite stations or **Retry** beside a station that failed.

<details>
<summary>See Following, Favourites and episode browsing on Mac</summary>

![Latest episodes from three followed shows](docs/screenshots/following.png)

![Recent programmes from BBC Radio Scotland and Radio 1 with Edit favourites and Refresh controls](docs/screenshots/favourites.png)

![Four episodes of Radio 1’s Chillest Show with Sian Eleri, with BICEP Chill Mix playing](docs/screenshots/episodes.png)

</details>

### Resume and playback speed

Relay remembers your place in streamed episodes and local recordings. Click an item to resume or choose **Resume at → Play from Beginning** to restart. **Forget Position** clears the saved time without starting playback. Items within two seconds of the end restart from the beginning.

Click **1×** in either player to choose a speed from 0.75× to 2×. The remaining listening time adjusts to your speed. Live and rewound radio always play at normal speed.

## Recordings

Install FFmpeg with [Homebrew](https://brew.sh/) using `brew install ffmpeg`, then refresh **Recordings** with the arrow beside **Open in Finder**. Only record where permitted.

**Keep Relay running and your Mac awake until the recording finishes.** You can close the main window. Relay cannot wake the Mac, and quitting during a recording can leave it incomplete.

| To record | In the live guide |
| --- | --- |
| A recent or current broadcast | Choose **Listen again → Save** while the scheduled start is still available |
| An upcoming broadcast | Choose **Coming up → Schedule** |
| Future episodes of a show | Choose **Record series** beside the programme, then select how many episodes to keep |

### Manage the queue

Open **Recordings** with **⌘3** to check upcoming saves, active recordings and how much disk space the queue needs. The queue survives restarts. If you miss a start, Relay can still save the programme while its start remains in the rewind window.

If a connection drops or times out during a save, Relay can retry once automatically. The retry starts from the beginning of the programme, so it can use extra data. If the BBC stream has a gap at the scheduled start, Relay reports the missing audio in **Recordings**.

Relay checks schedules every ten minutes. A one-off recording follows revised times when the broadcast and episode IDs stay the same. Series subscriptions match the station and series ID, falling back to the show title when needed. Relay skips episode IDs it has already recorded. Inconsistent BBC listings can cause missed or duplicate recordings.

- **Cancel** skips one airing. You can also open **In queue** in the guide and choose **Cancel this airing** before recording starts.
- **Unsubscribe** stops future automatic saves. An active recording finishes as a one-off, and existing files stay in place.
- **Keep all** retains every automatic save. With a limit of **7, 14 or 30** episodes, Relay moves older recordings from that subscription to the Mac’s Trash after the next successful automatic save. Manual saves are excluded.

### Play and manage files

Relay writes M4A files to `~/Music/Relay` at roughly 145 MB per hour. New files include the episode title, programme, station and broadcast time. Both players show the embedded title when available and the filename otherwise. Completed files play offline.

- **Find a broadcast.** Click **Saved** beside the programme in the guide. If the BBC corrects a title, Relay can still find the file when its broadcast ID uniquely identifies the recording.
- **Search and sort.** Use **Find a recording** to search filenames. Choose **Newest first**, **Largest first** or **Filename** beside the search field. Changing the order keeps your filter, and Relay remembers the order next time.
- **Open in Finder.** Click the folder icon beside a file. Relay checks for changes when you return to the app. The refresh arrow also rescans the folder.

## Mac keyboard shortcuts

With Relay active, use the **Go** and **Playback** menus or these shortcuts.

| Shortcut | Action |
| --- | --- |
| **⌘1** / **⌘2** / **⌘3** | Open the live guide, On demand or Recordings |
| **⌘R** | Refresh the visible live guide |
| **⌥⌘P** | Play or pause |
| **⌥⌘←** / **⌥⌘→** | Skip back or forward 30 seconds |
| **⌥⌘L** | Return to live radio |
| **⌥⌘↑** / **⌥⌘↓** | Raise or lower Relay’s volume |
| **⌥⌘U** | Mute or unmute |
| **⌥⌘.** | Stop playback and save your place. Scheduled recordings continue. |

## Troubleshooting on Mac

| Symptom | What to try |
| --- | --- |
| The schedule is missing or out of date | Press **⌘R** or choose **Retry**. **Listen live** still works when only the guide is unavailable. |
| Playback stopped unexpectedly | Check your connection. If the player shows **Retry playback**, press Play to try the same source again. When you retry an interrupted episode, Relay restores the remaining queue in order. |
| A programme starts in a gap or outside the rewind window | Search for the episode under **On demand**. |
| Relay can’t find FFmpeg | Refresh **Recordings** after installation. Relay checks `/opt/homebrew/bin/ffmpeg` and `/usr/local/bin/ffmpeg`. |
| A save failed | Check the reason in **Recordings**. Choose **Retry** while the start is still available. The error stays visible until you dismiss it or quit. |
| A file is missing from Recordings | Check that the file is a nonempty M4A in `~/Music/Relay`, clear the filename filter and refresh. |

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

### Windows changes since Preview 2.2

These changes are available when you [build Relay from source](Windows/README.md#development). The Preview 2.2 ZIP above is unchanged.

- **Playback.** Relay retries temporary connection failures and requests a replacement if an audio segment is damaged. Switching stations discards late audio from the previous request.
- **Guide and replay.** If two days of listings overlap at midnight, the guide shows one entry per start time. If a gap in the stream covers a programme’s start, Relay tells you. For a show that just began, try again shortly.
- **Following.** If another copy of Relay has saved a newer list, Relay protects that list by blocking your save. Restart Relay to load the latest list, then make your change again.
- **Station list.** If `Stations.txt` contains invalid or duplicate entries, Relay skips them and loads the usable stations.

See the [Windows guide](Windows/README.md) for keyboard shortcuts, the sleep timer and playback tests.

## Development

From the project root, run `bash Tests/test.sh --verify` for the full offline Mac checks. This requires the Mac build tools and Python 3.9 or later. For Windows, see [build instructions and tests](Windows/README.md#development).

### Offline Mac checks

| Command | What it checks |
| --- | --- |
| `bash Tests/test.sh --verify` | All three checks below, including a signed build in a temporary folder |
| `bash Tests/test.sh --offline` | Local playback, mini player, sleep timer, resume, recording queue, schedule parsing and catalogue |
| `python3 -B Tests/Stations.py` | Simulated station outages and malformed responses |
| `bash Tests/build.sh` | Signature verification, station list validation and preservation of the previous app after a failed rebuild |

### Live Mac checks

These tests contact BBC services. Playback runs muted.

| Command | What it checks |
| --- | --- |
| `bash Tests/test.sh` | Live schedules, rewind, playback and two temporary recordings. Requires FFmpeg. |
| `bash Tests/demand.sh` | Favourites, search, pagination, playback and seeking |
| `SSL_CERT_FILE=/etc/ssl/cert.pem python3 check.py` | Each station’s playlist, one media segment and today’s schedule in London time. Exits with an error if any station fails. |
| `python3 Tests/coverage.py` | Up to ten listings per network until FFmpeg decodes a one-second sample. Requires curl and FFmpeg. |

The [live station list](Stations.txt) stores each service ID and stream pool. If a stream address changes, check the [community stream list](https://gist.github.com/bpsib/67089b959e4fa898af69fea59ad74bc3?permalink_comment_id=6431931), update the pool in the second column and rebuild.

Relay is an independent project unaffiliated with the BBC. Schedules, audio and programme artwork come from BBC services. See the [BBC international radio directory](https://help.bbc.com/hc/en-us/articles/42652680528659-Update-on-access-to-BBC-Sounds-outside-the-UK) for official listening links and the [BBC’s explanation of the international changes](https://help.bbc.com/hc/en-us/articles/42655683267091-Information-on-Closure-of-BBC-Sounds).
