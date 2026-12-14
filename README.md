<p align="center">
  <img src="docs/icon.png" alt="The app icon: a wooden valve radio with a cloth speaker grille and a tuning dial" width="128">
</p>

<h1 align="center">Smart Radio Player</h1>

<p align="center">
  <a href="https://github.com/rummeyer/SmartRadioPlayer/releases/latest"><img src="https://img.shields.io/github/v/release/rummeyer/SmartRadioPlayer" alt="Latest release"></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-blue" alt="License: MIT"></a>
  <a href="https://buymeacoffee.com/rummeyer"><img src="https://img.shields.io/badge/Buy%20Me%20a%20Coffee-ffdd00?logo=buymeacoffee&logoColor=000" alt="Buy Me a Coffee"></a>
  <img src="https://img.shields.io/badge/macOS-14%2B-black?logo=apple" alt="macOS 14+">
  <img src="https://img.shields.io/badge/Swift-5.10-f05138?logo=swift&logoColor=white" alt="Swift 5.10">
  <img src="https://img.shields.io/badge/Shazam-song%20recognition-0088ff?logo=shazam&logoColor=white" alt="Shazam song recognition">
</p>

<p align="center">
  Internet radio for the Mac that <b>records ahead and skips the ads</b>:<br>
  listen a little behind live, and when an ad break comes, jump straight to its end — without a gap.
</p>

<p align="center">
  <img src="docs/screenshot-home-light.png" alt="Home: the station tiles with favorites starred and Klassik Radio Games playing; below, the floating player bar with the LIVE badge, the favorite star, Shazam, settings, AirPlay, volume and the buffer timeline" width="780">
</p>

---

## Why

Private radio stations play ads, and a radio has no fast-forward. A stream does, though, once something keeps recording it: Smart Radio Player records the station from the moment it starts, plays it back from that recording, and knows where the ad breaks are. If the end of a break has already been recorded, it jumps there; if not, it stays quiet until the break is over. It is built first of all for [Klassik Radio](https://www.klassikradio.de), and works with other MP3 streams too.

## What it does

**Records ahead.** From the moment the app starts, it records the station into a buffer of two hours in memory. Playback runs from that buffer: start up to two hours behind live, or pause — recording goes on, and the head start grows. ⏪ and ⏩ move 30 seconds, the **LIVE** badge shows how far behind live you are and takes you there, and a click on the timeline jumps to that point.

**Finds the ads.** Shoutcast and Icecast streams send the current title with the audio. Music comes as *composer – work*; during the pre-roll and the ad breaks, Klassik Radio sends only the station's own name. The app turns that into ad breaks — red on the timeline, listed under **Ads** — with rules per station: the stream's own name (`icy-name`) as a title counts as an ad, as do titles matching regular expressions you set. Breaks shorter than a few seconds are dropped, and so are ones too long to be ads.

**Skips or mutes.** In the settings menu of the player bar (or the Playback menu): **Off**, **Mute** or **Skip**. *Skip* jumps to the end of a break once its end is in the buffer, and mutes until then if it is not — when you listen live, say. *Mute* stays on the break and plays silence instead, frame by frame. You can skip at most as much as you are behind live: with about ten minutes of ads an hour, half an hour of head start lasts some three hours.

**Knows the song.** With [Shazam](https://developer.apple.com/shazamkit/), the app recognizes each track — not through the microphone, but from the recorded audio itself. As the buffer runs ahead of what you hear, a track is often known before it plays: the cover, the performers and a link to Apple Music or Shazam appear in the player bar and the history. Clicking the Shazam button (⌘I) recognizes what you are hearing right now, from the last 11 seconds played; during an ad break whose title the station forgot to reset, a match ends the break.

Previous and next track (⌥⌘← / ⌥⌘→) jump between songs inside the buffer; next works once the following song is already buffered ahead. The history shows songs buffered ahead and lets you jump to any entry that is still buffered. Behind the play position the buffer keeps as much as it can hold ahead, so you can go back as far as forward.

Besides the titles, the app listens: Apple's on-device sound classifier (SoundAnalysis) checks the buffer just behind live in 3-second windows and marks talk, news and ads as non-music, even when the station leaves the song title showing. Short music stings inside talk are bridged; sections under 9 seconds are ignored. It can be turned off in Settings.

A mini player (⌥⌘M, or click the artwork in the player bar) shows the cover large in a small square window, with controls on hover; it can stay on top of other windows.

**Your stations, in folders.** Station tiles or a list, and folders as on the iPhone: drop one station on another and they share a new folder, drop a station on a folder to file it, and within a folder dragging changes the order. Pencil and bin on every tile when you point at it, and *Move to* in its context menu. The 32 free channels of Klassik Radio come along — Live, Movie and Games on Home, and the theme channels in six folders by theme: composers, piano and new classics, mood, relax and lounge, film and stage, rock and jazz.

**Adding stations.** **Add Station**: **Search** finds stations in [radio-browser.info](https://www.radio-browser.info), the open station directory; **Add Manually** takes a name, a stream URL and a cover. Each station can be edited later, ad rules included.

**Favorites.** The star in the player bar marks the station playing, and the filter button on the top right of Home — as in Apple Music — shows all stations or only your favorites, sorted your own way or by name.

**AirPlay.** The AirPlay button in the player bar, as in Apple Music, picks where the sound goes — a HomePod, say. On the Mac, AirPlay follows only `AVPlayer`, so by default the app plays through one: a small server on `127.0.0.1` hands it the stream with the ads already skipped or muted, a few seconds ahead of real time. Settings → Audio Output → *Direct* plays through an `AudioQueue` instead: it reacts faster to skips, but without AirPlay.

**History.** What you actually heard, with the time, the station and — once recognized — the cover and a link to the track.

**Out of the way.** Closing the window only hides it: recording and buffer go on, the radio icon in the menu bar keeps the main controls, and the Dock icon, ⌘0 or *Open Window* bring the window back. The app quits only from its menu (⌘Q). The **Playback** menu has the keys: ⌘P play and pause, ⌘← and ⌘→ 30 seconds, ⌘L live, ⌘D favorite, ⌘I Shazam.

**Settings** (⌘,): light, dark or automatic; the language; the Dock icon; playing the last station on launch; what to do with ads and how much head start to take; Shazam and where songs open; clearing the history.

**In your language.** English and German, as the Mac is set — or for this app alone under Settings → Language.

## What you need

- A Mac with **macOS 14** or later.
- **Xcode** (or the Swift toolchain, 5.10 or later) to build it. The app is not on the App Store.
- For **Shazam**: an Apple Developer team with an App ID for the app's bundle identifier and the **ShazamKit** App Service switched on (below). Without it, everything else works, and the app shows the titles the station sends.

## Download

A ready-built app is attached to each [release](https://github.com/rummeyer/SmartRadioPlayer/releases/latest). Unzip it and move *SmartRadioPlayer.app* to *Applications*. The app is signed with a development certificate but not notarized, so on first launch macOS asks for confirmation: open it with right-click → *Open*, or allow it under *System Settings → Privacy & Security*.

## Building

```sh
swift build                 # build
swift test                  # unit tests
swift run SmartRadioPlayer  # run from the terminal
scripts/make-app.sh         # build/SmartRadioPlayer.app, signed, with icon and languages
```

`make-app.sh` builds a release, makes the app icon from `Resources/AppIcon.png`, copies the languages and signs the app with the *Apple Development* certificate of the team in `TEAM_ID`. Set `TEAM_ID` to your own team, or `SIGN_IDENTITY` to a certificate by name.

### Shazam

Shazam answers only apps it knows. In the [Apple Developer portal](https://developer.apple.com/account/resources/identifiers/list), under **Identifiers**, add an App ID with the bundle identifier the app is built with (`com.rummeyer.SmartRadioPlayer`, or your own), and tick **ShazamKit** under **App Services**. The app has to be signed by the same team: with another team, Shazam's server answers *401 – Missing entitlements*, and the app shows *ShazamCore error 102*. Right after switching the service on, Apple may take a while to know it everywhere; until then, some requests go through and some don't, and the app simply tries again two minutes later.

## Stations and ad rules

The stations are kept in `~/Library/Application Support/SmartRadioPlayer/stations.json`, the folders in `folders.json` next to it — readable JSON, and Settings → Data opens it. Per station:

| Field | What it does |
|---|---|
| `streamURL` | The MP3 stream. |
| `folder` | The folder it is in, or none for Home. |
| `icyNameIsAd` | A title equal to the stream's own name (`icy-name`) counts as an ad. |
| `adTitlePatterns` | Regular expressions: a title that matches counts as an ad. |
| `minAdDuration` / `maxAdDuration` | Shorter breaks are dropped; longer ones are taken for a mistake. |
| `startPadding` / `endPadding` | Seconds added before and after a break, as the titles and the audio don't change in exactly the same moment. |
| `bufferCapacity` | The size of the buffer, in seconds. |

Every title, ad break and skip is written to `~/Library/Logs/SmartRadioPlayer/` as a tab-separated file, to see what a station sends and to tune its rules. `research/icy_logger.py` logs a stream's titles without the app.

## How it works

```
stream ─► ICY parser ─► MP3 frames ─► time-shift buffer (2 h) ◄─ cursor ─► AudioQueue player
             │                              ▲
             └─ StreamTitle ─► ad tracker ──┘  (ad breaks in stream time)
```

All in Swift, with no dependencies. `SmartRadioCore` holds the stream client, the MP3 frame parser, the buffer, the ad detection and the player; `SmartRadioPlayer` is the SwiftUI app. The cleaned-up MP3 frames go either to an `AVPlayer` through a loopback HTTP server (the default, for AirPlay) or straight to macOS's decoder through an `AudioQueue`. Skipping moves the cursor in the buffer, and muting swaps frames for silent ones of the same length, so playback never stops.

## Limits

- **MP3 streams only.** AAC streams show up in the search but can't be added yet.
- The buffer lives in memory: two hours at 192 kbit/s take about 180 MB. Switching stations starts a new buffer.
- Ad detection relies on what the station sends. For Klassik Radio, its own name during the breaks; other stations may need rules of their own.
- For your own listening. Recording or passing on a station's program may be restricted by its terms.

## License

MIT, see [LICENSE](LICENSE). Station names, logos and streams belong to their owners. This app is not made by, or affiliated with, Klassik Radio, Shazam or Apple.
