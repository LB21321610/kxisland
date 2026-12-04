//
//  OpenIslandCoreLink.swift
//  boringNotch
//
//  kxisland: proves that OpenIslandCore links into the Boring Notch target.
//

import Foundation
import OpenIslandCore

enum OpenIslandCoreLink {
    /// Default Open Island bridge socket path; referenced so the module is linked.
    static var bridgeSocketPath: String {
        BridgeSocketLocation.defaultURL.path
    }
}
