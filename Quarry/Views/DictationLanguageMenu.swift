import SwiftUI

/// Rechtsklick auf das Mikrofon: die Sprache, in der diktiert wird.
///
/// Sie steht nicht in den Einstellungen, weil dort niemand nach ihr sucht.
/// Gesucht wird sie in dem Moment, in dem das Diktat die falschen Wörter
/// schreibt — und dann ist der Knopf, der eben noch zugehört hat, der
/// nächstliegende Ort.
struct DictationLanguageMenu: View {
    private var language: DictationLanguage { DictationLanguage.shared }

    var body: some View {
        Section("Dictation Language") {
            ForEach(language.suggestions, id: \.identifier) { row(for: $0) }
        }
        Menu("All Languages") {
            ForEach(language.supported, id: \.identifier) { row(for: $0) }
        }
        if !language.followsSystem {
            Divider()
            Button("Use System Language (\(DictationLanguage.name(for: language.systemDefault)))") {
                language.useSystemDefault()
            }
        }
    }

    /// Ein `Toggle` und kein Knopf: Der Haken kommt so vom System und steht
    /// dort, wo er in jedem anderen Menü auch steht.
    private func row(for candidate: Locale) -> some View {
        Toggle(
            DictationLanguage.name(for: candidate),
            isOn: Binding(
                get: { language.locale.tag == candidate.tag },
                set: { isOn in if isOn { language.locale = candidate } }))
    }
}
