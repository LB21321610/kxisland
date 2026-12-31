//
//  TabButton.swift
//  boringNotch
//
//  Created by Hugo Persson on 2024-08-24.
//

import SwiftUI

struct TabButton: View {
    let label: String
    let tab: NotchTab
    let selected: Bool
    let onClick: () -> Void
    
    var body: some View {
        Button(action: onClick) {
            tab.icon(size: 13) // kxisland: was a symbol name; Claude has its own mark
                // kxisland: was .padding(.horizontal, 15). Five tabs overflowed under the
                // camera; buttons now shrink to share the width left of it.
                .frame(minWidth: 28, idealWidth: 46, maxWidth: 46)
                .contentShape(Capsule())
        }
        .buttonStyle(PlainButtonStyle())
    }
}

#Preview {
    TabButton(label: "Home", tab: .shelf, selected: true) {
        print("Tapped")
    }
}
