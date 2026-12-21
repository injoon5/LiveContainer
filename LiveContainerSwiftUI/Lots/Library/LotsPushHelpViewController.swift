//
//  LotsPushHelpViewController.swift
//  Lots: "Learn more" sheet from the empty Library (docs/design/library.md §2.9).
//

import UIKit

@available(iOS 26.0, *)
final class LotsPushHelpViewController: UIViewController {
    private struct Step: Hashable {
        let number: Int
        let text: String
        let command: String?
    }

    private let steps = [
        Step(number: 1, text: LotsStrings.helpStep1, command: LotsStrings.helpStep1Command),
        Step(number: 2, text: LotsStrings.helpStep2, command: LotsStrings.helpStep2Command),
        Step(number: 3, text: LotsStrings.helpStep3, command: nil),
    ]
    private var collectionView: UICollectionView!
    private var dataSource: UICollectionViewDiffableDataSource<Int, Step>!

    /// Wraps the help screen in a navigation controller presented as a page sheet (§2.9).
    static func makeSheet() -> UINavigationController {
        let nav = UINavigationController(rootViewController: LotsPushHelpViewController())
        nav.modalPresentationStyle = .pageSheet
        if let sheet = nav.sheetPresentationController {
            sheet.detents = [.medium(), .large()]
            sheet.prefersGrabberVisible = false
        }
        return nav
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = LotsStrings.helpTitle
        navigationItem.largeTitleDisplayMode = .never
        navigationItem.leftBarButtonItem = UIBarButtonItem(systemItem: .close, primaryAction: UIAction { [weak self] _ in
            self?.dismiss(animated: true)
        })

        var config = UICollectionLayoutListConfiguration(appearance: .insetGrouped)
        config.footerMode = .supplementary
        collectionView = UICollectionView(frame: view.bounds,
                                          collectionViewLayout: UICollectionViewCompositionalLayout.list(using: config))
        collectionView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        collectionView.allowsSelection = false
        view.addSubview(collectionView)

        let cell = UICollectionView.CellRegistration<UICollectionViewListCell, Step> { cell, _, step in
            var content = UIListContentConfiguration.cell()
            content.image = UIImage(systemName: "\(step.number).circle")
            content.imageProperties.tintColor = .tintColor
            content.attributedText = Self.commandText(step.text, command: step.command, style: .body,
                                                      traits: cell.traitCollection)
            content.secondaryText = nil
            content.textProperties.numberOfLines = 0
            content.textProperties.adjustsFontForContentSizeCategory = true
            cell.contentConfiguration = content
        }
        let footer = UICollectionView.SupplementaryRegistration<UICollectionViewListCell>(
            elementKind: UICollectionView.elementKindSectionFooter) { cell, _, _ in
            var content = UIListContentConfiguration.footer()
            content.text = LotsStrings.helpFooter
            cell.contentConfiguration = content
        }
        dataSource = UICollectionViewDiffableDataSource(collectionView: collectionView) { cv, indexPath, step in
            cv.dequeueConfiguredReusableCell(using: cell, for: indexPath, item: step)
        }
        dataSource.supplementaryViewProvider = { cv, _, indexPath in
            cv.dequeueConfiguredReusableSupplementary(using: footer, for: indexPath)
        }

        var snapshot = NSDiffableDataSourceSnapshot<Int, Step>()
        snapshot.appendSections([0])
        snapshot.appendItems(steps)
        dataSource.apply(snapshot, animatingDifferences: false)

        // Attributed fonts are resolved per size category; rebuild them when it changes.
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (vc: LotsPushHelpViewController, _) in
            var snapshot = vc.dataSource.snapshot()
            snapshot.reconfigureItems(snapshot.itemIdentifiers)
            vc.dataSource.apply(snapshot, animatingDifferences: false)
        }
    }

    /// `text` in `style`, with the `command` span in the monospaced design of the same style.
    static func commandText(_ text: String, command: String?, style: UIFont.TextStyle, bold: Bool = false,
                            color: UIColor? = nil, traits: UITraitCollection? = nil) -> NSAttributedString {
        let font = UIFont.preferredFont(forTextStyle: style, compatibleWith: traits)
        var attrs: [NSAttributedString.Key: Any] = [.font: font]
        if let color { attrs[.foregroundColor] = color }
        let result = NSMutableAttributedString(string: text, attributes: attrs)
        if let command, let range = text.range(of: command) {
            var descriptor = font.fontDescriptor.withDesign(.monospaced) ?? font.fontDescriptor
            if bold { descriptor = descriptor.withSymbolicTraits(descriptor.symbolicTraits.union(.traitBold)) ?? descriptor }
            result.addAttribute(.font, value: UIFont(descriptor: descriptor, size: 0), range: NSRange(range, in: text))
        }
        return result
    }
}
