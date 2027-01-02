<p align="center">
  <img src="docs/icon.png" alt="The app icon: a wooden valve radio with a cloth speaker grille and a tuning dial" width="128">
</p>

<h1 align="center">Smart Radio Player</h1>

<p align="center">
  <a href="https://github.com/rummeyer/SmartRadioPlayer/releases/latest"><img src="https://img.shields.io/github/v/release/rummeyer/SmartRadioPlayer" alt="Latest release"></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-PolyForm%20Strict-blue" alt="License: PolyForm Strict 1.0.0"></a>
  <a href="https://buymeacoffee.com/rummeyer"><img src="https://img.shields.io/badge/Buy%20Me%20a%20Coffee-ffdd00?logo=buymeacoffee&logoColor=000" alt="Buy Me a Coffee"></a>
  <img src="https://img.shields.io/badge/macOS-14%2B-black?logo=apple" alt="macOS 14+">
  <img src="https://img.shields.io/badge/Swift-5.10-f05138?logo=swift&logoColor=white" alt="Swift 5.10">
  <img src="https://img.shields.io/badge/Shazam-song%20recognition-0088ff?logo=shazam&logoColor=white" alt="Shazam song recognition">
  <img src="https://img.shields.io/badge/notarized-Developer%20ID-success?logo=apple" alt="Notarized">
</p>

<p align="center"><b><a href="https://rummeyer.github.io/SmartRadioPlayer/">rummeyer.github.io/SmartRadioPlayer</a></b></p>

<p align="center">
  <a href="https://apps.apple.com/app/id6847278901"><img src="docs/app-store-en.svg" alt="Download on the App Store" height="44"></a>
</p>

<p align="center">
  Internet radio for Mac, iPhone and iPad that <b>buffers ahead and skips everything that isn't music</b>:<br>
  listen a little behind live, and when people talk or there is no music, jump straight to the next song — without a gap.
</p>

<p align="center">
  <img src="docs/screenshot-home.png" alt="Home: two folders and two rows of station tiles, some of them starred as favorites, the playing one outlined in red; below, the floating player bar with previous track, 30 seconds back, pause, 30 seconds forward, next track, the cover, the title, the song time, the buffering button, the delay badge, favorite star, thumb up, the button that opens the song, the megaphone, AirPlay, the sleep timer, volume and the buffer timeline; the gear for the settings in the upper right corner" width="780">
</p>

---

## Contents

- [Why](#why)
- [Download](#download)
- [A tour of the window](#a-tour-of-the-window) — [player bar](#the-player-bar) · [Home](#home) · [Add Station](#add-station) · [History](#history) · [Speech](#speech) · [Mini player](#mini-player) · [Compact window](#compact-window) · [Menu bar and keys](#menu-bar-and-keys) · [Settings](#settings)
- [iPhone](#iphone) — [tabs](#tabs) · [player](#player) · [iPad](#ipad) · [on the phone](#on-the-phone) · [installing](#installing)
- [How it decides what is music](#how-it-decides-what-is-music) — [why its own speech recognition](#why-its-own-speech-recognition)
- [Building](#building)
- [Stations](#stations)
- [How it works](#how-it-works)
- [Limits](#limits)

## Why

A radio has no fast-forward. A stream does, once something keeps buffering it. Smart Radio Player buffers the station from the moment it starts and plays it back from that buffer. It knows where the ads, jingles, station slogans, news and talk are. If the end of such a section has already been buffered, it jumps there; if not, it stays quiet until the music is back. It works with MP3, AAC, Ogg and FLAC streams, HLS included.

## Download

**Mac:** The latest [release](https://github.com/rummeyer/SmartRadioPlayer/releases/latest) has a ready-built app, signed with Developer ID and notarized by Apple. Unzip it and move *SmartRadioPlayer.app* to *Applications*. Requires macOS 14 or later on Apple silicon.

The app looks for a new version every time it starts; *Smart Radio Player → Check for Updates…* does it at any time. Looking by itself can be turned off in the [Settings](#settings).

**iPhone and iPad:** Smart Radio Player is on the [App Store](https://apps.apple.com/app/id6847278901), as a one-time purchase without a subscription. Requires iOS or iPadOS 17 or later.

## A tour of the window

### The player bar

The bar at the bottom is always there, whichever tab is open. The gear in the upper right corner opens the [Settings](#settings).

| Control | What it does |
|---|---|
| ⏮ / ⏭ | **Previous / next track.** Back restarts the current song once it has played for more than 10 seconds; within its first 10 seconds it goes to the start of the previous song. Next only works when the next song is already in the buffer, otherwise it is greyed out. Both go from song to song and land where the music starts, never in a section without music. |
| ↺30 / ↻30 | 30 seconds back or forward, jumping over ads and talk. |
| ▶︎ / ❚❚ | Play and pause. Pausing doesn't stop the buffering, so the head start grows while you are away. While a station fills its buffer, play counts as pressed already: the button shows pause, and the music starts by itself. |
| Megaphone | What happens when there is no music. A click changes it: skip, mute or play. In *Skip*, playback pauses at a break to refill the head start you set (*Buffer on Launch*) when less than half of it would be left after the break, or when the break comes too close to live to be skipped. It never pauses in the middle of a song, and the player shows how far it is. To not wait, switch the megaphone to *Play*: rebuffering ends at once, and you hear the ads and talk instead. In *Mute*, playback just stays silent during the break. |
| ⏺ | **Buffering on or off.** Blinks red while the station is being buffered; a click stops buffering and the download, and it turns black (white in dark mode). See [Stopping the buffering](#stopping-the-buffering). |
| Cover | The song's cover from Shazam, or the station logo. A click opens the [mini player](#mini-player). |
| Title | What is playing now, as Shazam knows it or as the station sends it. While there is no music it shows the station name and *Buffering…*; if music plays that neither the station nor Shazam can name, *Title not known yet*. Before you press play, it shows the song playback will start with, and Shazam recognizes it already then. |
| **LIVE** / **−12:30** | How far behind live you are. Red **LIVE** means you are at the live edge. A click jumps there. Before playback starts, it shows how far behind live it would begin. While you listen it stands still, and drops when something is skipped. |
| ★ | Marks the station as a favorite. |
| **1:14** ▬▬ **−2:04** | Song time: elapsed, progress and remaining, also in the mini player. Shown when Shazam knows the song's length and where in the song you are. Drag the bar to move within the song, as far as it is buffered (the brighter part). |
| Shazam | Recognizes the last 12 seconds you actually heard. **Blue**: the song is recognized; pulsing, Shazam is already working on later songs in the buffer. **Grey and pulsing**: Shazam is still trying to recognize this one. **Grey**: it couldn't recognize the song, or its server refused the request. It isn't there when Shazam is off. |
| ♫ | Opens the song in Apple Music, or in Spotify or Shazam (see Settings). For Spotify it opens a search for title and artist. |
| Thumb up | You like the song: the thumb turns green and the song goes into your *Favorite Songs*. A thumb up also lifts a thumb down. The thumbs appear, here and in the lists, only for songs Shazam has recognized. If Shazam corrects itself and it turns out to be a different song, a thumb up given within the last hour is removed. |
| Thumb down | *Dislike*: the song is not played again, and it goes on to the next one. Shown when *Skip disliked songs* is on (see [Settings](#settings)). To undo it, choose *Play Again* in the song's context menu, delete the song from *Disliked Songs* in Settings, or give it a thumb up. |
| Moon | Sets the sleep timer and shows the time left while it runs: 5, 10, 15, 30, 45 or 60 minutes. The sound fades out, then playback and buffering stop. |
| AirPlay | Picks where the sound goes, a HomePod for example. Artist, title, station and cover go to macOS's *Now Playing* too, so Control Center and the media keys work. |
| 🔈 and slider | Volume. A click on the speaker mutes and unmutes. Over AirPlay a change takes a few seconds to be heard (macOS 14.2 or later). |
| Timeline | The whole buffer, live at the right. Blue is buffered music, red sections contain no music (orange: still going on), and the small triangle below marks where you are listening. Point at it to see the song, or how long the section without music is, and how long ago it was. A click jumps to that point. |

#### Stopping the buffering

The app buffers from the moment it starts, so it downloads all the time, also while paused. To stop that, press the buffering button, ⌘. or *Stop Buffering* in the *Playback* menu or the menu bar icon.

- **What you hear doesn't change.** Play and pause work as before, from what is already in the buffer. The head start shrinks as you listen.
- **It stays off** until you turn it on again. At the end of the buffer, playback pauses; press play there, or **LIVE** at any time, to start buffering again. If you stop buffering while listening at **LIVE**, playback pauses within moments.
- **Press the button again** to go on buffering. What was buffered before stays and can still be played; the piece in between, while nothing was buffered, is missing.
- **Choosing another station** starts buffering again too, unless you use *Buffer Multiple Stations* and that station still has a buffer: then it plays from there, and buffering stays off.

### Home

Your stations as tiles or as a list. The buttons on the top right are the same as on the iPad: **+** adds a folder or a station, the filter shows all stations or only your favorites, and **⋯** switches between tiles and list and sorts. Point at a tile to get a pencil and a bin; its context menu also has *Move to* and the favorite star.

- **Your own order.** Drag a station to the edge of another one; a blue line shows where it will land. This works on the start page, in folders and among the favorites. Folders can be moved the same way. They always come before the stations. Deleting a folder also deletes the stations in it, after asking.
- **Switching stations** throws away the buffer of the station playing, so the app asks first once at least a minute is buffered. To keep the old station buffering in the background instead, turn on *Buffer Multiple Stations* (see [Settings](#settings)); the app then asks only when as many stations as set are already buffering, and names the one whose buffer would be lost: the one you haven't listened to for the longest time. Widgets and Siri switch right away.
- **Folders work as on the iPhone.** Drop a station on the middle of another one and they share a new folder. Drop a station on a folder to file it. *New Folder* in the **+** menu makes an empty one.
- **The filter button** (top right, as in Apple Music) shows all stations or only your favorites. **⋯** next to it sorts them your own way or by name, date added, last played or most played (listening time over the last 30 days). Except by name, the folder with the newest, last or most played station is on top.
- The app starts empty: add stations from the radio-browser.info directory or by stream URL, and sort them into folders.

### Add Station

<p align="center">
  <img src="docs/screenshot-add-station.png" alt="Add Station: a search for 'piano' with results showing name, format and bitrate, each with a plus button" width="780">
</p>

**Search** looks the station up in [radio-browser.info](https://www.radio-browser.info), the open station directory, as you type, and the ⊕ adds it. If one of the directory's servers doesn't answer, the app asks another. A green checkmark marks stations already in your list; a click on it removes the station again. **Add Manually** takes a name, a stream URL and a cover. *Add to* picks the folder. Each station can be edited later.

### History

<p align="center">
  <img src="docs/screenshot-history.png" alt="History: the songs buffered ahead with how soon they come, the one being buffered right now with a small red dot; below them the songs played, the current one with a small black play symbol, with cover, title, performer, time and length, and the filter and more buttons" width="780">
</p>

Everything you actually heard, with the time, the station, the length and, once recognized, the cover and a link to the song. Long titles and artists wrap on iPad and Mac; the iPhone shortens them to one line. The symbols in the row show your rating and that Shazam recognized the song; **⋯** opens the song's menu (also in the context menu), for example to open it in your music app.

- **Buffered Ahead.** When you listen behind live, the songs already buffered but not yet heard are listed on top, with how soon they come. The next song is at the bottom, right above *Played*, so it moves there without jumping. When a station briefly shows something else during a song, such as its own promotion, the song stays one entry. *Played* keeps the order of the station: a song you skip moves there right away too, and playing it later doesn't change its place. When you jump back, the songs after it stay under *Played* and aren't listed ahead a second time. Skipped songs only go into the playlist if you like them.
- **Several stations.** *Buffered Ahead* and *Played* belong to the selected station and switch with it. Every song shows its station. What you heard on other stations is listed below under *Other Stations*.
- **Jump.** A click on any song that is still in the buffer plays it from its start. Songs that are no longer in the buffer, such as those from before the last launch, and songs from other stations are dimmed.
- **Add to Playlist** in the **⋯** menu at the top, shown when songs open in Apple Music (see [Settings](#settings)), adds the recognized songs shown (all, or only your favorite songs) to the playlist *My Radio Songs* in your Apple Music library, much like Shazam keeps its own. The first time it creates the playlist; after that it only adds songs it hasn't added before, and none that are already in it, so songs you removed from the playlist stay out (*Add to Playlist* brings one back). If you delete the whole playlist, it starts again with all songs shown. Each device remembers this for its own history. You can rename the playlist. It needs an Apple Music subscription with library syncing on. Songs without an Apple Music link are left out. *Add to Playlist* in the context menu of a song, heard or still in the buffer, adds just that one. Before adding all songs, the app asks and says how many are new; for a single song it asks only if that one is already in the playlist.
- **Filter and sort** with the round buttons at the top, like for the stations: *Favorite Songs* shows only the songs you gave a thumb up, both played and buffered ahead, and **⋯** sorts the songs by name, artist or last played. Which songs you like syncs through iCloud between Mac, iPhone and iPad.
- **Statistics** in the same menu shows how long you listened, which stations you heard most, and how much was skipped: for 7 days, 30 days or all time. With iCloud, the statistics add up what you heard on all your devices, also when two play at the same time; the trash button clears them everywhere, *Clear History* leaves them alone.
- **Clear History** in the same menu asks first, then empties the list and keeps only the song playing now. To start with an empty list every time, turn on *Clear History on Launch* in the [Settings](#settings).
- **Playing and buffering.** A small pulsing play symbol marks the song you hear right now, and a pulsing red dot the one being buffered. When you listen so close to live that it is the same song, it is in both lists: with the play symbol under *Played* and with the red dot under *Buffered Ahead*. While the station isn't playing music, *Speech* is listed there instead.

### Speech

<p align="center">
  <img src="docs/screenshot-no-music.png" alt="Speech tab: how far behind live, how much is buffered and how much was skipped; the detected sections without music; and a list of events: titles, sections and skips" width="780">
</p>

What the app found and did: how far you are behind live, how much is buffered, and how many breaks without music it skips in the buffer, and how long they are together, also those it hasn't reached yet. Below that, each of these breaks, and a log of events: titles, sections, Shazam results. Handy to see what a station sends.

### Mini player

<p align="center">
  <img src="docs/screenshot-mini-player.png" alt="Mini player: a square window filled by the song's cover, with title, performer and song time at the bottom" width="240">
  <img src="docs/screenshot-mini-player-controls.png" alt="The mini player with the pointer on it: station with format and star at the top, below the song the buffer bar, playback buttons, volume, Shazam, megaphone, song link and AirPlay" width="240">
</p>

⌥⌘M, the cover in the player bar, or *Window → Mini Player* switch to a small square window filled by the cover, like the mini player of Apple Music. Title and song time stay visible, and you can drag the bar to move within the song (while the song time isn't known, the buffer bar is there instead). Point at it for the station with its format, bitrate, sample rate and favorite star, and for the controls: previous and next track, ±30 seconds, play, the distance to live, thumb up, volume, Shazam, the megaphone and AirPlay. The pin keeps it on top of other windows, and the arrows return to the full window. It resizes freely and always stays square.

### Compact window

<p align="center">
  <img src="docs/screenshot-compact.png" alt="The main window at its smallest: icon-only tabs, only the current station, and the full player bar" width="640">
</p>

The main window scales down to 640 × 234 points. When narrow, the tabs and buttons show only their icons and the volume slider steps aside. When low, Home shows only the station that is playing.

### Menu bar and keys

Closing the window only hides it: buffering goes on. The radio icon in the menu bar has the main controls, and the Dock icon, ⌘0 or *Open Window* bring the window back. The app quits only from its menu (⌘Q).

| Key | Action |
|---|---|
| Space or ⌘P | Play and pause |
| ⌘. | Stop and resume buffering |
| ⌘← / ⌘→ | 30 seconds back / forward |
| ⌥⌘← / ⌥⌘→ | Previous / next track |
| ⌘L | Jump to live |
| ⌘D | Favorite |
| ⌥⌘L | Like the song playing |
| ⌘I | Recognize with Shazam |
| ⌥⌘M | Mini player |
| ⌘0 | Main window |
| ⌘, | Settings |

### Settings

<p align="center">
  <img src="docs/screenshot-settings.png" alt="Settings with the tabs General, Playback, Skip, Music, Data and About; Playback is open: Play last station on launch, Buffer on Launch, Buffer Multiple Stations, Maximum Buffer, Tone When Buffering and Audio Output" width="520">
</p>

- **General**: light, dark or automatic; English or German, as the Mac is set or for this app alone; show or hide format and bitrate below the station name (on the iPhone and iPad under *Playback*); hide the Dock icon; look for updates automatically.
- **Playback**: play the last station on launch. If something was playing when you quit, it plays again on the next launch anyway. **Buffer on Launch** (1 to 30 minutes, normally 2) is how long the app buffers before a station starts: the last station on launch, also when you click it yourself, and every station you switch to. The player shows *Buffering… 3:20 of 15:00* meanwhile. If a break is on just then, the music before it starts anyway; without any, the player shows *Waiting for music…* until 30 seconds of music are there. On the iPhone and iPad the screen stays on until then. If you leave the app before, it goes on buffering and starts when that much is there. Until then it plays the tone, or silence if you turned the tone off, because iOS only lets an app that is playing go on buffering. It is also the distance to live that playback starts with, as far as that much is buffered, and the head start that is refilled at a break when less than half of it is left. **Maximum Buffer** (30 minutes, 1 hour or 2 hours, normally 2) is how far you can go back. When it is full, the oldest audio drops out as new audio comes in. The buffer bar always spans this time, so with a shorter buffer the same minutes look wider. A change works at once; if you are listening further back than the new length, playback moves up to its start. *Tone When Buffering* (*Sound* by default) is what you hear while a station fills its buffer before it starts, and when the music stops at a break to refill the head start: *Beep* sounds right away and every 5 seconds until the music plays, *Sound* plays a groove in a loop that fades out under the next song. If you pause yourself, it stays silent. It follows the volume, and stays silent when the app is muted. It is part of the sound the app plays, so it comes out of AirPlay speakers too. For *Sound*, the app converts the stream to AAC (256 kbit/s), as it does for crossfading. With *Direct* as the audio output on the Mac, you hear the beep instead. **Audio Output** is *AirPlay-capable* (default) or *Direct*, which reacts faster to skips but has no AirPlay. **Buffer Multiple Stations** keeps up to four stations buffering at once: the one playing and the ones you just left.

  - **Why:** normally a station switch throws the buffer away, and the new station starts from scratch with its wait. With this on, the station you left goes on buffering in the background, marked with a red dot in the list. Switch back and it plays on at once from where you left off, with its full buffer to skip ads.
  - **How many:** *Number of Stations* sets it, from 2 (normal) to 4, the playing station included. Switch to one more, and the station you haven't listened to for longest stops buffering.
  - **They share the buffer:** every station gets the same part of *Maximum Buffer*, rounded down to 5 minutes. 2 hours make 60 minutes each for two stations, 40 for three and 30 for four. Turning this on or raising the number shortens the buffer at once. *Buffer on Launch* is limited to half of a station's part, or half of *Maximum Buffer* with a single station.
  - **What it costs:** no more memory than one station, but data for every station that buffers: about 86 MB per hour each at 192 kbit/s, so about 345 MB for four.
  - **CPU:** the waiting stations are only downloaded and stored; talk detection and Shazam work only on the selected one. On a Mac, buffering four MP3 stations takes less than 1 % of one core, one station 0.3 %. Ogg and FLAC stations take more, as they are converted. When you switch back, the app catches up on what it hasn't checked yet, at about a second for each minute of audio.
  - **Stop buffering** and it stops for all stations, but each keeps its buffer. You can still switch between them, and each plays on from what it has. A station without a buffer turns buffering on again, for all of them; the piece in between is missing.
  - **Turn it off** and the waiting stations stop at once.
- **Skip**:
  - **Play** plays everything, ads and talk included.
  - **Mute** plays silence instead.
  - **Skip** jumps to the end of the section once it is in the buffer, and mutes until then.
  - **Safety Margin at Song Start** and **at Song End** (1 to 10 s, normally 1 s) cut that much more after and before every section without music, so no scrap of an ad or a voice slips through. In return, a song may lose a moment there. A larger value at the start helps when a station plays its jingle over the first seconds. Direct changes from one song to the next are not touched.
  - The choice between these three lasts until you quit the app: every launch begins with *Skip*.
  - *Crossfade* (off by default; 1, 2, 3, 5 or 10 s) softens every cut: the next song begins while the previous one fades out, also around skipped songs. When the next song isn't buffered yet, when *Mute* silences a break, and with the Mac's direct audio output (MP3 stations only), the music fades out and back in instead. When the station itself goes from one song to the next, nothing is changed. While it is on, the app re-encodes the sound (AAC, 256 kbit/s).
  - *Skip disliked songs* jumps over songs you marked *Dislike* (thumb down, or the context menu in the history) and songs you skipped three times with *Next Track*. The app counts skips even while this is off; a skip in the last 20 seconds of a song doesn't count, nor does one during talk or of a song you like. A song is skipped once its end is buffered. The *Disliked Songs* list below the switch works like *Favorite Songs*, with length and **⋯** menu; deleting a song there brings it back. Also, clicking a skipped song plays it anyway.
- **Music**: Shazam on or off, and whether songs open in Apple Music, Spotify or Shazam.
  - *Send Notification* (off by default) shows a silent notification from *Smart Radio Player* when one of your favorite songs is in the buffer ahead, with title, artist, station and about how long it takes (this time counts down quietly, without a new notification), or, close to live, when it is already playing. A click or tap on it jumps to the song, also later on or from another buffered station. The notification disappears once the song plays; if you skip the song, it stays as long as the song is in the buffer. A song you like while it is already buffered is not announced. Switching it on shows a sample right away, and if the system blocks or delays the notifications, the settings say so. It works while the app is playing, also in the background, for the station you are listening to: the further behind live you are, the earlier it comes. Each device has its own switch.
  - *Favorite Songs* lists every song you gave a thumb up with its length, also those no longer in the history; a song's **⋯** menu opens it in the music app you chose or deletes it, which takes the thumb back (a swipe to the left does too). The arrows at the top sort this list and the *Disliked Songs* by name, artist, date favorited (or added) or last played (as far as the history goes back).
  - *Even volume* plays all songs equally loud. Each song gets one fixed level, so quiet and loud passages within it stay as they are. With the direct audio output it works for MP3 stations only.
- **Data**: start with an empty history on every launch (off by default), clear the history now (the song playing stays), export the station list with its folders to a JSON file or import one (only stations you don't have yet are added, nothing is replaced), open the folder with the logs.
- **About**: version, links to the website, manual and privacy policy, and *Send Feedback*, which opens an email to us with the app and system version in the subject.

You can skip at most as much as you are behind live. With about ten minutes of non-music an hour, half an hour of head start lasts about an hour and a half until half of it is used up. Then playback pauses at a break, before the next song, until the head start you set is buffered again. Radio only arrives in real time, so a minute of head start takes a minute to refill. To get a long head start right away, play an earlier song from the history again: you hear the music since then a second time, but there is no waiting.

## iPhone

The same radio also runs on the iPhone and iPad (iOS or iPadOS 17 or later), built from the same core: buffering ahead, skipping what isn't music, sound analysis, Shazam and the station search. Like the Mac app it starts empty; the stations sync with the Mac through iCloud (see [Stations](#stations)).

<p align="center">
  <img src="docs/screenshot-iphone-stations.png" alt="iPhone, Stations: the buttons for settings, adding, filtering and more at the top, two folders and the stations as tiles with their covers, the playing one outlined in red; the mini player and the tab bar at the bottom" width="200">
  <img src="docs/screenshot-iphone-player.png" alt="iPhone, full player: the station with format, bitrate and favorite star, the song cover, title and artist with the thumb up, song time, buffer bar, the red buffering button, the badge with the distance to live, previous, 30 seconds back, pause, 30 seconds forward, next; below the megaphone, the link to the music app, AirPlay and sleep timer" width="200">
  <img src="docs/screenshot-iphone-history.png" alt="iPhone, History: the filter and more buttons at the top, the songs buffered ahead, and below them the songs played with cover, title, artist, time and length" width="200">
  <img src="docs/screenshot-iphone-no-music.png" alt="iPhone, Speech: behind live, buffered and skipped, the sections without music found, and the event log with titles and skips" width="200">
  <img src="docs/screenshot-iphone-widgets.png" alt="iPhone Home Screen with the widgets: Radio in medium size with cover, thumbs up, pause and next and the stations below, Stations in medium and small size, and Radio in small size" width="200">
</p>

### Tabs

- **Stations.** Three menus at the top, as in Apple Music: **+** adds a folder or a station, the filter shows all stations (folders first, then the stations on Home) or only your favorites, and **⋯** switches between tiles and a list and sorts by name, date added, last played or most played (listening time over the last 30 days). Folders always come first; except by name, the folder with the newest, last or most played station is on top. The app notes when you last played a station on each device separately. The app remembers the choices. A tap plays a station, or pauses the one already playing. Before a switch that would lose the buffer, the app asks, [as on the Mac](#home). The selected station has a light red background, as on the Mac, also while it is paused or buffering; so does the folder it is in. In the list, swipe right to star a station, left to delete it. Its context menu has *Move to*, with *New Folder*. Swipe a folder to the left to delete it with all the stations in it; the app asks first. The gear opens Settings.
- **Add.** Searches [radio-browser.info](https://www.radio-browser.info), the open station directory. Results appear as you type, and your recent searches are listed while the field is empty. ⊕ adds a station, and a tap on the green checkmark removes it again; formats the app cannot play (video streams) are marked *not supported*. The + at the top adds a station by hand: name, stream URL and an optional cover URL. The first station you add is selected right away and starts buffering.
- **History.** *Buffered Ahead* lists the songs already buffered on the selected station, with how soon they come. *Played* lists what has already been on there, including songs you skipped, with cover and Shazam details, and *Other Stations* what you heard elsewhere. Every song shows its station, and a small pulsing play symbol marks the current song. The thumb you gave is in front of the cover, the Shazam symbol after the title. The menu at **⋯**, also shown when you touch and hold the song, opens the song in the music app you chose, jumps to a song while it is still in the buffer or opens it there too. Two menus at the top right, as for the stations: the filter shows all songs or only your favorites, and **⋯** adds the songs to your [Apple Music playlist](#history), opens the [statistics](#history), sorts by name, artist or last played and has *Clear History*, which keeps the song playing now.
- **Speech.** The sections without music found in the buffer, and the event log: titles, ads, talk found by the sound analysis, Shazam matches.

### Player

- **Mini player.** A bar above the tab bar with cover, title, station and artist (long ones scroll), play and next track, as in Apple Music. On iOS 26.1 and later it sits in the tab bar's own accessory slot and shrinks with it when you scroll; before that it floats just above the tab bar.
- **Album.** The full player shows the album after the artist (*Artist — Album*) if Shazam knows it. Singles don't count as albums.
- **The megaphone.** The megaphone button in the full player shows what happens when there is no music, and a tap changes it: skip, mute or play. When less than half the head start you set would be left after a break, or a break comes too close to live to be skipped, playback pauses there until the head start is full again; the player shows how far it is. To not wait at all, tap the megaphone until it shows *Play*: rebuffering ends at once, and you hear the ads and talk instead. On the iPad the button is also in the player bar.
- **Full player.** A tap on the mini player opens it: the station with its favorite star, format, bitrate and sample rate (measured from the audio itself), the large cover (song cover from Shazam, otherwise the station logo) on a blurred background, title and artist with the thumb up (they scroll when they are too long; not with *Reduce Motion*), the song time (when Shazam knows it; drag to move within the song), the buffer bar (tap or drag to jump, a bubble shows what plays there while you drag; red parts contain no music), the head start and the **LIVE** badge, previous/next track, ±30 seconds, play and pause. The buffering button below the buffer bar blinks red while buffering; a tap stops buffering and the download and turns it black (white in dark mode), without touching playback, just [as on the Mac](#stopping-the-buffering). Below: Shazam (blue once recognized), the Apple Music link, AirPlay and the sleep timer (moon).
- **Settings**, in categories like on the Mac. *Playback*: playing the last station on launch, how long to buffer before that, buffering multiple stations and how many, the maximum buffer, the tone when buffering (off, beep or sound), and whether format and bitrate are shown. *Skip*: what to do when there's no music (Play, Mute, Skip), the safety margins, fading around cuts, and skipping disliked songs. *Music*: Shazam on or off, notifications for favorite songs and the list of them, even volume, and whether songs open in Apple Music, Spotify or Shazam. *Data*: starting with an empty history, clearing it now, and exporting the station list with its folders to a JSON file or importing one, also from the Mac app.

### iPad

The iPad has the window of the Mac app, sized for fingers: the same [tabs, tiles and folders](#home), [History](#history), [Speech](#speech) and the [player bar](#the-player-bar), full screen or in a window, upright or sideways. The status bar is hidden to leave the space to the app. The three round menus above the stations are those of the iPhone: **+** adds a folder or a station, then the filter, and **⋯** switches between tiles and a list and sorts.

<p align="center">
  <img src="docs/screenshot-ipad-home.png" alt="iPad, Home: folders and stations as tiles, the playing station outlined in red, and the player bar at the bottom with previous, 30 seconds back, pause, 30 seconds forward, next, cover, title, buffering button, distance to live, favorite star, thumb up, the button that opens the song, the megaphone, AirPlay, sleep timer and the timeline; the gear for the settings in the upper right corner" width="780">
</p>
<p align="center">
  <img src="docs/screenshot-ipad-history.png" alt="iPad, History: the songs buffered ahead with how soon they come, below them the songs played with cover, title, artist, time, station and length" width="256">
  <img src="docs/screenshot-ipad-player.png" alt="iPad, full player: the station with format and bitrate, the large cover, title and artist, the song time, the buffer bar and the controls" width="256">
  <img src="docs/screenshot-ipad-no-music.png" alt="iPad, Speech: behind live, buffered and skipped, the sections without music found, and the event log" width="256">
</p>


- **Touch and hold** a station or folder for its menu (edit, move, delete), or drag it to sort it or drop it into a folder. With a trackpad or mouse the pencil and bin appear as on the Mac.
- **The cover** in the player bar opens the full player.
- **The gear** in the upper right corner opens the settings.
- **The timeline** shows what is there while your finger is on it, and jumps when you let go.
- **Tooltips:** with a mouse or trackpad, rest the pointer on a button and the app names it, like on the Mac.
- **Volume** is set with the buttons on the iPad. With a keyboard, the [playback shortcuts](#menu-bar-and-keys) of the Mac work too.
- In a very narrow window, the app switches to the iPhone layout.

### On the phone

- **Lock screen and Control Center:** title, cover, length and position of songs Shazam knows, play and pause, previous and next track, and dragging within the song, so AirPods and car controls work too.
- **Widgets:** *Radio* shows the cover, song and station with play and pause; the medium size adds a thumbs up for the song, the next track and your stations, and there is one for the lock screen. Tapping it opens the player. *Stations* plays a station with one tap, favorites first. On iOS 18 and later, Control Center gets two buttons: *Play Radio* and *Like*. The buttons work without opening the app, also after you closed it.
- **Siri and Shortcuts:** say *“Play SWR3 in Smart Radio”*, *“What is playing in Smart Radio”*, *“Like this song in Smart Radio”*, *“Dislike this song in Smart Radio”* or *“Sleep timer in Smart Radio”*. The Shortcuts app has the actions *Play Station*, *Play Radio*, *Pause Radio*, *Next Track*, *Current Song*, *Like*, *Dislike* and *Sleep Timer*, for example to start a station every morning or when you get into the car. They work without opening the app. Also on the iPad.
- **Background:** while you listen, the app plays and buffers for as long as you like. That includes stopping at a break to refill the head start: the app plays silence then (or the tone you chose for it), so iOS keeps it running and the music goes on by itself. If you pause yourself, it stops buffering in the background after about 30 seconds, so it no longer uses data or battery. Play on the lock screen, or opening the app, starts it again, unless you had stopped buffering yourself. What was buffered before stays; the time in between is missing. If you leave the app while a station is still filling its buffer, that works the same way: the tone or silence keeps it running, and the music starts once the buffer is as full as you set it. All of this holds for every station that buffers, also with *Buffer Multiple Stations*. If iOS closes the app, the buffers are gone. Unplugging headphones or disconnecting AirPods pauses. After a call or Siri it only continues if it was playing before. If the player fails, it restarts by itself where you were.
- **Buffer:** the last two hours, like on the Mac. *Maximum Buffer* in Settings makes it smaller.
- **Interruptions:** a call or another app pauses playback; when iOS allows it, playback resumes afterwards.

### Installing

The app is on the [App Store](https://apps.apple.com/app/id6847278901). If you want to build it yourself, this puts it on your own iPhone:

1. Install [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`).
2. Set `DEVELOPMENT_TEAM` (and, if needed, `PRODUCT_BUNDLE_IDENTIFIER`) in `iOS/project.yml` to your own team. For Shazam, the bundle identifier needs the ShazamKit service, as described under [Shazam](#shazam); for playlists in Apple Music it needs MusicKit as well.
3. Connect the iPhone to the Mac, turn on Developer Mode on the phone, and run:

```sh
scripts/ios-install.sh              # first connected iPhone
scripts/ios-install.sh <device-id>  # a particular one (xcrun devicectl list devices)
```

The script generates the Xcode project from `iOS/project.yml`, builds a release with your team, installs and launches the app. Signed with a paid Apple Developer team, the app runs for a year before it needs reinstalling; with a free Apple ID it is only seven days. The app shares `RadioController` and the `SmartRadioCore` package with the Mac app; the iPhone views are in `iOS/Sources`, the iPad uses the Mac app's views from `Sources/SmartRadioPlayer`.

## How it decides what is music

The sound decides, on every station alike:

1. **The sound itself.** Apple's on-device sound classifier ([SoundAnalysis](https://developer.apple.com/documentation/soundanalysis)) checks the buffer just behind live in 3-second windows. Clear speech, even over a music bed, marks a section as *no music*: presenters, news, ads, station announcements. Singing and rap have classes of their own, so vocals don't count as talk. Short music stings inside talk are bridged. On average a section has to sound far more like speech than like singing or rap, because rap can pass for talk for a while; a single 3-second window never counts on its own. If a new title follows within 10 seconds of the talk, the section reaches up to it, as there is usually still a jingle in between. Where iOS doesn't let Apple's classifier run, the app's own takes over: see [Why its own speech recognition](#why-its-own-speech-recognition).
2. **Shazam, checked against the sound.** Ads often run over music Shazam knows. So when Shazam names a song, the app first checks whether somebody is talking there: if so, it isn't a song. Where Shazam hears a song and nobody clearly talks over it, nothing counts as *no music*, so a sung intro is kept.
3. **The gap between two songs.** Shazam knows when a song ends, but not whether the next one starts right away. So the app checks: if talk follows, even briefly, or if the next song really starts later, the part in between is skipped, even when it doesn't sound like talk, such as an ad with music.
4. **The traffic signal.** Some stations still send the standard tone of German traffic radio, the *Hinz-Triller* (2350 Hz modulated with 123 Hz): long before an announcement, short after it, often too quiet to notice. The app skips exactly from one to the other, so a warning that interrupts a song leaves the song intact. Measured on SWR1 and SWR3; seven other stations did not send it.

The titles a station sends never skip anything. Many stations leave the last song title showing during their ads, or show their own name while music plays. The app uses titles only to name songs; a title that is just the station's name, a slogan, *Jingle*, *News* or the like is not taken for a song name.

An ad with music only and no voice can't be told from a song by its sound. If the station doesn't play a song from its beginning or fades it in early, the app looks for the place where it can first be heard and starts it there.

All of it runs ahead of what you hear, so the decision is made long before playback gets there.

### Why its own speech recognition

A radio mostly plays with the iPhone in a pocket, and that is exactly when iOS blocks Apple's sound classifier: as soon as the app is in the background or the screen is locked, it returns only an error. Until version 1.2.45 the app therefore missed talk there, unless Shazam noticed the gap.

So the app now brings its own: a small neural network, about 200 KB, that tells speech, music and vocals apart in the same 3-second windows. It runs on the CPU, which iOS allows in the background, and takes about a twentieth of a second for a minute of sound on a Mac. Nothing leaves the device.

- **Trained on radio.** It learned from Apple's classifier on recordings of 28 stations, mostly in German and English. It knows no station in particular, and no words: it goes by how speech sounds.
- **How good it is.** On seven other stations, which it had never heard, it found 95% of the seconds Apple's classifier marks as talk, and 95% of the seconds it marked matched. It can be wrong where Apple's is right, for example with half-spoken singing in musicals.
- **Apple's still comes first.** Wherever Apple's classifier works, such as on the Mac or with the app open, it decides. The app's own runs alongside, and the log notes where the two disagree.
- **A second check when you open the app.** Apple's classifier then goes over the part of the buffer that only the app's own has heard, from the point you are listening to on. Talk it finds there is skipped too, and where the app's own cut too much or was wrong, the music comes back.
- **It doesn't learn on your device.** Training takes place on a Mac; the tools are in [research/speech-model](research/speech-model).

**Shazam leads, the station's titles come second.** Shazam listens to the buffered audio, not through the microphone, just behind live: every 5 seconds, but only every 30 seconds in the middle of a song it knows, because start and length tell when the song ends. A new title from the station, a break or a reconnect brings it back to 5 seconds; during songs Shazam doesn't know it listens every 15 seconds. A hit that fits the station's title counts at once. Otherwise a new song starts as soon as two checks agree on it and on where it began; single hits are often wrong. If the station announces a suite or medley, it stays one entry under the station's title, even though Shazam names its parts. As Shazam tells how far into the song it is, the song starts where it really begins, even if the station announces it much later (30 seconds on some stations). When the station's title arrives, it joins the song already found. If Shazam doesn't know a song, the station's title counts: the song then starts where the previous one ends, computed from its start and length or, if the station cut it short, from where it was last heard, or earlier than announced by the station's usual delay, which the app measures with every song it can place exactly. The measurements are stored with the station, sync through iCloud and get more accurate over time.

**A second look while you listen.** 30 seconds into a title, Shazam checks what is really playing. If it is still the previous song, the app looks for its end and moves the new title there, instead of listing the same song twice.

## Building

You need a Mac with **macOS 14** or later and **Xcode** (or the Swift toolchain, 5.10 or later).

```sh
swift build                 # build
swift test                  # unit tests
scripts/click-tests.sh      # clicks through the iPhone and iPad app in the simulator
swift run SmartRadioPlayer  # run from the terminal
scripts/make-app.sh         # build/SmartRadioPlayer.app, signed, with icon and languages
scripts/release.sh          # Developer ID signed, notarized zip in build/release
scripts/testflight.sh       # iPhone app archived and uploaded to TestFlight
```

`make-app.sh` builds a release, makes the app icon from `Resources/AppIcon.png`, copies the languages and signs the app with the *Apple Development* certificate of the team in `TEAM_ID`. Set `TEAM_ID` to your own team, or `SIGN_IDENTITY` to a certificate by name.

For iCloud sync of the stations, the Mac app also needs an embedded provisioning profile. Since the app is built with SwiftPM rather than Xcode, `scripts/mac-profile.sh` builds an empty helper app with the same bundle identifier and lets Xcode sign it: Xcode turns on iCloud for the App ID, registers this Mac and creates the profile, which the script keeps in `build/`. `make-app.sh` calls it when the profile is missing or has expired. Without a profile (or with `SIGN_IDENTITY`) the app is signed without iCloud and keeps its stations locally.

`release.sh` builds an archive and lets Xcode export it with *Developer ID* (Xcode's cloud-managed certificate is enough). It then notarizes, staples and zips the app. It needs a notarytool profile in the keychain once:

```sh
xcrun notarytool store-credentials SmartRadioPlayer --apple-id <your Apple ID> --team-id <team>
```

### Shazam

Shazam answers only apps it knows.

1. In the [Apple Developer portal](https://developer.apple.com/account/resources/identifiers/list), under **Identifiers**, add an App ID with the app's bundle identifier (`com.rummeyer.SmartRadioPlayer`, or your own).
2. Tick **ShazamKit** under **App Services**.
3. Sign the app with the same team. With another team, Shazam's server answers *401 – Missing entitlements*, and the app shows *ShazamCore error 102*.

Right after switching the service on, Apple may take a while to know it everywhere. Until then some requests fail, and the app tries again after a few seconds, or after two minutes if it fails three times in a row. Without Shazam, everything else works and the app shows the titles the station sends.

## Stations

Stations, folders and favourites sync between the Mac and the iPhone through iCloud (the key-value store of the iCloud account both devices are signed in to). The newest change wins; when a device syncs for the first time, its stations are added to those already in iCloud. Edits made directly in the JSON files are synced with the next change in the app. Liked songs sync the same way. Disliked songs, including how often you skipped a song, are merged song by song: the newest change to a song wins, so nothing gets lost when two devices change the list at the same time, and *Play Again* on one device applies to all. The listening statistics work differently: each device writes only its own under its own key, and the statistics screen adds them up, so two devices playing at once never overwrite each other; clearing sets a date, and every device that sees it clears its own. The history, the last station, the settings and the volume stay on each device.

The stations are kept in `~/Library/Application Support/SmartRadioPlayer/stations.json`, the folders in `folders.json` next to it. Both are readable JSON. If a file can't be read, for example after a typo while editing, the app keeps it as `stations.json.bad` and takes the stations from iCloud. *Export* in Settings → Data writes both to one file; *Import* reads that file or a `stations.json`. Per station:

| Field | What it does |
|---|---|
| `streamURL` | The MP3, AAC, Ogg or FLAC stream, an HLS playlist, or an .m3u or .pls link to one of them. |
| `folder` | The folder it is in, or none for Home. |
| `titleDelays` | Learned by the app: how many seconds after a song's start the station announces it (the last 25 measurements). Delete it to start over. |

Every title, section and skip is written to `~/Library/Logs/SmartRadioPlayer/` as a tab-separated file. `research/icy_logger.py` logs a stream's titles without the app. While Apple's classifier works, the app's own network listens along, and the file also notes where the two disagree. `research/speech-model` trains that network. The files stay on the device.

There are no detection rules per station: every station is judged by the same ones. While talk goes on, the app stays silent until its end is known, but no longer than 8 minutes.

## How it works

```
stream ─► ICY parser ─► audio frames ─► time-shift buffer ◄─ cursor ─► AVPlayer (AirPlay) / AudioQueue
             │                              ▲      │
             └─ StreamTitle ─► song names ──┤      └─► SoundAnalysis (speech), Shazam ─┐
                                            └──────────── sections without music ◄─────┘
```

All in Swift, with no dependencies.

- **`SmartRadioCore`** holds the stream clients (a continuous stream or HLS, behind one `RadioStream` interface), the MP3/AAC frame parser, the converter for Ogg and FLAC (with stb_vorbis for Vorbis, in `CStbVorbis`), the buffer, the detection and the outputs. **`SmartRadioPlayer`** is the SwiftUI app.
- **Playback.** The cleaned-up MP3 or AAC frames go either to an `AVPlayer` through a small HTTP server on `127.0.0.1` (the default, so AirPlay works) or straight to macOS's decoder through an `AudioQueue`.
- **Skipping and muting.** Skipping moves the cursor in the buffer. Muting swaps frames for silent ones of the same length, so playback never stops.
- **Volume over AirPlay.** macOS ignores an app's player volume there, so the app lowers the gain stored in each MP3 frame instead, without decoding it. AAC has no such simple spot, so it is decoded, scaled and encoded again.
- **Buffer size.** The buffer keeps the last two hours, or less with *Maximum Buffer* or *Buffer Multiple Stations*, wherever you are listening. When new audio comes in, the oldest drops out. The buffer bar shows the same span.

## Limits

- **Unencrypted streams.** For a station with an `http://` address the app tries `https://` first and falls back to the plain connection, as some stations offer nothing else.
- **MP3 and AAC**, HE-AAC (AAC+) included, as a continuous stream or via HLS (as many public broadcasters use it). Links to .m3u and .pls lists are followed. Encrypted or fMP4 HLS is not supported. HLS streams often carry no song titles; Shazam fills in.
- **Ogg and FLAC:** Ogg Vorbis, Opus, FLAC and Ogg FLAC. The app decodes them as they arrive and encodes them again as AAC at 256 kbit/s, so buffering, detection, Shazam and AirPlay work exactly as for AAC stations. Song titles come from the comments the station sends with each song. Opus and FLAC use the system's decoders; Vorbis uses the public-domain [stb_vorbis](https://github.com/nothings/stb) by Sean Barrett (in `Sources/CStbVorbis`), because iOS has no Vorbis decoder.
- **The buffer lives in memory.** Two hours take about 200 MB at 128 kbit/s, 255 MB at 192 and 450 MB at 320, and a *Maximum Buffer* of one hour halves that. With *Buffer Multiple Stations* the stations share that. Switching stations or quitting starts a new buffer, unless *Buffer Multiple Stations* keeps the previous ones going (see [Settings](#settings)).
- **Detection isn't perfect.** An ad without any voice passes for music, a spoken passage inside a song may be taken for talk, and a station call of 3 seconds is usually heard.
- **For your own listening.** Saving or passing on a station's program may be restricted by copyright and by the station's terms.

## License

[PolyForm Strict 1.0.0](LICENSE): you may read the code and use the software for noncommercial purposes, but not change it, pass it on or sell it. Station names, logos and streams belong to their owners. `Sources/CStbVorbis/stb_vorbis.c` is by Sean Barrett and in the public domain (or MIT, as you prefer). This app is not made by, or affiliated with, any radio station, Shazam or Apple.
