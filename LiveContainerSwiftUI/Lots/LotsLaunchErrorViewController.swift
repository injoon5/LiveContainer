//
//  LotsLaunchErrorViewController.swift
//  Lots: the "Last launch failed" sheet (docs/design/library.md §1.4). Replaces LCTabView's crash report
//  sheet: the last guest-app launch error, read-only and selectable, with Share.
//

import UIKit

final class LotsLaunchErrorViewController: UIViewController {
    private let errorText: String
    private let onDismiss: (() -> Void)?
    private let textView = UITextView()

    init(errorText: String, onDismiss: (() -> Void)?) {
        self.errorText = errorText
        self.onDismiss = onDismiss
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// Presents the sheet in a navigation controller with medium and large detents.
    static func present(errorText: String, from presenter: UIViewController, onDismiss: (() -> Void)? = nil) {
        let vc = LotsLaunchErrorViewController(errorText: errorText, onDismiss: onDismiss)
        let nav = UINavigationController(rootViewController: vc)
        nav.modalPresentationStyle = .pageSheet
        if let sheet = nav.sheetPresentationController {
            sheet.detents = [.medium(), .large()]
        }
        nav.presentationController?.delegate = vc
        presenter.present(nav, animated: true)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        title = LotsStrings.lastLaunchFailedTitle
        navigationItem.largeTitleDisplayMode = .never
        navigationItem.leftBarButtonItem = UIBarButtonItem(systemItem: .close, primaryAction: UIAction { [weak self] _ in
            self?.close()
        })
        navigationItem.rightBarButtonItem = UIBarButtonItem(systemItem: .action, primaryAction: UIAction { [weak self] _ in
            self?.share()
        })

        // A text-style descriptor keeps its style, so the font still follows Dynamic Type.
        let base = UIFont.preferredFont(forTextStyle: .footnote).fontDescriptor
        textView.font = UIFont(descriptor: base.withDesign(.monospaced) ?? base, size: 0)
        textView.adjustsFontForContentSizeCategory = true
        textView.isEditable = false
        textView.isSelectable = true
        textView.alwaysBounceVertical = true
        textView.textColor = .label
        textView.backgroundColor = .systemBackground
        textView.text = errorText
        textView.textContainerInset = UIEdgeInsets(top: 12, left: 0, bottom: 12, right: 0)
        textView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(textView)
        NSLayoutConstraint.activate([
            textView.topAnchor.constraint(equalTo: view.topAnchor),
            textView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            textView.leadingAnchor.constraint(equalTo: view.layoutMarginsGuide.leadingAnchor),
            textView.trailingAnchor.constraint(equalTo: view.layoutMarginsGuide.trailingAnchor),
        ])
    }

    private func close() {
        let onDismiss = self.onDismiss
        dismiss(animated: true) { onDismiss?() }
    }

    /// The 32-bit translation layer log when LC recorded one, else the error text (as in LCTabView).
    private func share() {
        let item: Any
        if let log = UserDefaults.lcShared().url(forKey: "LC32BitTranslationLayerLogFile") {
            item = log
        } else {
            item = errorText
        }
        let activity = UIActivityViewController(activityItems: [item], applicationActivities: nil)
        activity.popoverPresentationController?.barButtonItem = navigationItem.rightBarButtonItem
        present(activity, animated: true)
    }
}

extension LotsLaunchErrorViewController: UIAdaptivePresentationControllerDelegate {
    /// Swiped down: same as Close.
    func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
        onDismiss?()
    }
}
