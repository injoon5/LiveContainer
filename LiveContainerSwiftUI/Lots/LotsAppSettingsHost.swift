//
//  LotsAppSettingsHost.swift
//  Lots: LC's LCAppSettingsView, unchanged, inside its own navigation container for a UIKit sheet
//  (docs/design/library.md §3.4). LCAppSettingsView uses NavigationLink and .navigationTitle.
//

import SwiftUI

struct LotsAppSettingsHost: View {
    @ObservedObject var model: LCAppModel
    let onDone: () -> Void

    var body: some View {
        container
            // Environment objects don't cross a UIHostingController boundary (spec §0.5).
            .environmentObject(DataManager.shared.model)
            .environmentObject(LCAppSortManager.shared)
    }

    @ViewBuilder
    private var container: some View {
        if #available(iOS 16.0, *) {
            NavigationStack { content }
        } else {
            NavigationView { content }.navigationViewStyle(.stack)
        }
    }

    private var content: some View {
        LCAppSettingsView(model: model)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("lc.common.done".loc, action: onDone)
                }
            }
    }
}
