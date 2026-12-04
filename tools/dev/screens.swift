import AppKit
for s in NSScreen.screens { print(s.localizedName, s.frame, "visible", s.visibleFrame, "safeTop", s.safeAreaInsets.top, "auxL", s.auxiliaryTopLeftArea as Any, "auxR", s.auxiliaryTopRightArea as Any) }
