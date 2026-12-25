# App Review notes

Paste into App Store Connect → App Review Information → Notes.

## What the app does

Smart Radio plays internet radio stations the user adds: from the open directory radio-browser.info or by entering a stream address. It starts empty and ships with no stations. The stream is buffered in memory (time shift), so the user can pause, go back, and skip talk and commercials that are already in the buffer. The buffer is limited, is never written to a file, and is gone when the app closes or the station changes (optionally, up to three previous stations keep buffering so the user can switch back). No audio can be saved, exported or shared.

## How to test

1. Open **Add** (iPad: **Add Station**), search for any station (for example "jazz") and tap ⊕.
2. Open **Stations** (iPad: **Home**) and tap it. Playback starts after about two minutes of music are buffered; press play after 30 seconds to start sooner.
3. Sections without music appear red in the buffer bar of the full player (iPad: also in the bar at the bottom). The app skips them when playback reaches them. This can be changed in Settings (Off, Mute, Skip).

No account is needed.

## Why NSAllowsArbitraryLoads is set

The user can add any internet radio station, so the server addresses are not known in advance and cannot be listed as exception domains. Many radio stations still offer their stream over plain HTTP only. The app always tries HTTPS first and falls back to HTTP only if the station's server does not answer over HTTPS. `NSAllowsArbitraryLoadsForMedia` is not sufficient, because the app receives the stream with URLSession to buffer it, not with AVFoundation.

Only the public audio stream of a station can be loaded this way. No personal data, passwords or other user content is sent over these connections. The station search, station logos, Shazam and iCloud use HTTPS.

## Background audio

The app uses the audio background mode to keep playing radio when the screen is locked or another app is open. When paused in the background, it stops loading the stream after a few seconds.

## Shazam

Songs are identified with ShazamKit from the buffered stream. The microphone is not used.

## Apple Music (optional)

Open History, tap the menu at the top right and choose Add Songs to Playlist (iPad: the button next to Played). Only then does the app ask for access to Apple Music. It adds the songs recognized in the history to one playlist in the user's library, as catalog entries, not as audio from the radio. This needs an Apple Music subscription with library syncing. Everything else works without it.
