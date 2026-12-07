import SingCore
import SwiftUI

struct ContentView: View {
    @ObservedObject var coach: Coach
    /// Stops the clock, for checking how the screen looks.
    var frozenTime: Double?
    @State private var showsTiming = false
    @State private var showsWords = false
    /// The note the singer clicked, to show its name.
    @State private var named: Int?
    /// Where the music was when the singer started dragging it.
    @State private var dragStart: Double?

    var body: some View {
        VStack(spacing: 0) {
            banner
            SessionBar(coach: coach)
            TimelineView(.animation(minimumInterval: coach.state == .playing ? nil : 1 / 30)) { timeline in
                let now = frozenTime ?? CACurrentMediaTime() + timeline.date.timeIntervalSinceNow
                VStack(spacing: 0) {
                    status(now)
                    staff(now)
                }
            }
            if coach.state == .stopped {
                HStack(spacing: 12) {
                    Text("Place in song")
                    Slider(value: $coach.lookBackBeat, in: 0...coach.score.length)
                    Button("Start over", systemImage: "backward.end.fill") { coach.startOver() }.disabled(!isPartway)
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 12)
            }
            Divider()
            controls
        }
        .frame(minWidth: 1080, minHeight: 590)
        .background(Color(nsColor: .textBackgroundColor))
        .onChange(of: coach.songIndex) { named = nil }
        .onChange(of: coach.isPractising) { named = nil }
        .sheet(isPresented: $showsWords) { WordsView(coach: coach, text: coach.wholeSong.words) }
        .task { if frozenTime == nil { await coach.begin() } }
        .alert("Do-Re-Mi", isPresented: Binding { coach.message != nil } set: { if !$0 { coach.message = nil } }) {
        } message: { Text(coach.message ?? "") }
    }

    // MARK: Messages

    @ViewBuilder private var banner: some View {
        if coach.microphoneIsBlocked {
            notice("mic.slash.fill", "The app isn't allowed to use the microphone yet.") {
                Button("Open Settings") { coach.openMicrophoneSettings() }
            }
        } else if let problem = coach.microphoneProblem {
            notice("mic.slash.fill", problem) {}
        } else if coach.output == .speakers, coach.pianoIsOn {
            notice("headphones", "Plug in headphones. Without them, the mic hears the piano as well as you.") {
                Button("Turn piano off") { coach.pianoIsOn = false }
            }
        } else if coach.output == .speakers, coach.hearsMyself {
            notice("headphones", "Plug in headphones to hear yourself. Through speakers, your voice would squeal.") {}
        } else if coach.output == .bluetooth, coach.hearsMyself {
            notice("headphones", "Wireless headphones play your voice back late. Use wired ones to hear yourself.") {}
        } else if coach.output == .bluetooth {
            notice("headphones", "Wireless headphones add a delay. Wired ones work better, or adjust Timing below.") {}
        }
    }

    private func notice(_ icon: String, _ text: String, @ViewBuilder button: () -> some View) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
            Text(text)
            Spacer()
            button()
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
        .background(.orange.opacity(0.2))
    }

    private func status(_ now: Double) -> some View {
        let heard = coach.listener.latest
        let (text, colour) = hint(now)
        return HStack {
            Text(text).font(.system(size: 28, weight: .bold, design: .rounded)).foregroundStyle(colour)
            Spacer()
            Toggle("Hear myself", isOn: $coach.hearsMyself)
            Slider(value: $coach.myVolume, in: 0...48) { Text("My volume") } minimumValueLabel: {
                Image(systemName: "speaker.fill")
            } maximumValueLabel: {
                Image(systemName: "speaker.wave.3.fill")
            }
            .labelsHidden()
            .frame(width: 150)
            .disabled(!coach.hearsMyself)
            .help("How loud your voice is in your headphones")
            .padding(.trailing, 14)
            Image(systemName: "mic.fill").foregroundStyle(.secondary)
            Capsule().fill(.quaternary).frame(width: 110, height: 8).overlay(alignment: .leading) {
                Capsule().fill(.green).frame(width: 110 * min(max((heard.level + 65) / 55, 0), 1))
            }
            .accessibilityLabel("Microphone level")
        }
        .frame(height: 40)
        .padding(.horizontal, 20)
        .padding(.top, 10)
    }

    private func hint(_ now: Double) -> (String, Color) {
        switch coach.state {
        case .preparing: return ("Get ready…", .secondary)
        case .playing:
            guard let performance = coach.performance else { return ("", .primary) }
            let beat = performance.clock.beat(at: now)
            if beat < performance.clock.from {
                let count = Int((beat - performance.clock.from + performance.clock.countIn).rounded(.down)) + 1
                return (count < 1 ? "Get ready…" : "Get ready… \(count)", .accentColor)
            }
            guard !coach.lineIsHidden else { return ("Line hidden", .secondary) }
            guard let last = performance.latest, last.position != nil, abs(last.beat - beat) < 0.5 else { return ("", .primary) }
            switch last.verdict {
            case .onNote: return ("On the note", .green)
            case .tooLow: return ("↑ Sing higher", .red)
            case .tooHigh: return ("↓ Sing lower", .red)
            case .notJudged: return ("", .primary)
            }
        case .stopped:
            if let midi = voice(now) {
                let names = ["do", "do♯", "re", "re♯", "mi", "fa", "fa♯", "so", "so♯", "la", "ti♭", "ti"]
                return ("You're singing: \(names[((Int(midi.rounded()) % 12) + 12) % 12])", .blue)
            }
            return (coach.performance == nil ? "Sing something, or press Play" : "", .secondary)
        }
    }

    /// The note being sung at this moment.
    private func voice(_ now: Double) -> Double? {
        let heard = coach.listener.latest
        return now - heard.time < 0.25 ? heard.midi : nil
    }

    // MARK: Sheet music

    private func staff(_ now: Double) -> some View {
        let isPlaying = coach.state == .playing, hidden = isPlaying && coach.lineIsHidden
        let beat = isPlaying ? coach.performance?.clock.beat(at: now) ?? 0 : coach.lookBackBeat
        let points = hidden ? [] : coach.performance?.points ?? []
        var live: Double?
        if isPlaying, !hidden, let last = coach.performance?.latest, let position = last.position, abs(last.beat - beat) < 0.5 {
            live = position
        } else if !isPlaying, coach.performance == nil, let midi = voice(now), let first = coach.score.notes.first(where: { $0.end > beat }) {
            // Before the song starts, show the voice in whichever octave is nearest the next note.
            let moved = midi + 12 * ((Double(first.midi) - midi) / 12).rounded()
            live = Staff.position(midi: moved, target: first, fifths: coach.score.fifths)
        }
        let missed = hidden ? [:] : coach.performance?.misses(before: isPlaying ? beat : .infinity) ?? [:]
        let hit = hidden ? [] : coach.performance?.hitNotes(before: isPlaying ? beat : .infinity) ?? []
        return GeometryReader { area in
            StaffView(score: coach.score, beat: beat, points: points, missed: missed, hit: hit, live: live, speed: coach.speed, named: named)
                .contentShape(.rect)
                .onTapGesture { place in
                    let clicked = StaffView.note(at: place, score: coach.score, beat: beat, in: area.size)
                    named = clicked == named ? nil : clicked
                }
                .gesture(DragGesture(minimumDistance: 3).onChanged { drag in
                    guard coach.state == .stopped else { return }
                    let start = dragStart ?? coach.lookBackBeat
                    dragStart = start
                    let moved = drag.translation.width / StaffView.beatWidth(coach.score, in: area.size)
                    coach.lookBackBeat = min(max(start - moved, 0), coach.score.length)
                }.onEnded { _ in dragStart = nil })
        }
    }

    /// Some way into the song, rather than at the start.
    private var isPartway: Bool { coach.score.startingPoint(near: coach.lookBackBeat) > 0 }

    // MARK: Controls

    private var controls: some View {
        HStack(spacing: 18) {
            Button { coach.playOrStop() } label: {
                Label(coach.state != .stopped ? "Stop" : isPartway ? "Play from here" : coach.isPractising ? "Play part" : "Play song", systemImage: coach.state == .stopped ? "play.fill" : "stop.fill")
                    .frame(width: 122)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .keyboardShortcut(.space, modifiers: [])

            Picker("Song", selection: $coach.songIndex) {
                ForEach(coach.songs.indices, id: \.self) { Text(coach.songs[$0].title).tag($0) }
            }
            .labelsHidden()
            .frame(width: 200)
            Button("Open song…") { coach.openSong() }
            Button("Words…") { coach.stop(); showsWords = true }

            Spacer()
            HStack(spacing: 6) {
                Text("Speed \(Int((coach.speed * 100).rounded()))%").monospacedDigit().fixedSize()
                Slider(value: $coach.speed, in: 0.4...1, step: 0.1).labelsHidden().frame(width: 110)
            }
            Toggle("Piano", isOn: $coach.pianoIsOn)
            Toggle("Hide my line", isOn: $coach.lineIsHidden)
            Button("Timing") { showsTiming = true }.popover(isPresented: $showsTiming) { timing }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
        .fixedSize(horizontal: false, vertical: true)
    }

    private var timing: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Line up your voice with the music").font(.headline)
            Text("If your line changes notes too late, move this right. If it changes too early, move it left. It takes effect the next time you press Play.")
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Slider(value: $coach.extraDelay, in: -200...400, step: 10)
                Text("\(Int(coach.extraDelay)) ms").monospacedDigit().frame(width: 60, alignment: .trailing)
            }
            Button("Reset") { coach.extraDelay = 0 }
        }
        .padding()
        .frame(width: 340)
    }
}
