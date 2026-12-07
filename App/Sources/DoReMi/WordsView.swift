import SingCore
import SwiftUI

/// Where the singer types or pastes the words to a song.
struct WordsView: View {
    @ObservedObject var coach: Coach
    @State var text: String
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Words for \(coach.wholeSong.title)").font(.headline)
            Text("Type or paste the words. Each syllable goes under one note, so put a hyphen where a word is split, as in “gol-den”.")
                .fixedSize(horizontal: false, vertical: true)
            TextEditor(text: $text).font(.system(size: 16)).frame(minHeight: 220).border(.separator)
            HStack {
                Text(count).foregroundStyle(.secondary)
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save") { coach.setWords(text); dismiss() }.buttonStyle(.borderedProminent)
            }
        }
        .padding(20)
        .frame(width: 560)
    }

    private var count: String {
        let have = Score.syllables(text).count, need = coach.wholeSong.syllableCount
        return have == need ? "\(have) syllables for \(need) notes. That fits."
            : "\(have) syllables for \(need) notes. \(have < need ? "\(need - have) to go." : "\(have - need) too many.")"
    }
}
