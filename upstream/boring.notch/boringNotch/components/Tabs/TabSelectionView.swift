//
//  TabSelectionView.swift
//  boringNotch
//
//  Created by Hugo Persson on 2024-08-25.
//

import SwiftUI

struct TabSelectionView: View {
    @ObservedObject var coordinator = BoringViewCoordinator.shared
    @ObservedObject private var model = NotchTabsModel.shared // kxisland: which tabs, in what order
    @Namespace var animation
    var body: some View {
        HStack(spacing: 0) {
            // kxisland: tabs turned off in Settings are left out, not hidden, so the
            // ones after them move up and no gap is left.
            ForEach(model.layout.visible) { tab in
                    TabButton(label: tab.title, icon: tab.symbol, selected: coordinator.currentView == tab.view) {
                        withAnimation(.smooth) {
                            coordinator.currentView = tab.view
                        }
                    }
                    .frame(height: 26)
                    .foregroundStyle(tab.view == coordinator.currentView ? .white : .gray)
                    .background {
                        if tab.view == coordinator.currentView {
                            Capsule()
                                .fill(coordinator.currentView == tab.view ? Color(nsColor: .secondarySystemFill) : Color.clear)
                                .matchedGeometryEffect(id: "capsule", in: animation)
                        } else {
                            Capsule()
                                .fill(coordinator.currentView == tab.view ? Color(nsColor: .secondarySystemFill) : Color.clear)
                                .matchedGeometryEffect(id: "capsule", in: animation)
                                .hidden()
                        }
                    }
            }
        }
        .animation(.smooth, value: model.layout.visible) // kxisland
        .clipShape(Capsule())
        .padding(.trailing, 12) // kxisland: keep the tabs clear of the camera
    }
}

#Preview {
    BoringHeader().environmentObject(BoringViewModel())
}
