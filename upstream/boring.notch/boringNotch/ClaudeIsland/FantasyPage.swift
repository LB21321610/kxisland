//
//  FantasyPage.swift
//  boringNotch
//
//  kxisland: the "Scores | Fantasy" switch at the top left of the Scores tab.
//

import SwiftUI

enum SportsPage: String, CaseIterable {
    case scores, fantasy

    static let key = "kxisland.sports.page"

    var title: LocalizedStringKey { self == .scores ? "Scores" : "Fantasy" }
}

struct SportsPageSwitch: View {
    @AppStorage(SportsPage.key) private var page = SportsPage.scores

    var body: some View {
        HStack(spacing: 8) {
            ForEach(SportsPage.allCases, id: \.self) { item in
                Button { page = item } label: {
                    Text(item.title)
                        .font(.system(size: 10, weight: page == item ? .semibold : .regular))
                        .foregroundStyle(page == item ? Color.white.opacity(0.9) : .gray)
                        .contentShape(Rectangle().inset(by: -4))
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(page == item ? .isSelected : [])
            }
        }
        .fixedSize()
    }
}
