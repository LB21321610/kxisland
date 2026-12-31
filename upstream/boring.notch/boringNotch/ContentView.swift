//
//  ContentView.swift
//  boringNotchApp
//
//  Created by Harsh Vardhan Goswami  on 02/08/24
//  Modified by Richard Kunkli on 24/08/2024.
//

import AVFoundation
import Combine
import Defaults
import KeyboardShortcuts
import SwiftUI
import SwiftUIIntrospect

@MainActor
struct ContentView: View {
    @EnvironmentObject var vm: BoringViewModel

    @ObservedObject var coordinator = BoringViewCoordinator.shared
    @ObservedObject var musicManager = MusicManager.shared
    @ObservedObject var batteryModel = BatteryStatusViewModel.shared
    @ObservedObject var claudeModel = ClaudeIslandModel.shared
    @ObservedObject var quotaModel = ClaudeQuotaModel.shared
    @ObservedObject var deviceModel = DeviceBatteryModel.shared // kxisland
    @ObservedObject var quotaAlerts = ClaudeQuotaAlertModel.shared // kxisland
    @ObservedObject var weatherAlerts = WeatherAlertModel.shared // kxisland
    @ObservedObject var completionLine = ClaudeCompletionLineModel.shared // kxisland
    @ObservedObject var sportsScore = SportsClosedModel.shared // kxisland
    @ObservedObject var sportsAlerts = SportsAlertModel.shared // kxisland
    @State private var hoverTask: Task<Void, Never>?
    @State private var isHovering: Bool = false
    @State private var anyDropDebounceTask: Task<Void, Never>?

    @State private var gestureProgress: CGFloat = .zero

    @State private var haptics: Bool = false

    @Namespace var albumArtNamespace

    @Default(.useMusicVisualizer) var useMusicVisualizer

    @Default(.showNotHumanFace) var showNotHumanFace
    /// kxisland: the notch buddy is celebrating a finished turn, also in a row that is not its own.
    @State private var buddyCheer: NotchBuddyView.Act?
    @AppStorage(NotchBuddySettings.staysKey) private var buddyStays = true // kxisland

    // Shared interactive spring for movement/resizing to avoid conflicting animations
    private let animationSpring = Animation.interactiveSpring(response: 0.38, dampingFraction: 0.8, blendDuration: 0)

    private let extendedHoverPadding: CGFloat = 30
    private let zeroHeightHoverPadding: CGFloat = 10

    private var topCornerRadius: CGFloat {
       ((vm.notchState == .open) && Defaults[.cornerRadiusScaling])
                ? cornerRadiusInsets.opened.top
                : cornerRadiusInsets.closed.top
    }

    private var currentNotchShape: NotchShape {
        NotchShape(
            topCornerRadius: topCornerRadius,
            bottomCornerRadius: ((vm.notchState == .open) && Defaults[.cornerRadiusScaling])
                ? cornerRadiusInsets.opened.bottom
                : cornerRadiusInsets.closed.bottom
        )
    }

    private var computedChinWidth: CGFloat {
        var chinWidth: CGFloat = vm.closedNotchSize.width
        // kxisland: what the usage gauges add, both sides together.
        let quotaWidth = 2 * quotaModel.closedLayout.slotWidth(side: max(0, vm.effectiveClosedNotchHeight - 12), style: quotaModel.style)

        if coordinator.expandingView.type == .battery && coordinator.expandingView.show
            && vm.notchState == .closed && Defaults[.showPowerStatusNotifications]
        {
            chinWidth = 640
        } else if showsClaudeActivity(attention: true) {
            chinWidth += (2 * max(0, vm.effectiveClosedNotchHeight - 12) + 20)
            chinWidth += quotaWidth
        } else if showsSportsScore, let shown = sportsScore.shown { // kxisland: same place in the order as in NotchLayout
            let layout = SportsClosedLayout(shown, now: Date())
            let side = max(0, vm.effectiveClosedNotchHeight - 12)
            chinWidth += 2 * layout.halfWidth + 20
            chinWidth += 2 * quotaModel.closedLayout
                .fitting(layout.quotaRoom(notchWidth: vm.closedNotchSize.width), side: side, style: quotaModel.style)
                .slotWidth(side: side, style: quotaModel.style)
        } else if (!coordinator.expandingView.show || coordinator.expandingView.type == .music)
            && vm.notchState == .closed && (musicManager.isPlaying || !musicManager.isPlayerIdle)
            && coordinator.musicLiveActivityEnabled && !vm.hideOnClosed
        {
            chinWidth += (2 * max(0, vm.effectiveClosedNotchHeight - 12) + 20)
            chinWidth += quotaWidth
        } else if showsClaudeActivity(attention: false) {
            chinWidth += (2 * max(0, vm.effectiveClosedNotchHeight - 12) + 20)
            chinWidth += quotaWidth
        } else if showsIdleQuota {
            chinWidth += quotaWidth + (Defaults[.showNotHumanFace] ? 2 * max(0, vm.effectiveClosedNotchHeight - 12) + 20 : 0)
        } else if !coordinator.expandingView.show && vm.notchState == .closed
            && (!musicManager.isPlaying && musicManager.isPlayerIdle) && Defaults[.showNotHumanFace]
            && !vm.hideOnClosed
        {
            chinWidth += (2 * max(0, vm.effectiveClosedNotchHeight - 12) + 20)
        }

        return chinWidth
    }

    /// kxisland: whether the closed notch shows the Claude indicator.
    /// `attention: true` checks the "needs you" state (above the idle states),
    /// `attention: false` the running state (below music). While music shows,
    /// neither does: the album art carries a Claude badge instead. A score has
    /// no room to say "needs you", so it does make way for that state.
    private func showsClaudeActivity(attention: Bool) -> Bool {
        guard vm.notchState == .closed, !vm.hideOnClosed, !coordinator.expandingView.show,
              let mode = claudeModel.closedActivityMode else { return false }
        switch mode {
        case .attention: return attention && (!showsMusicActivity || sportsScore.isShowing(in: vm, ignoringClaude: true))
        case .running: return !attention
        }
    }

    /// kxisland: a score is shown in the closed notch, above music and below
    /// "Claude needs you" (SportsClosedModel decides, for the alerts too).
    private var showsSportsScore: Bool { sportsScore.isShowing(in: vm) }

    /// kxisland: the music row is shown in the closed notch (same test as its branch).
    private var showsMusicActivity: Bool {
        (!coordinator.expandingView.show || coordinator.expandingView.type == .music)
            && vm.notchState == .closed && (musicManager.isPlaying || !musicManager.isPlayerIdle)
            && coordinator.musicLiveActivityEnabled && !vm.hideOnClosed
    }

    /// kxisland: nothing else in the closed notch (no music, no Claude
    /// indicator), so show the usage gauges on their own if that is turned on.
    /// Checked after the music and Claude branches.
    private var showsIdleQuota: Bool {
        vm.notchState == .closed && !vm.hideOnClosed && !coordinator.expandingView.show
            && quotaModel.isIdleGaugeVisible
    }

    /// kxisland: the device banner is showing under the camera (nothing else
    /// is using that row; the model waits for HUDs before showing one).
    private var showsDeviceBanner: Bool {
        deviceModel.banner != nil && vm.notchState == .closed && !vm.hideOnClosed
            && !coordinator.sneakPeek.show && !coordinator.helloAnimationRunning
    }

    /// kxisland: usage alert / reset line under the camera (a gauge of that
    /// window, if shown, also flashes).
    private var showsQuotaAlertBanner: Bool {
        guard quotaAlerts.current != nil else { return false }
        return vm.notchState == .closed && !vm.hideOnClosed && deviceModel.banner == nil
            && !coordinator.sneakPeek.show && !coordinator.helloAnimationRunning
    }

    /// kxisland: weather alert line, same row (the three lines wait for each other).
    private var showsWeatherAlertBanner: Bool {
        guard weatherAlerts.current != nil else { return false }
        return vm.notchState == .closed && !vm.hideOnClosed && deviceModel.banner == nil && quotaAlerts.current == nil
            && !coordinator.sneakPeek.show && !coordinator.helloAnimationRunning
    }

    /// kxisland: score alert line, same row, after the weather's.
    private var showsSportsBanner: Bool {
        guard sportsAlerts.current != nil else { return false }
        return vm.notchState == .closed && !vm.hideOnClosed && deviceModel.banner == nil
            && quotaAlerts.current == nil && weatherAlerts.current == nil
            && !coordinator.sneakPeek.show && !coordinator.helloAnimationRunning
    }

    /// kxisland: "Claude finished" line, same row, last in line (shown only
    /// when no other line is).
    private var showsCompletionBanner: Bool {
        guard completionLine.current != nil else { return false }
        return vm.notchState == .closed && !vm.hideOnClosed && deviceModel.banner == nil
            && quotaAlerts.current == nil && weatherAlerts.current == nil && sportsAlerts.current == nil
            && !coordinator.sneakPeek.show && !coordinator.helloAnimationRunning
    }

    /// kxisland: the closed notch has nothing else to show, so its last place is the buddy's.
    private var showsIdleBuddy: Bool {
        guard canShowBuddy, !showsMusicActivity, !showsClaudeActivity(attention: false) else { return false }
        return showsIdleQuota || (!musicManager.isPlaying && musicManager.isPlayerIdle)
    }

    /// kxisland: the last place of the music or Claude row is the buddy's, in place of the
    /// audio bars or the running dots; if it does not stay there, only for a moment.
    private var showsBuddyInRow: Bool {
        canShowBuddy && (buddyStays || buddyCheer != nil) && (showsMusicActivity || showsClaudeActivity(attention: false))
            && !coordinator.expandingView.show
    }

    /// kxisland: none of the rows without a place for the buddy is up.
    private var canShowBuddy: Bool {
        showNotHumanFace && vm.notchState == .closed && !vm.hideOnClosed && !coordinator.helloAnimationRunning
            && !(coordinator.expandingView.show && coordinator.expandingView.type != .music)
            && !(coordinator.sneakPeek.show && Defaults[.inlineHUD] && coordinator.sneakPeek.type != .music && coordinator.sneakPeek.type != .battery)
            && !showsClaudeActivity(attention: true) && !showsSportsScore
    }

    var body: some View {
        // Calculate scale based on gesture progress only
        let gestureScale: CGFloat = {
            guard gestureProgress != 0 else { return 1.0 }
            let scaleFactor = 1.0 + gestureProgress * 0.01
            return max(0.6, scaleFactor)
        }()
        
        ZStack(alignment: .top) {
            VStack(spacing: 0) {
                let mainLayout = NotchLayout()
                    .frame(alignment: .top)
                    .padding(
                        .horizontal,
                        vm.notchState == .open
                        ? Defaults[.cornerRadiusScaling]
                        ? (cornerRadiusInsets.opened.top) : (cornerRadiusInsets.opened.bottom)
                        : cornerRadiusInsets.closed.bottom
                    )
                    .padding([.horizontal, .bottom], vm.notchState == .open ? 12 : 0)
                    .background(.black)
                    .clipShape(currentNotchShape)
                    .overlay(alignment: .top) {
                        Rectangle()
                            .fill(.black)
                            .frame(height: 1)
                            .padding(.horizontal, topCornerRadius)
                    }
                    // kxisland: over the notch's shape, because the tongue hangs out of it.
                    .notchBuddy(buddyCheer, isShown: showsIdleBuddy || showsBuddyInRow, notchHeight: vm.effectiveClosedNotchHeight,
                                inset: cornerRadiusInsets.closed.bottom + max(0, vm.effectiveClosedNotchHeight - 12) / 2)
                    .shadow(
                        color: ((vm.notchState == .open || isHovering) && Defaults[.enableShadow])
                            ? .black.opacity(0.7) : .clear, radius: Defaults[.cornerRadiusScaling] ? 6 : 4
                    )
                    .padding(
                        .bottom,
                        vm.effectiveClosedNotchHeight == 0 ? 10 : 0
                    )
                
                mainLayout
                    .frame(height: vm.notchState == .open ? vm.notchSize.height : nil)
                    .conditionalModifier(true) { view in
                        let openAnimation = Animation.spring(response: 0.42, dampingFraction: 0.8, blendDuration: 0)
                        let closeAnimation = Animation.spring(response: 0.45, dampingFraction: 1.0, blendDuration: 0)
                        
                        return view
                            .animation(vm.notchState == .open ? openAnimation : closeAnimation, value: vm.notchState)
                            .animation(.smooth, value: gestureProgress)
                            .animation(animationSpring, value: quotaModel.closedLayout.count)
                            .animation(animationSpring, value: quotaModel.showWhenIdle)
                            .animation(DeviceBannerMotion.resize, value: deviceModel.banner?.id) // kxisland: grow / shrink with the device row
                            .animation(DeviceBannerMotion.resize, value: quotaAlerts.current?.id) // kxisland: and with the usage alert row
                            .animation(DeviceBannerMotion.resize, value: weatherAlerts.current?.id) // kxisland: and with the weather alert row
                            .animation(DeviceBannerMotion.resize, value: sportsAlerts.current?.id) // kxisland: and with the score alert row
                            .animation(DeviceBannerMotion.resize, value: completionLine.current?.id) // kxisland: and with the Claude finished row
                            .animation(animationSpring, value: sportsScore.shown?.game.id) // kxisland: a score comes or goes
                    }
                    .contentShape(Rectangle())
                    // kxisland: out here, so that the notch's edges and sides take a drag too.
                    .onDrop(of: [.fileURL, .url, .utf8PlainText, .plainText, .data], delegate: GeneralDropTargetDelegate(isTargeted: $vm.generalDropTargeting))
                    .onHover { hovering in
                        handleHover(hovering)
                    }
                    .onTapGesture {
                        doOpen()
                    }
                    .conditionalModifier(Defaults[.enableGestures]) { view in
                        view
                            .panGesture(direction: .down) { translation, phase in
                                handleDownGesture(translation: translation, phase: phase)
                            }
                    }
                    .conditionalModifier(Defaults[.closeGestureEnabled] && Defaults[.enableGestures]) { view in
                        view
                            .panGesture(direction: .up) { translation, phase in
                                handleUpGesture(translation: translation, phase: phase)
                            }
                    }
                    .onReceive(NotificationCenter.default.publisher(for: .sharingDidFinish)) { _ in
                        if vm.notchState == .open && !isHovering && !vm.staysOpen {
                            hoverTask?.cancel()
                            hoverTask = Task {
                                try? await Task.sleep(for: .milliseconds(100))
                                guard !Task.isCancelled else { return }
                                await MainActor.run {
                                    if self.vm.notchState == .open && !self.isHovering && !self.vm.staysOpen && !SharingStateManager.shared.preventNotchClose {
                                        self.vm.close()
                                    }
                                }
                            }
                        }
                    }
                    .onChange(of: vm.notchState) { _, newState in
                        if newState == .closed && isHovering {
                            withAnimation {
                                isHovering = false
                            }
                        }
                    }
                    .onChange(of: vm.staysOpen) {
                        if !vm.staysOpen && !isHovering && vm.notchState == .open && !SharingStateManager.shared.preventNotchClose {
                            hoverTask?.cancel()
                            hoverTask = Task {
                                try? await Task.sleep(for: .milliseconds(100))
                                guard !Task.isCancelled else { return }
                                await MainActor.run {
                                    // kxisland: not under a drag, whose shelf has just taken the to-do's place.
                                    if !self.vm.staysOpen && !self.isHovering && self.vm.notchState == .open && !SharingStateManager.shared.preventNotchClose && !self.vm.anyDropZoneTargeting {
                                        self.vm.close()
                                    }
                                }
                            }
                        }
                    }
                    .sensoryFeedback(.alignment, trigger: haptics)
                    .contextMenu {
                        Button("Settings") {
                            DispatchQueue.main.async {
                                SettingsWindowController.shared.showWindow()
                            }
                        }
                        .keyboardShortcut(KeyEquivalent(","), modifiers: .command)
                        //                    Button("Edit") { // Doesnt work....
                        //                        let dn = DynamicNotch(content: EditPanelView())
                        //                        dn.toggle()
                        //                    }
                        //                    .keyboardShortcut("E", modifiers: .command)
                    }
                if vm.chinHeight > 0 {
                    Rectangle()
                        .fill(Color.black.opacity(0.01))
                        .frame(width: computedChinWidth, height: vm.chinHeight)
                }
            }
        }
        .padding(.bottom, 8)
        .frame(maxWidth: windowSize.width, maxHeight: windowSize.height, alignment: .top)
        .compositingGroup()
        .scaleEffect(
            x: gestureScale,
            y: gestureScale,
            anchor: .top
        )
        .animation(.smooth, value: gestureProgress)
        .background(alignment: .top) { dragDetector }
        .preferredColorScheme(.dark)
        .environmentObject(vm)
        .task(id: showsCompletionBanner ? completionLine.current?.id : nil) { // kxisland
            guard showNotHumanFace, showsCompletionBanner, !MascotMotion.isReduced, let turn = completionLine.current?.id else { return }
            let cheer = NotchBuddyView.Act(id: turn, clips: [.cheer])
            withAnimation(.easeOut(duration: 0.15)) { buddyCheer = cheer }
            // Also when the line goes early: the row gets its own last place back.
            try? await Task.sleep(for: .seconds(BuddySkinStore.shared.repertoire.length(of: .cheer) + 0.2))
            // Not when the next finished turn has started its own.
            if buddyCheer == cheer { withAnimation(.easeOut(duration: 0.15)) { buddyCheer = nil } }
        }
        .onChange(of: vm.anyDropZoneTargeting) { _, isTargeted in
            anyDropDebounceTask?.cancel()

            if isTargeted {
                // kxisland: not with the shelf off, or too early. A drag that began in the open
                // notch (the pointer was in it: some selected text) leaves the tab as it is.
                let isOpen = vm.notchState == .open
                if Defaults[.boringShelf] && !coordinator.isBeforeFirstUse && !(isOpen && isHovering) {
                    coordinator.showShelfForDrag(notchIsOpen: isOpen)
                    if !isOpen { doOpen() }
                }
                return
            }

            anyDropDebounceTask = Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(500))
                guard !Task.isCancelled else { return }

                if vm.dropEvent {
                    vm.dropEvent = false
                    return
                }

                vm.dropEvent = false
                vm.dragLeft() // kxisland
            }
        }
    }

    @ViewBuilder
    func NotchLayout() -> some View {
        VStack(alignment: .leading) {
            VStack(alignment: .leading) {
                if coordinator.helloAnimationRunning {
                    // kxisland: an empty notch; the opening is drawn over it (NotchIntroOverlay).
                    Rectangle().fill(.clear).frame(width: vm.closedNotchSize.width - 20, height: vm.effectiveClosedNotchHeight)
                } else {
                    if coordinator.expandingView.type == .battery && coordinator.expandingView.show
                        && vm.notchState == .closed && Defaults[.showPowerStatusNotifications]
                    {
                        HStack(spacing: 0) {
                            HStack {
                                Text(L(batteryModel.statusText))
                                    .font(.subheadline)
                                    .foregroundStyle(.white)
                            }

                            Rectangle()
                                .fill(.black)
                                .frame(width: vm.closedNotchSize.width + 10)

                            HStack {
                                BoringBatteryView(
                                    batteryWidth: 30,
                                    isCharging: batteryModel.isCharging,
                                    isInLowPowerMode: batteryModel.isInLowPowerMode,
                                    isPluggedIn: batteryModel.isPluggedIn,
                                    levelBattery: batteryModel.levelBattery,
                                    isForNotification: true
                                )
                            }
                            .frame(width: 76, alignment: .trailing)
                        }
                        .frame(height: vm.effectiveClosedNotchHeight, alignment: .center)
                      } else if coordinator.sneakPeek.show && Defaults[.inlineHUD] && (coordinator.sneakPeek.type != .music) && (coordinator.sneakPeek.type != .battery) && vm.notchState == .closed {
                          InlineHUD(type: $coordinator.sneakPeek.type, value: $coordinator.sneakPeek.value, icon: $coordinator.sneakPeek.icon, hoverAnimation: $isHovering, gestureProgress: $gestureProgress)
                              .transition(.opacity)
                      } else if showsClaudeActivity(attention: true), let mode = claudeModel.closedActivityMode {
                          ClaudeLiveActivity(mode: mode)
                              .transition(.opacity)
                      } else if showsSportsScore, let shown = sportsScore.shown { // kxisland: above music
                          SportsClosedActivity(shown: shown)
                              .transition(.opacity)
                      } else if (!coordinator.expandingView.show || coordinator.expandingView.type == .music) && vm.notchState == .closed && (musicManager.isPlaying || !musicManager.isPlayerIdle) && coordinator.musicLiveActivityEnabled && !vm.hideOnClosed {
                          MusicLiveActivity()
                              .frame(alignment: .center)
                      } else if showsClaudeActivity(attention: false), let mode = claudeModel.closedActivityMode {
                          ClaudeLiveActivity(mode: mode, lendsLastPlace: showsBuddyInRow)
                              .transition(.opacity)
                      } else if showsIdleQuota {
                          ClaudeQuotaIdleActivity(hasBuddy: showNotHumanFace)
                              .transition(.opacity)
                      } else if !coordinator.expandingView.show && vm.notchState == .closed && (!musicManager.isPlaying && musicManager.isPlayerIdle) && Defaults[.showNotHumanFace] && !vm.hideOnClosed  {
                          BuddyRow() // kxisland
                       } else if vm.notchState == .open {
                           BoringHeader()
                               .frame(height: max(24, vm.effectiveClosedNotchHeight))
                               .opacity(gestureProgress != 0 ? 1.0 - min(abs(gestureProgress) * 0.1, 0.3) : 1.0)
                               .background { if coordinator.currentView == .shelf { headerDropTarget } } // kxisland
                       } else {
                           Rectangle().fill(.clear).frame(width: vm.closedNotchSize.width - 20, height: vm.effectiveClosedNotchHeight)
                       }

                      if coordinator.sneakPeek.show {
                          if (coordinator.sneakPeek.type != .music) && (coordinator.sneakPeek.type != .battery) && !Defaults[.inlineHUD] && vm.notchState == .closed {
                              SystemEventIndicatorModifier(
                                  eventType: $coordinator.sneakPeek.type,
                                  value: $coordinator.sneakPeek.value,
                                  icon: $coordinator.sneakPeek.icon,
                                  sendEventBack: { newVal in
                                      switch coordinator.sneakPeek.type {
                                      case .volume:
                                          VolumeManager.shared.setAbsolute(Float32(newVal))
                                      case .brightness:
                                          BrightnessManager.shared.setAbsolute(value: Float32(newVal))
                                      default:
                                          break
                                      }
                                  }
                              )
                              .padding(.bottom, 10)
                              .padding(.leading, 4)
                              .padding(.trailing, 8)
                          }
                          // Old sneak peek music
                          else if coordinator.sneakPeek.type == .music {
                              if vm.notchState == .closed && !vm.hideOnClosed && Defaults[.sneakPeekStyles] == .standard {
                                  HStack(alignment: .center) {
                                      Image(systemName: "music.note")
                                      GeometryReader { geo in
                                          MarqueeText(.constant(musicManager.songTitle + " - " + musicManager.artistName),  textColor: Defaults[.playerColorTinting] ? Color(nsColor: musicManager.avgColor).ensureMinimumBrightness(factor: 0.6) : .gray, minDuration: 1, frameWidth: geo.size.width)
                                      }
                                  }
                                  .foregroundStyle(.gray)
                                  .padding(.bottom, 10)
                              }
                          }
                      }

                      // kxisland: device connected / low battery, on the row under the
                      // camera only; the first row (and its Claude gauges) stays as it is.
                      if showsDeviceBanner, let banner = deviceModel.banner {
                          DeviceClosedBanner(banner: banner)
                              .transition(DeviceBannerMotion.transition)
                      }

                      // kxisland: usage alert or reset, same row.
                      if showsQuotaAlertBanner, let alert = quotaAlerts.current {
                          ClaudeQuotaAlertBanner(alert: alert)
                              .transition(DeviceBannerMotion.transition)
                      }

                      // kxisland: weather alert, same row.
                      if showsWeatherAlertBanner, let item = weatherAlerts.current {
                          WeatherAlertBanner(item: item)
                              .transition(DeviceBannerMotion.transition)
                      }

                      // kxisland: score alert, same row.
                      if showsSportsBanner, let item = sportsAlerts.current {
                          SportsAlertBanner(item: item)
                              .transition(DeviceBannerMotion.transition)
                      }

                      // kxisland: Claude finished a turn, same row.
                      if showsCompletionBanner, let notice = completionLine.current {
                          ClaudeCompletionBanner(notice: notice)
                              .transition(DeviceBannerMotion.transition)
                      }
                  }
              }
              .conditionalModifier(showsDeviceBanner || showsQuotaAlertBanner || showsWeatherAlertBanner || showsSportsBanner || showsCompletionBanner || (coordinator.sneakPeek.show && (coordinator.sneakPeek.type == .music) && vm.notchState == .closed && !vm.hideOnClosed && Defaults[.sneakPeekStyles] == .standard) || (coordinator.sneakPeek.show && (coordinator.sneakPeek.type != .music) && (vm.notchState == .closed))) { view in
                  view
                      .fixedSize()
              }
              .zIndex(2)
            if vm.notchState == .open {
                VStack {
                    switch coordinator.currentView {
                    case .home:
                        NotchHomeView(albumArtNamespace: albumArtNamespace)
                    case .shelf:
                        ShelfView()
                    case .claude:
                        ClaudeNotchView() // kxisland
                    case .usage:
                        ClaudeUsageTabView() // kxisland
                    case .weather:
                        WeatherTabView() // kxisland
                    case .sports:
                        SportsTabView() // kxisland
                    case .devices:
                        DevicesTabView() // kxisland
                    }
                }
                .transition(
                    .scale(scale: 0.8, anchor: .top)
                    .combined(with: .opacity)
                    .animation(.smooth(duration: 0.35))
                )
                .zIndex(1)
                .allowsHitTesting(vm.notchState == .open)
                .opacity(gestureProgress != 0 ? 1.0 - min(abs(gestureProgress) * 0.1, 0.3) : 1.0)
            }
        }
    }

    @ViewBuilder
    func BuddyRow() -> some View {
        // kxisland: only the room; the buddy itself is drawn over the notch.
        let side = max(0, vm.effectiveClosedNotchHeight - 12)
        HStack {
            Color.clear.frame(width: side, height: side)
            Rectangle()
                .fill(.black)
                .frame(width: vm.closedNotchSize.width + -cornerRadiusInsets.closed.top)
            Color.clear.frame(width: side, height: side)
        }
        .frame(height: vm.effectiveClosedNotchHeight, alignment: .center)
    }

    /// kxisland: the inline song title is 380 pt wide and leaves less room for the usage gauges.
    private var musicQuotaRoom: CGFloat {
        guard coordinator.expandingView.show, coordinator.expandingView.type == .music,
              Defaults[.sneakPeekStyles] == .inline else { return .infinity }
        return QuotaClosedLayout.room(beside: 380 + 2 * max(0, vm.effectiveClosedNotchHeight - 12))
    }

    @ViewBuilder
    func MusicLiveActivity() -> some View {
        HStack {
            ClaudeQuotaMirrorSpacer(room: musicQuotaRoom) // kxisland

            Image(nsImage: musicManager.albumArt)
                .resizable()
                .clipped()
                .clipShape(
                    RoundedRectangle(
                        cornerRadius: MusicPlayerImageSizes.cornerRadiusInset.closed)
                )
                .matchedGeometryEffect(id: "albumArt", in: albumArtNamespace)
                .frame(
                    width: max(0, vm.effectiveClosedNotchHeight - 12),
                    height: max(0, vm.effectiveClosedNotchHeight - 12)
                )
                // kxisland: Claude running / waiting, on the art's corner.
                .overlay(alignment: .bottomTrailing) {
                    ClaudeAlbumBadge(artSide: max(0, vm.effectiveClosedNotchHeight - 12))
                }
                .animation(.easeInOut(duration: 0.3), value: claudeModel.closedActivityMode)

            ClaudeQuotaGaugeSlot(position: .left, room: musicQuotaRoom) // kxisland

            Rectangle()
                .fill(.black)
                .overlay(
                    HStack(alignment: .top) {
                        if coordinator.expandingView.show
                            && coordinator.expandingView.type == .music
                        {
                            MarqueeText(
                                .constant(musicManager.songTitle),
                                textColor: Defaults[.coloredSpectrogram]
                                    ? Color(nsColor: musicManager.avgColor) : Color.gray,
                                minDuration: 0.4,
                                frameWidth: 100
                            )
                            .opacity(
                                (coordinator.expandingView.show
                                    && Defaults[.sneakPeekStyles] == .inline)
                                    ? 1 : 0
                            )
                            Spacer(minLength: vm.closedNotchSize.width)
                            // Song Artist
                            Text(musicManager.artistName)
                                .lineLimit(1)
                                .truncationMode(.tail)
                                .foregroundStyle(
                                    Defaults[.coloredSpectrogram]
                                        ? Color(nsColor: musicManager.avgColor)
                                        : Color.gray
                                )
                                .opacity(
                                    (coordinator.expandingView.show
                                        && coordinator.expandingView.type == .music
                                        && Defaults[.sneakPeekStyles] == .inline)
                                        ? 1 : 0
                                )
                        }
                    }
                )
                .frame(
                    width: (coordinator.expandingView.show
                        && coordinator.expandingView.type == .music
                        && Defaults[.sneakPeekStyles] == .inline)
                        ? 380
                        : vm.closedNotchSize.width
                            + -cornerRadiusInsets.closed.top
                )

            ClaudeQuotaGaugeSlot(position: .right, room: musicQuotaRoom) // kxisland

            HStack {
                if showsBuddyInRow {
                    Color.clear // kxisland: only the room; the buddy is drawn over the notch.
                } else if useMusicVisualizer {
                    Rectangle()
                        .fill(
                            Defaults[.coloredSpectrogram]
                                ? Color(nsColor: musicManager.avgColor).gradient
                                : Color.gray.gradient
                        )
                        .frame(width: 50, alignment: .center)
                        .matchedGeometryEffect(id: "spectrum", in: albumArtNamespace)
                        .mask {
                            AudioSpectrumView(isPlaying: $musicManager.isPlaying)
                                .frame(width: 16, height: 12)
                        }
                } else {
                    LottieAnimationContainer()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .frame(
                width: max(
                    0,
                    vm.effectiveClosedNotchHeight - 12
                        + gestureProgress / 2
                ),
                height: max(
                    0,
                    vm.effectiveClosedNotchHeight - 12
                ),
                alignment: .center
            )
        }
        .frame(
            height: vm.effectiveClosedNotchHeight,
            alignment: .center
        )
    }

    /// kxisland: a drag opens the shelf with the pointer on the header; let go there, it is kept too.
    private var headerDropTarget: some View {
        Color.clear
            .contentShape(Rectangle())
            .onDrop(of: [.fileURL, .url, .utf8PlainText, .plainText, .data], isTargeted: $vm.dragDetectorTargeting) { providers in
                guard !ShelfSelectionModel.shared.isDragging else { return false }
                vm.dropEvent = true
                ShelfStateViewModel.shared.load(providers)
                return true
            }
    }

    @ViewBuilder
    var dragDetector: some View {
        if Defaults[.boringShelf] && vm.notchState == .closed {
            // kxisland: only the notch; the whole window took files on their way to a folder.
            Color.clear
                .frame(width: vm.closedNotchSize.width, height: vm.closedNotchSize.height)
                .contentShape(Rectangle())
        .onDrop(of: [.fileURL, .url, .utf8PlainText, .plainText, .data], isTargeted: $vm.dragDetectorTargeting) { providers in
            vm.dropEvent = true
            ShelfStateViewModel.shared.load(providers)
            return true
        }
        } else {
            EmptyView()
        }
    }

    private func doOpen() {
        guard !coordinator.isBeforeFirstUse else { return } // kxisland
        withAnimation(animationSpring) {
            vm.open()
        }
    }

    // MARK: - Hover Management

    private func handleHover(_ hovering: Bool) {
        if coordinator.isBeforeFirstUse { return } // kxisland: not under the opening
        hoverTask?.cancel()
        
        if hovering {
            withAnimation(animationSpring) {
                isHovering = true
            }
            
            if vm.notchState == .closed && Defaults[.enableHaptics] {
                haptics.toggle()
            }
            
            guard vm.notchState == .closed,
                  !coordinator.sneakPeek.show,
                  Defaults[.openNotchOnHover] else { return }
            
            hoverTask = Task {
                try? await Task.sleep(for: .seconds(Defaults[.minimumHoverDuration]))
                guard !Task.isCancelled else { return }
                
                await MainActor.run {
                    guard self.vm.notchState == .closed,
                          self.isHovering,
                          !self.coordinator.sneakPeek.show else { return }
                    
                    self.doOpen()
                }
            }
        } else {
            hoverTask = Task {
                try? await Task.sleep(for: .milliseconds(100))
                guard !Task.isCancelled else { return }
                
                await MainActor.run {
                    withAnimation(animationSpring) {
                        self.isHovering = false
                    }
                    
                    if self.vm.notchState == .open && !self.vm.staysOpen && !SharingStateManager.shared.preventNotchClose {
                        self.vm.close()
                    }
                }
            }
        }
    }

    // MARK: - Gesture Handling

    private func handleDownGesture(translation: CGFloat, phase: NSEvent.Phase) {
        // kxisland: before the state is looked at: the notch may have opened (hover) during the swipe.
        if phase == .ended {
            withAnimation(animationSpring) { gestureProgress = .zero }
            return
        }

        guard vm.notchState == .closed, !coordinator.isBeforeFirstUse else { return }

        withAnimation(animationSpring) {
            gestureProgress = (translation / Defaults[.gestureSensitivity]) * 20
        }

        if translation > Defaults[.gestureSensitivity] {
            if Defaults[.enableHaptics] {
                haptics.toggle()
            }
            withAnimation(animationSpring) {
                gestureProgress = .zero
            }
            doOpen()
        }
    }

    private func handleUpGesture(translation: CGFloat, phase: NSEvent.Phase) {
        // kxisland: before the state is looked at: the notch may have closed during the swipe.
        if phase == .ended {
            withAnimation(animationSpring) {
                gestureProgress = .zero
            }
        }

        guard vm.notchState == .open && !vm.isHoveringCalendar && !vm.isHoveringClaudeScroll else { return }

        if phase != .ended {
            withAnimation(animationSpring) {
                gestureProgress = (translation / Defaults[.gestureSensitivity]) * -20
            }
        }

        if translation > Defaults[.gestureSensitivity] {
            withAnimation(animationSpring) {
                isHovering = false
            }
            if !SharingStateManager.shared.preventNotchClose { 
                gestureProgress = .zero
                vm.close()
            }

            if Defaults[.enableHaptics] {
                haptics.toggle()
            }
        }
    }
}

struct FullScreenDropDelegate: DropDelegate {
    @Binding var isTargeted: Bool
    let onDrop: () -> Void

    func dropEntered(info _: DropInfo) {
        isTargeted = true
    }

    func dropExited(info _: DropInfo) {
        isTargeted = false
    }

    func performDrop(info _: DropInfo) -> Bool {
        isTargeted = false
        onDrop()
        return true
    }

}

struct GeneralDropTargetDelegate: DropDelegate {
    @Binding var isTargeted: Bool

    func dropEntered(info: DropInfo) {
        isTargeted = true
    }

    func dropExited(info: DropInfo) {
        isTargeted = false
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        return DropProposal(operation: .cancel)
    }

    func performDrop(info: DropInfo) -> Bool {
        return false
    }
}

#Preview {
    let vm = BoringViewModel()
    vm.open()
    return ContentView()
        .environmentObject(vm)
        .frame(width: vm.notchSize.width, height: vm.notchSize.height)
}
