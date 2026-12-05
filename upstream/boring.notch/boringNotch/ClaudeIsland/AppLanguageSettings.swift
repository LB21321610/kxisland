//
//  AppLanguageSettings.swift
//  boringNotch
//
//  kxisland: the Language section at the top of Settings > General.
//

import SwiftUI

struct AppLanguageSection: View {
    @State private var selection = AppLanguage.current

    var body: some View {
        Section {
            Picker(selection: $selection) {
                ForEach(AppLanguage.allCases) { language in
                    Text(verbatim: language.nativeName).tag(language)
                }
            } label: {
                Label("Interface language", systemImage: "globe")
            }
            .pickerStyle(.segmented)
            .onChange(of: selection) { _, language in
                AppLanguage.switchTo(language)
            }
        } header: {
            Text("Language")
        } footer: {
            Text("Boring Notch restarts to switch language, then reopens Settings.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}
