import SingCore
import SwiftUI

/// Says what's playing: the whole song, or only the tricky part. Offers the tricky part after a session.
struct SessionBar: View {
    @ObservedObject var coach: Coach
    private static let purple = Color(red: 0.42, green: 0.2, blue: 0.62)

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: coach.isPractising ? "scope" : "music.note.list").font(.title2)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 17, weight: .bold, design: .rounded))
                if let detail { Text(detail).font(.callout).opacity(0.85) }
            }
            .lineLimit(1)
            Spacer()
            if let tricky = coach.tricky {
                if coach.state == .stopped {
                    Button { coach.practise(tricky) } label: { Label(coach.isPractising ? "Redo part" : "Redo this part", systemImage: "arrow.counterclockwise") }
                        .buttonStyle(BigButton(fill: coach.isPractising ? .white : Self.purple, text: coach.isPractising ? Self.purple : .white))
                }
                if coach.isPractising {
                    Button("Back to whole song") { coach.backToWholeSong() }.buttonStyle(BigButton(fill: .white.opacity(0.25), text: .white))
                }
            }
        }
        .frame(height: 40)
        .padding(.horizontal, 20)
        .padding(.vertical, 8)
        .foregroundStyle(coach.isPractising ? .white : .primary)
        .background(coach.isPractising ? AnyShapeStyle(Self.purple) : AnyShapeStyle(.quaternary.opacity(0.5)))
    }

    private var title: String {
        let what = coach.isPractising ? "Tricky part only" : "Whole song"
        guard coach.state == .stopped else { return "Now playing: \(what.lowercased())" }
        guard !coach.isPractising, let tally = coach.songTally, tally.of > 0 else { return what }
        let soFar = tally.of < coach.wholeSong.syllableCount ? " so far" : ""
        return "\(what)\(soFar): you got \(tally.right) of \(tally.of) notes right (\(percent(tally.right, of: tally.of)))"
    }

    /// Only a perfect score says 100%.
    private func percent(_ right: Int, of total: Int) -> String {
        right == total ? "100%" : "\(min(Int((Double(right) / Double(total) * 100).rounded()), 99))%"
    }

    private var detail: String? {
        guard let tricky = coach.tricky else {
            return coach.state == .stopped && coach.hitEveryNote ? "You hit every note. Well done!" : nil
        }
        if coach.isPractising {
            guard coach.state == .stopped, let hit = coach.partNotesHit else { return tricky.name }
            return "\(tricky.name)  You got \(hit) of \(tricky.part.notes) notes right (\(percent(hit, of: tricky.part.notes))). In the whole song, you got \(tricky.part.notes - tricky.part.missed) of them."
        }
        guard coach.state == .stopped else { return nil }
        return "Your trickiest part: \(tricky.name)  You got \(tricky.part.notes - tricky.part.missed) of \(tricky.part.notes) right (\(percent(tricky.part.notes - tricky.part.missed, of: tricky.part.notes)))."
    }
}

private struct BigButton: ButtonStyle {
    let fill: Color, text: Color

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 14, weight: .semibold))
            .fixedSize()
            .foregroundStyle(text)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(fill, in: .capsule)
            .contentShape(.capsule)
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}
