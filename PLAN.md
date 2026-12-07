# Singing coach: project plan

*6 December 2026. A personal, non-commercial Mac app.*

You open the app and sing. A few seconds later it tells you the one thing to work on next, plays back the moment it happened, and gives you an exercise for it. It works with exercises and with songs you own.

**The first version is much smaller:** one song, "Do-Re-Mi" from *The Sound of Music*, as karaoke with sheet music. A live line shows where your note actually is, so you can fix it as you sing.

## Main decisions

| Question | Decision | Why |
|---|---|---|
| What is it? | A native Mac app, built with Swift in Xcode | It can play your voice into your headphones with a little reverb, fast enough to feel natural. That makes practice enjoyable, and browser apps usually add too much delay. |
| What analyses your voice? | The app itself in the first version, then a Python helper from step 2 | The best voice-research tools are in Python, and your Mac mini (M4 Pro, 48 GB) has the power to run them. |
| Local or cloud AI? | Measure locally, explain in the cloud | Your recordings stay on the Mac. Claude receives only the measurements and writes the coaching. |
| What comes first? | One song with live feedback on the sheet music, before any AI coaching | It tests the main idea quickly. It also tests live pitch detection, which has to be right before any coaching can be. |

**Why AI doesn't do the listening.** In a [2026 benchmark](https://arxiv.org/abs/2605.26176), Gemini 3.1 Pro named a single note correctly 15% of the time. Ordinary signal processing got 96%. The best AI model tested reached 92%, but that only means naming the right note, on steady instrument sounds rather than singing. Singing feedback needs errors measured in cents (hundredths of a semitone).

**What I assumed.** You mostly sing pop, you're teaching yourself, and you want both exercises and real songs. If you sing classical or choral music, only the exercises and the pitch tolerances change.

**What I ruled out.** An iPhone app first (small screen, and it can't run the Python tools), a browser app (weaker control over sound), and an all-Python desktop app (simpler to build, clumsier to use). Most of the Swift code can be reused for an iPhone version later.

## First version: one song, live

1. The music for "Do-Re-Mi" plays.
2. The sheet music and the words move along with it, like karaoke.
3. You sing the notes.
4. The mic picks up your voice live.
5. A line on the sheet music shows where your note actually is, so you can see it and fix it as you sing.

If you're too low, the line sits below the note. If you're too high, it sits above. It's red when you're off and green when you're on. The music keeps playing if you miss a note.

You also learn to read music along the way. Each note shows its name (do, re, mi), and after enough repetitions you start to recognise where "do" sits.

| Part | In the first version |
|---|---|
| Song | "Do-Re-Mi" only, imported from a file |
| Music | A simple piano sound played from the sheet music, through headphones. The app warns you if headphones aren't plugged in. |
| Speed | Start slow, then speed up. At full speed the short notes last about a quarter of a second, which is too quick to fix while you sing. |
| Note names | Real notes: do is always C, re is D, mi is E, and so on. The song also uses three extra notes: fa♯ (F♯), so♯ (G♯) and ti♭ (B♭). |
| Key | C, the same as the published sheet music, so the song's "do" really is C |
| "On the note" | Within 50 cents (half a semitone), which already allows for normal vibrato. Singing an octave lower or higher also counts. |
| Delay slider | Lines your voice up with the music |
| Hide the line | A switch, so you can test yourself without it |

**Not in this version:** other keys, AI coaching, scores, history, other songs, vocal removal, reading lessons, games and an iPhone app.

### How the live line has to work

I tested these points on the MacBook Air on 6 December 2026, with a simulated voice rather than a real one.

- **Measure from the written note.** F and F♯ share one spot on the staff. If the line simply followed pitch, a correct F♯ would sit above its note and a wrong F would sit right on it. So when a note has a sharp or flat, let its spot on the staff stand for that sharp or flat.
- **Take the sound in small chunks.** The app reads the microphone through Core Audio directly, not `installTap`. However small a chunk I asked for, `installTap` never sent less than a tenth of a second of sound at a time.
- **Don't smooth the line.** Fully averaging out vibrato puts it more than a tenth of a second further behind. If the colour flickers, smooth only the colour, over 60 ms at most.
- **Allow for sound delay.** Shift your voice to match the music, using the delays macOS reports plus the slider. Don't judge the first tenth of a second of each note. Otherwise good singing shows red whenever the note changes.

Done this way, the line should run about a tenth of a second behind you. Done the usual way, it would be two or three times that.

### Where the sheet music comes from

Sheet music and songs are protected by copyright. Buying a copy, often for around $10, lets you use it under the seller's terms. It doesn't make the song yours to share.

- **Expect to buy a PDF.** Musicnotes sells ["Do-Re-Mi" in C](https://www.musicnotes.com/sheetmusic/the-sound-of-music/do-re-mi/MN0181910) for about $7 to $8 with the PDF. Check that the edition has all the words, and read the terms before paying.
- **Type it in once.** The app needs MusicXML, which holds both the notes and the words, and I didn't find one for sale. Enter the tune and words in [MuseScore](https://musescore.org), which is free, and export it as MusicXML. Include the harmonies if you want the piano to play them. The app follows repeat signs and first and second endings, but not D.S. or Coda jumps.
- **Keep it out of this repo.** The repo is public, so the song stays in `songs/`, which Git ignores. Git also ignores the usual sheet music files if they're saved somewhere else by mistake.
- **Test with a plain do-re-mi scale.** It's free to share, so it's built into the app, along with one held note and the tune of "Twinkle Twinkle" in do-re-mi.

### Later: pick any song

You choose a song, and the app makes the instrumental and shows the sheet music. The instrumental can come from a recording you own (step 5). The sheet music is harder. It has to be bought one song at a time, or worked out from the recording and corrected by hand.

## What using it should feel like

- **Quick to start.** The app opens on today's 10 to 15 minute session. The space bar starts and stops a take, so a cheap presentation clicker works when you're standing back from the desk.
- **Good to sing into.** You hear yourself with a touch of reverb, not a dry, muffled voice.
- **One thing at a time.** Each report has one headline, one exercise and a replay button that jumps to the exact moment.
- **Your songs.** Drop in an audio file, then loop the hard phrase, slow it down, change the key, or fade the original singer out.
- **Progress you can hear.** Play your first week next to this week, and watch your range grow.

## What runs where

| Job | Runs on | Tool |
|---|---|---|
| Recording, playback, reverb | Mac app | AVAudioEngine |
| Live pitch line | Mac app | McLeod pitch method, a small piece of Swift |
| Moving sheet music and words | Mac app | Reads MusicXML or MIDI, draws the staff in SwiftUI |
| Accurate pitch after each take | Python helper | [SwiftF0](https://arxiv.org/abs/2508.18440) finds the note, Praat refines it |
| Vibrato, breath, tone | Python helper | Praat, through Parselmouth |
| Choosing what to work on | Python helper | Plain rules, so the same take always gives the same answer |
| Splitting a song into vocals and backing | Python helper | [Mel-Band RoFormer](https://huggingface.co/KimberleyJSN/melbandroformer), through `audio-separator` |
| Song tempo, beats, key and sections | Mac app | Apple's [Music Understanding](https://developer.apple.com/documentation/musicunderstanding) |
| Lyric timing | Python helper | Qwen3 forced aligner, through [`mlx-audio`](https://github.com/Blaizzy/mlx-audio) |
| Explaining results, planning practice | **Cloud** | Claude Opus 5.5 |
| Offline coaching | Mac app | Apple's on-device model |

I tested Music Understanding on this Mac with a generated 40-second clip. It got the tempo, bar count and key right.

```mermaid
flowchart LR
    You([You sing]) --> App[Mac app<br/>record, live pitch, reverb]
    Song([Song file]) --> Prep[Song prep<br/>vocals, melody, lyrics]
    App --> Engine[Python helper<br/>measure the take]
    Prep --> Engine
    Engine --> Rules[Rules<br/>pick what matters]
    Rules -- numbers only --> Claude[Claude<br/>explain and plan]
    Claude --> Report([One focus, one exercise])
    Rules -- offline --> Local[On-device model]
    Local --> Report
```

The app and the helper exchange JSON over standard input and output, so there is no server to run.

```
App/         Mac app (SwiftUI)
engine/      Python: measure a take
songprep/    Python: split vocals, find melody, time lyrics
bench/       Test tones and accuracy results
exercises/   One JSON file per exercise
```

Give `songprep/` its own Python environment, so its heavy packages can't break daily practice.

## Changes to the metrics you pasted

The framework is a good base. These seven changes stop it from giving wrong feedback.

1. **Score whole notes, not instants.** A note sung perfectly in tune with normal vibrato (±50 cents) is inside a ±25 cent window only 33% of the time, and inside ±10 cents only 13%. Average out the vibrato and score the centre of the note. Start at ±50 cents, then tighten to ±30 and ±20. Studies disagree on when listeners notice, with [estimates from about 10 cents to over 50](https://pmc.ncbi.nlm.nih.gov/articles/PMC4432667).
2. **Keep the real clock.** Dynamic Time Warping stretches time to make two performances match, which hides timing mistakes. Use it only to pair sung notes with target notes, then read the timing from the original recording.
3. **Time the vowel, not the consonant.** The beat people hear in a syllable is [mostly thought to sit near the start of the vowel](https://www.cambridge.org/core/product/B2C7ECDB04F16EE327A38445D2C8EFF7/core-reader). Use simple syllables like "la" in exercises. In songs, compare with the original singer on the same word.
4. **Separate steadiness from jitter.** Jitter is variation between single vocal-fold cycles, and a pitch curve can't show it. Track slow pitch drift in normal singing. Save jitter, shimmer and HNR for a weekly "ah" test.
5. **Compare tone only with yourself.** Brightness and breathiness readings shift with the note, vowel, loudness and microphone. Different recording setups [give different values that still rise and fall together](https://doi.org/10.1044/2024_JSLHR-23-00759), so keep the same setup and compare like with like. Brightness also isn't a test for a nasal sound.
6. **Skip formants on high notes.** Formant tracking [gets worse as pitch rises](https://sites.arizona.edu/sapl/files/2023/10/Alku-Vainio-Laukkanen-Story-2013_0.pdf). Around G4, the note itself is about as high as the first resonance of "ee", so that resonance can't be measured. The app can't reliably judge vowel changes up there, so it shouldn't try.
7. **Hide the pitch line for the take that counts.** Evidence on live pitch displays is mixed. In [one study](https://www.frontiersin.org/journals/psychology/articles/10.3389/fpsyg.2021.684693/full), only the group that saw its pitch live kept its gains. Another, described in the same paper, found no significant difference after 10 weeks. Earlier studies it reviews found that people often sing a melody worse while watching live feedback, but better afterwards. So practise with the line, then test without it. The first version has a switch to hide it.

## What gets measured

| Area | What you see | How it's measured | Shown only when |
|---|---|---|---|
| Pitch | Notes in tune | Centre of each note, vibrato averaged out | Always |
| | Habits, such as flat at phrase ends | Median error for each group of notes | 8+ notes per group, in 2+ takes |
| | Scoops and falls | First and last 150 ms against the note's centre | Note lasts over 300 ms |
| | Steadiness | Drift left after removing vibrato | Note lasts over 1 second |
| Timing | Ahead of or behind the beat | Median distance from the beat | Wired headphones, delay test done |
| | Consistency | Spread of those distances | Same |
| | Note length | Sung length against written length | There is a target melody |
| Vibrato | Speed, width, when it starts | 4 to 8 Hz wave in the pitch curve | Note lasts over 1 second |
| Breath | Phrase length, noisy breaths | Unpitched noise between phrases | Quiet room |
| Loudness | Soft-to-loud range, and whether volume pulls your pitch | Level changes within one take | Steady distance from the mic |
| Tone | Breathy or clear, dark or bright | CPPS and spectral balance from Praat | Same vowel, note and mic position |
| Weekly check-in | Jitter, shimmer and HNR against your own average | Three 5-second "ah"s | Quiet room, same mic position |
| Register | Chest, mix or head voice | A model trained on your voice | After step 6 |
| Diction | Words to make clearer | Your lyrics against what Qwen3-ASR heard | Songs only, as a hint |

The two timing numbers stay separate for a reason. Landing a steady 30 ms behind the beat is a style. Landing anywhere from 60 ms early to 60 ms late is a problem.

## The AI coach

The rules find the problems. Claude explains the most important one and picks an exercise from your library.

```json
{
  "findings": [
    {"id": "phrase_end_fall", "median_cents": -32, "notes": 11, "takes": 4},
    {"id": "late_entries", "median_ms": 45, "spread_ms": 18, "notes": 14, "takes": 3}
  ],
  "tried_before": [{"exercise": "hiss-16-counts", "result": "no change"}]
}
```

```json
{
  "focus": "phrase_end_fall",
  "explanation": "Your last notes sink by about {median_cents} cents as the breath runs out.",
  "exercise": "hold-the-last-note",
  "listen_for": "The final note staying level until you choose to stop."
}
```

- **No invented numbers.** Claude refers to findings by ID and the app fills in the figures.
- **No invented exercises.** It chooses from your list. Start with about 25 standard ones, such as lip trills, sirens, five-note scales and long held notes.
- **It can say "not enough data".** That beats a confident guess.
- **Cost.** About 4 to 7 cents per report with Claude Opus 5.5, or roughly $0.80 to $1.40 for 20 a month. This assumes 8,000 tokens in and 1,500 out at [current prices](https://platform.claude.com/docs/en/about-claude/pricing). Claude Max, Ultra and Team plans include monthly API credits you can claim.
- **Setup.** Use Anthropic's [Swift package for Apple's Foundation Models](https://platform.claude.com/docs/en/cli-sdks-libraries/libraries/apple-foundation-models), which is in beta. For your own use, an API key is the simplest option. Keep it in the Mac's Keychain and set a monthly spend limit.
- **Going fully local.** Apple's on-device model is free and uses the same Swift code, so switching is a small change. It takes much shorter prompts (4,000 to 8,000 tokens), so send it one finding and a few exercises. After 20 reports, compare the two side by side.

## Build order

These are rough estimates, with Claude Code writing most of the code. Expect 8 to 13 weekends to reach the end of step 5. Step 0 is usable by itself, and daily practice starts at step 3.

**Only step 0 is decided.** This is a hobby project, so treat steps 1 to 7 as ideas until step 0 has proved useful.

### 0. "Do-Re-Mi", live (1 to 2 weekends)

**The app now exists** (6 December 2026). Run `App/build.sh` to build it, then open `build/Do-Re-Mi.app`. It has passed its tests with a simulated singer. Next, try it with your own voice, then add the song with **Open song…**. It opens MusicXML and MIDI files. The piano plays everything in the file, harmonies included. A MIDI file's words come from a matching MusicXML file if you've opened one.

It was built from the [first version](#first-version-one-song-live) in this order:

1. **Just the live line.** Show one written note and hold it. If the line feels slow or jumpy, fix that before building anything else.
2. **The plain scale,** with the music, moving notes, speed control, delay slider and headphone warning.
3. **The song,** with its words and the switch to hide the line.

**Done when:**

- The notes and words stay in time with the music.
- Test tones show the right note, and the line reacts within about a tenth of a second.
- If you sing too low or too high on purpose, the line turns red and sits on the correct side of the note.
- An F♯ sung correctly sits on its note, and an F sung in its place doesn't.
- You can sing the whole song, slowed down at first, and use the line to fix your notes as you go.

Then decide whether it helped. Sing the song with the line hidden on your first day, and again after a week of practice. Don't judge by how you sound while watching the line. If you haven't improved, change the display before going further.

### 1. Sound in, sound out (1 to 2 weekends)

This step needs a USB mic or audio interface with its own headphone socket. The MacBook Air's built-in mic adds about 31 ms by itself, which is already over the target below.

Add a device picker, record button and headphone reverb to the app from step 0. Record raw 48 kHz audio with no noise reduction or automatic gain. Replace the delay slider with a test that plays clicks, records them and stores the offset.

**Done when** your voice in the headphones feels immediate (aim for under 15 ms), and ten delay tests in a row agree within 5 ms.

### 2. Pitch you can trust (1 to 2 weekends)

Build the Python helper. Test SwiftF0, CREPE and RMVPE on generated tones with known pitch and vibrato, and on [Vocadito](https://zenodo.org/records/5578807), 40 solo singing clips with pitch marked by musicians.

**Done when** the error on test tones is under 5 cents, and at least 95% of Vocadito readings are within 50 cents. [Published trackers](https://arxiv.org/abs/2509.15140) reach 95 to 97%, and Praat alone about 92%.

### 3. Daily practice (2 to 3 weekends)

Add a range finder, a warm-up, ten exercises, the report and your history. Use call and response: the app plays a phrase, then you sing it back in silence, so nothing leaks into the microphone.

**Done when** you sing flat, scoop and rush on purpose, and the report catches each one.

### 4. AI coach (1 weekend)

Connect Claude and write the exercise library.

**Done when** 20 reports contain no invented numbers and you agree with most of the advice. If you can, ask a singing teacher to check ten of them.

### 5. Songs (2 to 3 weekends)

Add import for any song you own, as a recording, sheet music or both. Add phrase looping, key change and slow-down for recordings. Include a simple editor for fixing melody notes, because harmonies and ad-libs will confuse the melody finder.

**Done when** a song you know well is ready to practise within five minutes, fixes included.

### 6. Tone and technique (open-ended)

Add vibrato, breath and tone reports, and the weekly check-in. Then train the register model on your Mac: a small classifier on top of MERT, a pretrained music model. Start from the [GTSinger](https://arxiv.org/abs/2409.13832) and [VocalSet](https://zenodo.org/records/1193957) recordings, then teach it your voice by singing the same notes in chest, mix and head voice on purpose.

**Done when** it labels at least 9 out of 10 of your own test notes correctly.

### 7. Extras

Pick whatever sounds fun from the next section.

## Other technology I considered

**Worth trying later**

| Idea | Tool | Notes |
|---|---|---|
| Learn to read music | Short lessons and games in the app | Explain one symbol at a time, using the song you're singing. Hide the do-re-mi names bit by bit as you learn them. |
| Hear yourself in tune | Praat or WORLD | Corrects your own take so you can sing along with it. People [copy recordings of themselves better](https://pubmed.ncbi.nlm.nih.gov/24480454/) than recordings of other singers. I didn't find a study of corrected ones, so treat it as an experiment. |
| Voice commands | Apple SpeechAnalyzer | "Again", "slower" and "next" between takes. |
| Posture camera | Apple Vision, with an iPhone as the webcam | Watches jaw opening and shoulders rising as you breathe in. A [review of nine singing apps](https://aitoolsbakery.com/blog/best-ai-vocal-coach-apps/) found none that do this. |
| Your voice singing any song | [RVC](https://github.com/RVC-Project/Retrieval-based-Voice-Conversion-WebUI) or [SoulX-Singer](https://github.com/Soul-AILab/SoulX-Singer) | Fun for choosing songs. Don't practise from it. |
| Generated backing music | [ACE-Step](https://github.com/ace-step/ACE-Step-1.5) | Keep MIDI for exercises, because its pitch and tempo are exact. |
| Second opinion on style | Gemini or Qwen Omni | For mood and expression only, never pitch. It would mean uploading the recording. |
| iPhone version | The same Swift code | For practising away from the desk. |

**Not worth it**

| Idea | Why not |
|---|---|
| Cloud GPUs | Your Mac can handle these models. Rent one only if training gets too slow. |
| Spotify or Apple Music as a song source | Apps [can't get the raw audio](https://developer.apple.com/forums/thread/852190) from Apple Music, and Spotify [bans analysing its content](https://developer.spotify.com/policy/). Use files you own. |
| Training your own language model | A good prompt and your exercise list do the same job. |
| Smartwatch sensors | They measure nothing that helps with technique. |

## Before you start

Two Macs are involved. The Mac mini (M4 Pro, 48 GB) is the one this plan was first written for. The MacBook Air (M2, 24 GB) can run the first version, though splitting songs and training models will be slower on it.

**On the MacBook Air**

- **macOS is ready.** It's on 27.2.1, which is new enough for every step.
- **Xcode is ready.** Version 27.2 is installed and its licence is accepted.
- **The microphone question may come back.** macOS can ask again each time the app is rebuilt.
- **Use the built-in microphone** for the first version, with wired headphones.

**On any Mac**

1. **Install Xcode 27** from the App Store and sign in with your free Apple Account in its settings. macOS then remembers the microphone permission between builds.
2. **Install the Python tools** (not needed until step 2):

   ```bash
   brew install uv ffmpeg
   ```

3. **Check your microphone.** A Mac mini has no built-in mic. macOS lists one input, an unnamed USB device, and I can't tell what it is. The best upgrade is a USB mic or small audio interface with its own headphone socket. Recording and playback then share one clock, and many models let you hear yourself with no delay.
4. **Use wired headphones.** Bluetooth delay is [hard to predict and drifts](https://developer.apple.com/forums/thread/679274), which throws off the live line and the timing scores.

Stop if singing hurts, and see a doctor if you're hoarse for [more than three weeks](https://www.nidcd.nih.gov/health/hoarseness). This app isn't a medical tool.

## What could go wrong

- **The line jumps around.** Consonants, breaths and backing music leaking into the microphone can all confuse it. Show it only when the pitch is clear, and wear headphones. Without them, the piano alone can turn the line green.
- **Headphone delay is too long.** A separate USB mic and headphone socket run on different clocks, which takes extra code to fix. Step 1 finds this out early, and one combined device solves it.
- **The melody finder makes mistakes.** Start with songs that have one clear lead vocal.
- **The coach chases noise.** That's why a habit must show up in at least two takes before it's mentioned.

## Sharing it later

- **Packaging:** put the Python helper inside the app. Signing it so it opens without security warnings needs Apple's $99 a year developer membership.
- **Who can run it:** people with an Apple silicon Mac on macOS 27.
- **Coaching:** leave your Claude key out. Friends can use Apple's on-device model or their own key.
- **Licences:** GTSinger and MERT are non-commercial, which is fine for a free app with credit. Praat is GPL, so publish the source code. Avoid the popular HTDemucs vocal splitter for now, because its author [called the weights research-only](https://github.com/facebookresearch/demucs/issues/327) and hasn't [clarified a newer MIT label](https://huggingface.co/adefossez/HTDemucs/discussions/1).
- **Songs:** never include them.
