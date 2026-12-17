# App Store release, step by step

For **Smart Radio Player on iPhone and iPad**, version 1.2.23 (32). Checked against Apple's help pages on December 17, 2026.

Every grey box is one field: copy it as it is. Menu names are those of the English App Store Connect; small differences are possible.

You need the role *Account Holder* or *Admin* in the team of Rummeyer Consulting GmbH.

## Before you start: three decisions

1. **Rights to the stations.** Apple asks whether you have the rights to the third-party content your app shows (step 4). The app ships without stations and only plays public streams the user picks, as other radio apps do. Whether that is enough in the countries you choose is for you to decide, if in doubt with a lawyer. It is also the likeliest reason for questions from App Review, together with skipping the ads (guidelines 5.2.2 and 5.2.3). The review notes in step 10 address both openly.
2. **Your contact details become public.** A GmbH offering an app in the EU will normally be a *trader*. Apple then shows address, phone number and email on the product page (step 2). Pick a phone number you are happy to publish.
3. **Countries.** Suggestion: all except *China mainland*, where many apps need a local filing number (ICP). Starting with Germany, Austria and Switzerland only is also fine; you can add countries at any time.

## Step 1: Test the build

Install build 32 from TestFlight on a real iPhone, and an iPad if you have one. Check: add a station, play, lock the screen, drag within a song, AirPods or car, a phone call, flight mode and back.

## Step 2: Agreements and EU status

[App Store Connect](https://appstoreconnect.apple.com) → **Business**

1. **Agreements**: the *Free Apps* agreement must be *Active*. The one for paid apps is not needed.
2. Scroll to **Compliance → Digital Services Act**. If it is not complete: **Complete Compliance Requirements** → *This is a trader account*.
3. Enter address, phone number and email, confirm both codes and upload a document with the company's name and address, such as a current extract from the commercial register.

Do this first: Apple checks the document, and without it the app cannot appear in the EU.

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

**Digital Goods and Services**, if the section appears: *Can customers consume digital goods and services in this app?* → **No**. The app sells and unlocks nothing. Read the question before you save: the answer for the EU is locked for 12 months.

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

| Field | Choose |
|---|---|
| Price | 0.00 (free) |
| Tax category | leave as it is |
| Availability | see decision 3 |
| iPhone and iPad apps on Mac (Apple silicon) | **off**: there is a separate Mac app with the same bundle ID, and the two would get in each other's way |
| Apple Vision Pro | **off**: never tested there |

## Step 9: The version page

Click the iOS version in the sidebar and set **Version** to

```text
1.2.23
```

### Screenshots

Drag all four pictures of a folder in at once; they are already in the right order.

| Language | iPhone, large display (6.9″) | iPad 13″ |
|---|---|---|
| German | `appstore/screenshots/de/iphone-large` | `appstore/screenshots/de/ipad` |
| English | `appstore/screenshots/en/iphone-large` | `appstore/screenshots/en/ipad` |

The pictures directly in `de` and `en` are for the medium display (6.3″). They are optional; Apple otherwise scales the large ones down. Pictures for iPhone Duo are optional until April 2027.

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
• Nach rund 30 Sekunden geht es los
• Je mehr Vorlauf du hast, desto mehr lässt sich überspringen. Auch in einer Pause wächst er weiter, solange die App geöffnet ist

KEINE MUSIK? DU ENTSCHEIDEST
• Überspringen, stumm schalten oder alles hören
• Erkannt wird anhand der Titel, die der Sender schickt, und am Klang, direkt auf deinem Gerät
• Wie gut das klappt, hängt vom Sender ab

JEDER SONG MIT COVER
• Shazam erkennt die Songs aus dem Radiostrom, nicht über das Mikrofon
• Laufzeit des Songs mit Regler: ziehen und an eine andere Stelle springen
• Verlauf mit allem, was du gehört hast, und den Songs, die schon gepuffert sind
• Songs in Apple Music oder Shazam öffnen

DEINE SENDER
• Suche im freien Verzeichnis radio-browser.info
• Eigene Stream-Adressen (MP3 und AAC)
• Ordner und Favoriten, über iCloud auf iPhone, iPad und Mac abgeglichen

ÜBERALL DABEI
• Steuerung über Sperrbildschirm, Kontrollzentrum und AirPods
• AirPlay und Wiedergabe im Hintergrund
• Auf dem iPad mit großer Oberfläche, im Vollbild oder im Fenster

PRIVAT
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
• It starts after about 30 seconds
• The more head start you have, the more can be skipped. It keeps growing while you pause, as long as the app is open

NO MUSIC? YOU DECIDE
• Skip it, mute it or hear everything
• Detection uses the titles the station sends and the sound itself, right on your device
• How well it works depends on the station

EVERY SONG WITH ITS COVER
• Shazam recognizes songs from the radio stream, not through the microphone
• Song time with a slider: drag to jump to another part
• A history of everything you heard, and the songs already buffered ahead
• Open songs in Apple Music or Shazam

YOUR STATIONS
• Search the open directory radio-browser.info
• Add your own stream addresses (MP3 and AAC)
• Folders and favorites, synced through iCloud on iPhone, iPad and Mac

WHEREVER YOU LISTEN
• Controls on the Lock Screen, in Control Center and on AirPods
• AirPlay and background playback
• A large layout on iPad, full screen or in a window

PRIVATE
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

**Build → Add Build → 32 (1.2.23)**. If Apple asks about encryption: the app only uses the standard encryption built into iOS (HTTPS). The build already declares this, so the question normally does not appear.

## Step 10: App Review Information

- **Sign-in required**: off
- **Contact**: your name, email and phone number with country code (`+49 …`). Only Apple sees them.

**Notes**

```text notes
WHAT THE APP DOES
Smart Radio Player plays public internet radio stations that the user adds, either from the open directory radio-browser.info or by entering a stream address. It ships with no stations. The stream is buffered in memory (time shift), so the user can pause, go back, and skip talk and commercials that are already in the buffer.

NO RECORDING OR DOWNLOADING
The buffer is limited to 2 hours, is never written to a file, and is gone when the app closes or the station changes. Nothing can be saved, converted, exported or shared. The stream is played directly from the station's own public server. We do not host, re-stream or sell any content. The app is free and has no ads, purchases or accounts.

HOW TO TEST
1. Open Add (iPad: Add Station), search for any station, for example "jazz", and tap the plus button.
2. Open Stations (iPad: Home) and tap the station. Playback starts after about 30 seconds of music are buffered; the play button is greyed out until then.
3. Sections without music appear red in the buffer bar of the full player (iPad: also in the bar at the bottom). The app skips them when playback reaches them. This can be changed in Settings (Off, Mute, Skip).
4. The song time with its slider appears once Shazam has recognized the song.

WHY NSAllowsArbitraryLoads IS SET
The user can add any internet radio station, so server addresses are not known in advance and cannot be listed as exception domains. Many stations offer their stream over plain HTTP only. The app always tries HTTPS first and falls back to HTTP only if the station does not answer over HTTPS. NSAllowsArbitraryLoadsForMedia is not sufficient, because the app receives the stream with URLSession to buffer it, not with AVFoundation. No personal data is sent over these connections. The station search, Shazam and iCloud use HTTPS.

BACKGROUND AUDIO
The audio background mode keeps the radio playing when the screen is locked or another app is open. When paused in the background, the app stops loading the stream after about 20 seconds.

SHAZAM
Songs are identified with ShazamKit from the buffered stream. The microphone is not used.
```

## Step 11: Release and submit

1. **App Store Version Release** → *Manually release this version*. After approval you choose the moment yourself.
2. **Save**, then **Add for Review** at the top right. If something is missing, it is listed in red.
3. Open **Draft Submissions** at the bottom right and click **Submit for Review**. Only now does it go to Apple.

*What's New* does not exist for a first version. *Accessibility* and *app previews* are optional; leave them empty.

## Step 12: If App Review has questions

Answer in **App Review** in the sidebar; often no new build is needed. Use these only if they are true for you.

**About rights to the stations (5.2.2 / 5.2.3)**

```text
Smart Radio Player does not provide, host or re-stream any content and ships without stations. The user chooses publicly available internet radio streams, which are played directly from the broadcaster's own server, as in a web browser or any other internet radio app. Station search uses radio-browser.info, an open community directory with a public API. The app cannot save, convert, download, export or share audio: the stream is only held in memory for time-shifted listening and is discarded when the app closes or the station changes. If a broadcaster objects to being playable in the app, we will exclude its stream.
```

**About skipping ads**

```text
Skipping works like fast-forwarding in any time-shift player: it moves the playback position within audio that is already buffered on the device. The app does not modify, block or replace the broadcaster's stream, and it does not insert ads of its own. The user can turn skipping off in Settings (Off, Mute, Skip).
```

## Step 13: Going live

1. When the status is *Pending Developer Release*, click **Release This Version**. It can take up to a day until it shows everywhere.
2. Tell Claude the App Store link. The website still says "Not in the App Store yet" and the README "There is no App Store version"; both then need the link.

Later versions need a new build, the version number and a *What's New* text. Everything else stays filled in.
