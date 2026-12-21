//
//  LotsMainView.swift
//  Lots: the shell swap (docs/design/library.md §1.1). LiveContainerSwiftUIApp shows `LotsMainView()`;
//  with LOTS_UI (xcconfigs/Lots.xcconfig) that's the UIKit root, otherwise LC's own LCTabView.
//

import SwiftUI

#if LOTS_UI
typealias LotsMainView = LotsRootView
#else
typealias LotsMainView = LCTabView
#endif

struct LotsRootView: View {
    /// Injected by the SwiftUI app (AppDelegate sets SceneDelegate as the scene's delegate class).
    @EnvironmentObject private var sceneDelegate: SceneDelegate

    var body: some View {
        LotsRootRepresentable(sceneDelegate: sceneDelegate)
            .ignoresSafeArea()                       // UIKit owns safe areas and bars
            .onOpenURL { LotsDeepLinkRouter.shared.handle($0) }
    }
}

struct LotsRootRepresentable: UIViewControllerRepresentable {
    let sceneDelegate: SceneDelegate

    func makeUIViewController(context: Context) -> LotsRootViewController {
        LotsRootViewController(sceneDelegate: sceneDelegate)
    }

    func updateUIViewController(_ vc: LotsRootViewController, context: Context) {}
}
