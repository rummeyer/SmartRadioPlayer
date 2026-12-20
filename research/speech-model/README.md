# Speech model

Trains `SpeechNet`, the small network that tells speech, music and vocals apart on the CPU. The app uses it where iOS blocks Apple's sound classifier: in the background and with the screen locked. Apple's classifier on the Mac is the teacher.

1. Record stations as MP3 into one folder, for example with `curl -m 4200 -o swr3.mp3 <stream>`. The recordings are not part of this repository.
2. `swift run -c release SpeechModel label <folder>` writes features and Apple's scores for every recording.
3. `swift run -c release SpeechModel mix <folder> <talk.wav> <music.mp3> …` adds talk over music. Both files need the same sample rate.
4. `swift run -c release SpeechModel train <folder> weights.bin 35 <stations to hold out>`
5. `swift run -c release SpeechModel compare <folder> weights.bin <the same stations>` runs the app's rules with both and lists where they differ. It only uses what the network has not seen: the last fifth of every recording, and the stations held out.
6. `python3 embed.py weights.bin` writes the weights into the app.

The current weights come from up to 70 minutes each of 20 stations (December 20, 2026) and seven mixes of talk and music.
