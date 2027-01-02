# App Store release, step by step

For **Smart Radio Player on iPhone and iPad**, version 1.3.1 (150), as a paid app, one-time purchase. Checked against Apple's help pages on December 18, 2026.

## Updating from 1.3.0 to 1.3.1

App Store Connect offers the **+** for a new version only once 1.3.0 is released.

1. Try build **150 (1.3.1)** from TestFlight on a real iPhone first, also with the screen locked.
2. Click the **+** next to *iOS App* and enter `1.3.1`.
3. **What's New**: paste the texts below, one per language.
4. **Description** in both languages: paste again from step 9 (the start after 30 seconds is gone).
5. **Build**: add **150 (1.3.1)**.
6. **App Review Information → Notes**: paste again from step 10, for the same reason.
7. **Screenshots**: replace pictures 1 (player) and 3 (history) in both languages, for iPhone and iPad (step 9). The others stay.
8. **Save → Add for Review → Draft Submissions → Submit for Review**.

**What's New in 1.3.1, German**

```text
• Beim Puffern zeigt der Knopf jetzt überall Pause, auch auf dem Sperrbildschirm. Die Musik beginnt von selbst, sobald die eingestellte Zeit gepuffert ist
• „Puffern beim Start“ geht jetzt ab 1 Minute
• „Maximaler Puffer“: 30 Minuten, 1 Stunde oder 2 Stunden
• Bevor alle Songs in die Playlist kommen, fragt die App nach. Bei einem einzelnen Song fragt sie nur, wenn er schon darin ist
• Im großen Player steht das Album hinter dem Interpreten, wenn Shazam es kennt
• Einstellungen → Musik: eine Liste all deiner Lieblingssongs, sortierbar und mit Link zur Musik-App
• Verlauf: Jeder Song hat sein eigenes Menü, zum Beispiel zum Öffnen in der Musik-App
• Sender suchen: Treffer schon beim Tippen, auf dem iPhone jetzt auch mit den letzten Suchanfragen
• Nach einer Pause im Hintergrund oder dem Sleep-Timer geht das Puffern wieder zuverlässig weiter
```

**What's New in 1.3.1, English**

```text
• While a station buffers, the button now shows pause everywhere, also on the lock screen. The music starts by itself once the time you set is buffered
• “Buffer on Launch” now starts at 1 minute
• “Maximum Buffer”: 30 minutes, 1 hour or 2 hours
• Before all songs go into the playlist, the app asks. For a single song it asks only if it is already there
• The full player shows the album after the artist if Shazam knows it
• Settings → Music: a list of all your favorite songs, with sorting and links to the music app
• History: every song has its own menu, for example to open it in the music app
• Station search: results appear as you type, and the iPhone now lists recent searches too
• Buffering reliably starts again after a pause in the background or the sleep timer
```

## Updating from 1.2.47 to 1.3.0

1. Try build **139 (1.3.0)** from TestFlight on a real iPhone first, also with the screen locked.
2. In App Store Connect, click the **+** next to *iOS App* in the sidebar and enter `1.3.0`. Texts, pictures and review details are carried over from 1.2.47.
3. **What's New**: paste the texts below, one per language.
4. **Screenshots**: replace the pictures in both languages and for both devices (step 9). All of them are new.
5. **Description** in both languages: paste again from step 9. New are the section about Favorite Songs and the lines about several stations at once, crossfade, Ogg, FLAC and HLS, Siri, the sleep timer, statistics and VoiceOver.
6. **Build**: add **139 (1.3.0)**.
7. **App Review Information → Notes**: paste again from step 10. They now also cover what is new in 1.3 and the sound while buffering in the background.
8. **App Store Version Release**: *Automatically release this version* puts the update out as soon as it is approved. Then **Save → Add for Review → Draft Submissions → Submit for Review**.

1.2.47 stays on sale during the review, also if Apple has questions about the update. Price, contract, age rating and privacy stay as they are.

**What's New, German**

```text whatsnew
Version 1.3 ist das bisher größte Update: Lieblingssongs, mehrere Sender gleichzeitig und viel mehr Sender, die funktionieren.

LIEBLINGSSONGS
• Daumen hoch für Songs, die du magst: im Player, im Widget, mit Siri oder im Kontrollzentrum (ab iOS 18)
• Auf Wunsch eine Mitteilung, wenn einer davon kommt. Ein Tipp darauf spielt ihn
• Songs, die dir nicht gefallen, überspringt die App auf Wunsch
• Alles über iCloud abgeglichen

MEHRERE SENDER GLEICHZEITIG
• Bis zu vier Sender puffern zugleich: Du schaltest um und hörst weiter, ohne neu zu warten
• Der Verlauf zeigt zuerst den gewählten Sender und nennt bei jedem Song, wo er lief

MEHR SENDER
• HLS-Streams, wie sie viele öffentlich-rechtliche Sender nutzen, dazu Ogg und FLAC
• Senderliste als Datei exportieren und importieren, auch zwischen Mac und iPhone

SCHÖNER HÖREN
• Überblenden: Der nächste Song beginnt, während der letzte ausklingt (1 bis 10 Sekunden)
• Beim Puffern auf Wunsch ein leiser Ton statt Stille
• Ein Knopf im Player wählt, was ohne Musik passiert: überspringen, stumm schalten oder spielen
• Am Pufferbalken ziehen: Eine Blase zeigt, welcher Song dort läuft
• Lange Titel laufen im Player durch und stehen im Verlauf ganz da

BESSER
• Werbung, Nachrichten und Moderation werden zuverlässiger erkannt, Rap und Gesang seltener für Sprache gehalten
• Reicht der Vorlauf für eine Pause nicht, puffert die App nach und spielt dann von selbst weiter
• Größerer Player auf dem iPad
• Die Statistik zählt die Hörzeit aller deiner Geräte zusammen
• Bedienbar mit VoiceOver und großer Schrift
• Übersichtlichere Einstellungen und eine ausführliche Anleitung im Web

Dazu viele Fehlerbehebungen, vor allem bei Verbindungsabbrüchen.
```

**What's New, English**

```text whatsnew
Version 1.3 is the biggest update so far: favorite songs, several stations at once, and many more stations that work.

FAVORITE SONGS
• Give songs you like a thumb up: in the player, in the widget, with Siri or in Control Center (iOS 18 and later)
• Get a notification when one of them is coming up, if you like. Tap it to play the song
• The app can skip songs you dislike, if you want
• All of it synced through iCloud

SEVERAL STATIONS AT ONCE
• Up to four stations buffer at the same time: switch over and keep listening without waiting again
• The history shows the selected station first and names the station of every song

MORE STATIONS
• HLS streams, as many public broadcasters use them, plus Ogg and FLAC
• Export your station list to a file and import it, also between Mac and iPhone

NICER TO LISTEN TO
• Crossfade: the next song begins while the last one fades out (1 to 10 seconds)
• A quiet tone instead of silence while buffering, if you like
• A button in the player sets what happens without music: skip, mute or play
• Drag along the buffer bar: a bubble shows which song plays there
• Long titles scroll in the player and are shown in full in the history

BETTER
• Ads, news and talk are recognized more reliably, and rap and singing are less often mistaken for talk
• If the head start is too short for a break, the app buffers more and then plays on by itself
• A larger player on iPad
• Statistics add up the listening time of all your devices
• Works with VoiceOver and large text
• Clearer settings and a detailed manual on the web

Plus many fixes, above all for dropped connections.
```

Every grey box is one field: copy it as it is. Menu names are those of the English App Store Connect; small differences are possible.

You need the role *Account Holder* in the team of Rummeyer Consulting GmbH: only that role can sign the contract for paid apps.

## Before you start: three decisions

1. **Rights to the stations.** Apple asks whether you have the rights to the third-party content your app shows (step 4). The app ships without stations and only plays public streams the user picks, as other radio apps do. Whether that is enough in the countries you choose is for you to decide, if in doubt with a lawyer. It is also the likeliest reason for questions from App Review, together with skipping the ads (guidelines 5.2.2 and 5.2.3). The review notes in step 10 address both openly. **Charging money makes this point weightier**: guideline 5.2.2 names apps that monetize access to a third-party service, and some stations allow only non-commercial use of their streams. You charge for the player, not for the programs, and the texts below say so.
2. **Your contact details become public.** A GmbH selling an app in the EU is a *trader*. Apple then shows address, phone number and email on the product page (step 2). Pick a phone number you are happy to publish.
3. **Countries.** Suggestion: all except *China mainland*, where many apps need a local filing number (ICP). Starting with Germany, Austria and Switzerland only is also fine; you can add countries at any time.

## Step 1: Test the build

Install build 56 from TestFlight on a real iPhone, and an iPad if you have one. Check: add a station, play, lock the screen, drag within a song, AirPods or car, a phone call, flight mode and back.

## Step 2: Contract, bank, tax and EU status

[App Store Connect](https://appstoreconnect.apple.com) → **Business**. Do this first: without it the app can only be offered for free, and Apple checks some of it by hand.

1. **Paid Apps Agreement**: tab **Agreements** → row *Paid Apps* → **View and Agree to Terms**. Accepting cannot be undone.
2. **Bank account**: **Bank Accounts → Add Bank Account** → Germany. Enter the IBAN of the GmbH and the account holder exactly as the bank has it. The account must belong to Rummeyer Consulting GmbH.
3. **Tax forms**: **Tax Forms → Add Tax Info**. Apple requires a US form from every seller. A few questions lead to the right one; for a German GmbH that is normally *W-8BEN-E*. After sending it, you can only change it through Apple, so have your tax adviser look at it if unsure.
4. **Other tax details**: if the page asks for more, such as the VAT ID or details for the EU rule *DAC7*, fill that in as well.
5. **EU status**: **Compliance → Digital Services Act → Complete Compliance Requirements** → *This is a trader account*. Enter address, phone number and email, confirm both codes and upload a document with the company's name and address, such as a current extract from the commercial register.

Go on when *Paid Apps* shows as *Active*.

**Lower commission:** enroll in the [App Store Small Business Program](https://developer.apple.com/app-store/small-business-program/) after signing. Apple then keeps 15 % instead of 30 %, for developers with up to 1 million US dollars in proceeds a year. It does not happen by itself, and starts 15 days after the end of Apple's fiscal month in which you are accepted, so enroll before the release.

## Step 3: Open the app and add the second language

**Apps** → your app. It already exists, because TestFlight uses it (bundle ID `com.rummeyer.SmartRadioPlayer`).

If the sidebar shows no iOS version yet, add one with the **+** next to *iOS App*. On the version page, the language menu is at the top right: make sure **German** and **English (U.S.)** are both there. Fill in every text once per language.

## Step 4: General → App Information

**Name** (both languages, 30 characters at most)

```text name
Smart Radio Player
```

If the name is taken, use this one:

```text name
Smart Radio Player – Vorlauf
```

**Subtitle, German**

```text subtitle
Internetradio mit Vorlauf
```

**Subtitle, English**

```text subtitle
Internet radio, buffered ahead
```

| Field | Choose |
|---|---|
| Primary language | German |
| Primary category | Music |
| Secondary category | Entertainment |
| License agreement | Apple's standard agreement |
| Content rights | *Yes*, it accesses third-party content, and you have the rights (see decision 1) |

**Digital Goods and Services**, if the section appears: *Can customers consume digital goods and services in this app?* → **No**. The app itself costs money, but inside it nothing is sold or unlocked. Read the question before you save: the answer for the EU is locked for 12 months.

## Step 5: Age rating

**App Information → Age Ratings → Set Up Age Ratings**

| Question | Answer |
|---|---|
| Parental controls, age assurance | No |
| Unrestricted web access | No |
| User-generated content, social media, messaging, shared location | No |
| Advertising | No (the app shows none; what a station broadcasts is not the app's) |
| Profanity or crude humor | Infrequent |
| Alcohol, tobacco or drug use or references | Infrequent |
| Mature or suggestive themes | Infrequent |
| Everything else (horror, dating, medical, sexual content, violence, weapons, gambling, contests, loot boxes) | None / No |
| Age categories and override | Not applicable |

The three *Infrequent* answers are there because song lyrics and news can contain such things and you do not choose the stations. The result should be **13+**.

## Step 6: General → App Privacy

**Privacy Policy URL** (both languages)

```text
https://rummeyer.github.io/SmartRadioPlayer/privacy.html
```

Then **Get Started → No, we do not collect data from this app → Save → Publish**.

Why this fits: you run no server and the app contains no analytics or advertising code. Search terms, Shazam signatures and station connections are only used to answer the request at that moment. This also matches the app's privacy manifest.

## Step 7: General → App Compliance

- **Regulated Medical Device**: *No*.
- **Digital Services Act**: should show your trader status from step 2.

## Step 8: Pricing and Availability

**Price Schedule → Add Pricing**

1. Base country: **Germany**
2. Choose your price → **Next**. If it is not in the list, click *See Additional Prices*.
3. Apple suggests prices for all other countries. Leave them as they are → **Next → Confirm**. Apple then adjusts them to exchange rates and taxes; the price in Germany stays.

| Field | Choose |
|---|---|
| Tax category | leave as it is |
| Availability | see decision 3 |
| iPhone and iPad apps on Mac (Apple silicon) | **off**: there is a separate Mac app with the same bundle ID, and the two would get in each other's way |
| Apple Vision Pro | **off**: never tested there |

## Step 9: The version page

Click the iOS version in the sidebar and set **Version** to

```text
1.3.1
```

### Screenshots

Delete the old pictures first, then drag all five pictures of a folder in at once; they are already in the right order. Each has a title above the device; the fifth shows the widgets. `swift scripts/store-titles.swift` makes them again from the plain screenshots.

| Language | iPhone, medium display (6.3″) | iPad 13″ |
|---|---|---|
| German | `appstore/screenshots/de/titled/iphone` | `appstore/screenshots/de/titled/ipad` |
| English | `appstore/screenshots/en/titled/iphone` | `appstore/screenshots/en/titled/ipad` |

The iPhone pictures are 1206 × 2622. That is what the slot *iPhone with Dynamic Island (medium display)* takes, the only iPhone size Apple requires. Larger ones (1320 × 2868) are refused there with "The file dimensions are invalid". Only upload from the `titled` folders: the pictures outside them have no title and are only the source for these and for the website. Pictures for iPhone Duo are optional until April 2027.

### Header and search results

Under **Header and Search Results**, one picture per language and place. Header: `appstore/poster/poster-de.png` and `poster-en.png` (3840 × 1646). Search results: `appstore/poster/search-de.png` and `search-en.png` (1920 × 1280, 3:2); the header pictures are refused there because of their shape.

### German

**Promotional Text**

```text promo
Dein Sender, ein Stück hinter live: Was schon gepuffert ist, kannst du überspringen, wiederholen oder in Ruhe später hören. Ohne Konto und ohne eigene Werbung.
```

**Description**

```text description
Smart Radio Player puffert deinen Radiosender voraus und spielt ihn ein Stück hinter live ab. Kommen Werbung, Jingles, Nachrichten oder Moderation, kann die App direkt zur nächsten Musik springen, soweit sie schon im Puffer liegt.

SO GEHT'S
• Sender suchen oder Stream-Adresse eintragen und antippen
• Nach rund zwei Minuten geht es los, auf Wunsch schon nach einer
• Je mehr Vorlauf du hast, desto mehr lässt sich überspringen. Auch in einer Pause wächst er weiter, solange die App geöffnet ist

KEINE MUSIK? DU ENTSCHEIDEST
• Überspringen, stumm schalten oder alles hören
• Erkannt wird am Klang, direkt auf deinem Gerät
• Wie gut das klappt, hängt vom Sender ab

JEDER SONG MIT COVER
• Shazam erkennt die Songs aus dem Radiostrom, nicht über das Mikrofon
• Laufzeit des Songs mit Regler: ziehen und an eine andere Stelle springen
• Weiche Übergänge: Songs auf Wunsch überblenden
• Verlauf mit allem, was du gehört hast, und den Songs, die schon gepuffert sind
• Songs in Apple Music, Spotify oder Shazam öffnen
• Gehörte Songs einer Playlist in Apple Music hinzufügen (mit Apple-Music-Abo)

LIEBLINGSSONGS
• Daumen hoch für Songs, die du magst
• Auf Wunsch eine Mitteilung, wenn einer davon kommt; ein Tipp darauf spielt ihn
• Songs, die dir nicht gefallen, auf Wunsch überspringen
• Über iCloud auf allen deinen Geräten

DEINE SENDER
• Suche im freien Verzeichnis radio-browser.info
• Eigene Stream-Adressen (MP3, AAC, Ogg und FLAC, auch per HLS)
• Bis zu vier Sender puffern auf Wunsch gleichzeitig: umschalten und ohne Wartezeit weiterhören
• Ordner und Favoriten, über iCloud auf iPhone, iPad und Mac abgeglichen

ÜBERALL DABEI
• Steuerung über Sperrbildschirm, Kontrollzentrum und AirPods
• Widgets für Home- und Sperrbildschirm
• Siri und Kurzbefehle, Sleep-Timer, Hörstatistik
• Bedienbar mit VoiceOver und großer Schrift
• AirPlay und Wiedergabe im Hintergrund
• Auf dem iPad mit großer Oberfläche, im Vollbild oder im Fenster

PRIVAT
• Einmal kaufen: kein Abo, keine In-App-Käufe
• Kein Konto, keine eigene Werbung, kein Tracking
• Der Puffer liegt im Arbeitsspeicher (höchstens 2 Stunden) und ist nach dem Beenden weg. Aufnehmen oder Speichern ist nicht möglich

Die App enthält keine Sender, du fügst sie selbst hinzu. Für die Programme sind die Sender verantwortlich. Zum Hören brauchst du eine Internetverbindung; unterwegs kann das Mobilfunkdaten verbrauchen.
```

**Keywords**

```text keywords
internetradio,webradio,sender,musik,stream,puffer,timeshift,zeitversetzt,verlauf,livestream
```

### English

**Promotional Text**

```text promo
Your station, a little behind live: skip, replay or save for later today whatever is already buffered. No account and no ads of our own.
```

**Description**

```text description
Smart Radio Player buffers your radio station ahead and plays it a little behind live. When ads, jingles, news or talk come along, the app can jump straight to the next music, as far as it is already in the buffer.

HOW IT WORKS
• Search for a station or enter a stream address, then tap it
• It starts after about two minutes, or after one if you like
• The more head start you have, the more can be skipped. It keeps growing while you pause, as long as the app is open

NO MUSIC? YOU DECIDE
• Skip it, mute it or hear everything
• Detection works by the sound itself, right on your device
• How well it works depends on the station

EVERY SONG WITH ITS COVER
• Shazam recognizes songs from the radio stream, not through the microphone
• Song time with a slider: drag to jump to another part
• Smooth transitions: crossfade songs if you like
• A history of everything you heard, and the songs already buffered ahead
• Open songs in Apple Music, Spotify or Shazam
• Add songs you heard to a playlist in Apple Music (with an Apple Music subscription)

FAVORITE SONGS
• Give songs you like a thumb up
• Get a notification when one of them is coming up, if you like; tap it to play the song
• Skip songs you dislike, if you want
• Synced through iCloud on all your devices

YOUR STATIONS
• Search the open directory radio-browser.info
• Add your own stream addresses (MP3, AAC, Ogg and FLAC, HLS too)
• Up to four stations can buffer at the same time: switch over and keep listening without waiting
• Folders and favorites, synced through iCloud on iPhone, iPad and Mac

WHEREVER YOU LISTEN
• Controls on the Lock Screen, in Control Center and on AirPods
• Widgets for the Home and Lock Screen
• Siri and Shortcuts, sleep timer, listening statistics
• Works with VoiceOver and large text
• AirPlay and background playback
• A large layout on iPad, full screen or in a window

PRIVATE
• Buy once: no subscription, no in-app purchases
• No account, no ads of our own, no tracking
• The buffer lives in memory (2 hours at most) and is gone when you quit. Nothing can be recorded or saved

The app contains no stations; you add them yourself. Stations are responsible for their programs. Listening needs an internet connection and may use mobile data.
```

**Keywords**

```text keywords
internet,webradio,stations,music,stream,buffer,timeshift,rewind,live,tuner,history,song
```

### Both languages

**Support URL**

```text
https://rummeyer.github.io/SmartRadioPlayer/
```

**Marketing URL**

```text
https://rummeyer.github.io/SmartRadioPlayer/
```

**Copyright** (Apple adds the © itself)

```text
2026 Rummeyer Consulting GmbH
```

### Build

**Build → Add Build → 150 (1.3.1)**. If Apple asks about encryption: the app only uses the standard encryption built into iOS (HTTPS). The build already declares this, so the question normally does not appear.

## Step 10: App Review Information

- **Sign-in required**: off
- **Contact**: your name, email and phone number with country code (`+49 …`). Only Apple sees them.

**Notes**

```text notes
WHAT THE APP DOES
Smart Radio Player plays public internet radio stations that the user adds, either from the open directory radio-browser.info or by entering a stream address. It ships with no stations. The stream is buffered in memory (time shift), so the user can pause, go back, and skip talk and commercials that are already in the buffer.

NO RECORDING OR DOWNLOADING
The buffer is limited to 2 hours in total, is never written to a file, and is gone when the app closes. Changing the station discards it too, unless the user turns on Buffer Multiple Stations (up to four stations then share the 2 hours). No audio can be saved, converted, exported or shared. The stream is played directly from the station's own public server. We do not host, re-stream or sell any content. The one-time price is for the player software; access to the stations is not sold. There are no ads, in-app purchases, subscriptions or accounts.

HOW TO TEST
1. Open Add (iPad: Add Station), search for any station, for example "jazz", and tap the plus button.
2. Open Stations (iPad: Home) and tap the station. Playback starts once two minutes are buffered (Settings > Playback > Buffer on Launch: 1 to 30 minutes). Until then you hear a short music loop, so the user knows the app is working.
3. Sections without music are red in the buffer bar of the full player (iPad: also in the bar at the bottom). The app skips them. The megaphone button changes this: Skip, Mute or Play.
4. Cover, song time and thumbs appear once Shazam has recognized the song.

NEW IN 1.3
Favorite songs, several stations buffering at once, crossfade, more stream formats (HLS, Ogg, FLAC), and export and import of the station list (names and addresses only, no audio).

BACKGROUND AUDIO
The audio background mode keeps the radio playing when the screen is locked or another app is open. If the app has to refill its buffer before playback can start or continue, it plays the music loop until then (Settings > Playback > Tone When Buffering: Sound, Beep or Off; with Off, this short wait is silent). Playback then continues by itself. When the user pauses in the background, the app stops loading the stream after about 30 seconds.

NOTIFICATIONS (OPTIONAL)
Off by default. If turned on in Settings > Music > Send Notification, a local notification tells the user that one of their favorite songs is coming up. No push server, no marketing.

SHAZAM
Songs are identified with ShazamKit from the buffered stream. The microphone is not used.

APPLE MUSIC (OPTIONAL)
In History, open the "..." menu at the top right and choose Add to Playlist. Only then does the app ask for access to Apple Music. It adds recognized songs to a playlist in the user's library as catalog entries, not as audio from the radio. This needs an Apple Music subscription with library syncing.

WHY NSAllowsArbitraryLoads IS SET
The user can add any station, so server addresses are not known in advance, and many stations offer plain HTTP only. The app tries HTTPS first and falls back to HTTP only if that fails. NSAllowsArbitraryLoadsForMedia is not sufficient, because the app receives the stream with URLSession, not AVFoundation. No personal data is sent over these connections. Station search, Shazam and iCloud use HTTPS.
```

## Step 11: Release and submit

1. **App Store Version Release** → *Manually release this version*. After approval you choose the moment yourself.
2. **Save**, then **Add for Review** at the top right. If something is missing, it is listed in red. If the price is refused, the Paid Apps Agreement is not active yet (step 2).
3. Open **Draft Submissions** at the bottom right and click **Submit for Review**. Only now does it go to Apple.

*What's New* does not exist for a first version. *Accessibility* and *app previews* are optional; leave them empty.

## Step 12: If App Review has questions

Answer in **App Review** in the sidebar; often no new build is needed. Use these only if they are true for you.

**About rights to the stations (5.2.2 / 5.2.3)**

```text
Smart Radio Player does not provide, host or re-stream any content and ships without stations. The user chooses publicly available internet radio streams, which are played directly from the broadcaster's own server, as in a web browser or any other internet radio app. Station search uses radio-browser.info, an open community directory with a public API. The app cannot save, convert, download, export or share audio: the stream is only held in memory for time-shifted listening and is discarded when the app closes. The one-time price pays for the player software, not for access to any station. If a broadcaster objects to being playable in the app, we will exclude its stream.
```

**About skipping ads**

```text
Skipping works like fast-forwarding in any time-shift player: it moves the playback position within audio that is already buffered on the device. The app does not modify, block or replace the broadcaster's stream, and it does not insert ads of its own. The user can turn skipping off in Settings (Play, Mute, Skip).
```

## Step 13: Going live

1. When the status is *Pending Developer Release*, click **Release This Version**. It can take up to a day until it shows everywhere.
2. Tell Claude the App Store link. The website still says "Not in the App Store yet" and "Free, no account, no ads", and the README "There is no App Store version". The Mac app stays free, so the website has to tell the two apart.

**Good to know**
- You can change the price at any time, without a new version. Whoever has bought the app keeps it.
- TestFlight stays free for your testers, and a build there runs for 90 days.
- The source code is public under the PolyForm Strict license since December 17, 2026: others may read it and use it privately, but not change it, pass it on or sell it. Versions published before that were under MIT and stay so for anyone who has a copy.
- Apple pays out monthly, and only above a minimum amount, which depends on country and currency.

Later versions need a new build, the version number and a *What's New* text. Everything else stays filled in.
