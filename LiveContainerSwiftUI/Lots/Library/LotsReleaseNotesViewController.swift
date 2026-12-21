//
//  LotsReleaseNotesViewController.swift
//  Lots: release notes sheet for a Library row (docs/design/library.md §3.3).
//

import UIKit
import Combine

@available(iOS 26.0, *)
final class LotsReleaseNotesViewController: UIViewController {
    private enum Section: Int, Hashable { case whatsNew, information }
    private enum Item: Hashable {
        case notes(String?)
        case info(title: String, value: String)
    }

    private weak var library: LotsLibraryViewController?
    private var itemID: LibraryItemID
    private var row: LibraryRow
    private var collectionView: UICollectionView!
    private var dataSource: UICollectionViewDiffableDataSource<Section, Item>!
    private var footerText: String?
    private var cancellables = Set<AnyCancellable>()

    /// Wraps the sheet in a navigation controller with the §3.3 presentation.
    static func makeSheet(row: LibraryRow, library: LotsLibraryViewController) -> UINavigationController {
        let notes = LotsReleaseNotesViewController(row: row, library: library)
        let nav = UINavigationController(rootViewController: notes)
        nav.modalPresentationStyle = .pageSheet
        if let sheet = nav.sheetPresentationController {
            sheet.detents = [.medium(), .large()]
            sheet.prefersGrabberVisible = true
            sheet.prefersScrollingExpandsWhenScrolledToEdge = true
            sheet.prefersEdgeAttachedInCompactHeight = true
        }
        return nav
    }

    init(row: LibraryRow, library: LotsLibraryViewController) {
        self.itemID = row.id
        self.row = row
        self.library = library
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        navigationItem.largeTitleDisplayMode = .never
        navigationItem.leftBarButtonItem = UIBarButtonItem(systemItem: .close, primaryAction: UIAction { [weak self] _ in
            self?.dismiss(animated: true)
        })

        let layout = UICollectionViewCompositionalLayout { [weak self] index, environment in
            var config = UICollectionLayoutListConfiguration(appearance: .insetGrouped)
            config.headerMode = .supplementary
            let isInfo = Section(rawValue: index) == .information
            config.footerMode = isInfo && self?.footerText != nil ? .supplementary : .none
            return NSCollectionLayoutSection.list(using: config, layoutEnvironment: environment)
        }
        collectionView = UICollectionView(frame: view.bounds, collectionViewLayout: layout)
        collectionView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        collectionView.allowsSelection = false
        view.addSubview(collectionView)

        let notesCell = UICollectionView.CellRegistration<UICollectionViewListCell, Item> { cell, _, item in
            switch item {
            case .notes(let text):
                var content = UIListContentConfiguration.cell()
                content.text = text ?? LotsStrings.notesNone
                content.textProperties.numberOfLines = 0
                content.textProperties.adjustsFontForContentSizeCategory = true
                if text == nil { content.textProperties.color = .secondaryLabel }
                cell.contentConfiguration = content
            case .info(let title, let value):
                var content = UIListContentConfiguration.valueCell()
                content.text = title
                content.secondaryText = value
                content.textProperties.numberOfLines = 0
                content.secondaryTextProperties.numberOfLines = 0
                cell.contentConfiguration = content
            }
        }
        let header = UICollectionView.SupplementaryRegistration<UICollectionViewListCell>(
            elementKind: UICollectionView.elementKindSectionHeader) { [weak self] cell, _, indexPath in
            guard let self, let section = self.dataSource.sectionIdentifier(for: indexPath.section) else { return }
            var content = UIListContentConfiguration.header()
            content.text = section == .whatsNew ? LotsStrings.notesWhatsNew : LotsStrings.notesInformation
            cell.contentConfiguration = content
        }
        let footer = UICollectionView.SupplementaryRegistration<UICollectionViewListCell>(
            elementKind: UICollectionView.elementKindSectionFooter) { [weak self] cell, _, _ in
            var content = UIListContentConfiguration.footer()
            content.text = self?.footerText
            cell.contentConfiguration = content
        }

        dataSource = UICollectionViewDiffableDataSource(collectionView: collectionView) { cv, indexPath, item in
            cv.dequeueConfiguredReusableCell(using: notesCell, for: indexPath, item: item)
        }
        dataSource.supplementaryViewProvider = { cv, kind, indexPath in
            kind == UICollectionView.elementKindSectionHeader
                ? cv.dequeueConfiguredReusableSupplementary(using: header, for: indexPath)
                : cv.dequeueConfiguredReusableSupplementary(using: footer, for: indexPath)
        }

        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (vc: LotsReleaseNotesViewController, _) in
            vc.reloadContent(animated: false, reconfigureAll: true)
        }

        reloadContent(animated: false)

        // Live updates (§3.3): follow the row through state changes and Updates → Installed moves.
        library?.rowsPublisher
            .sink { [weak self] _ in self?.rowsChanged() }
            .store(in: &cancellables)
    }

    private func rowsChanged() {
        guard let library, let current = library.currentRow(following: itemID) else {
            navigationItem.rightBarButtonItem = nil
            return
        }
        itemID = current.id
        let contentChanged = current.candidate != row.candidate || current.version != row.version
            || current.build != row.build || current.kind != row.kind || current.name != row.name
        row = current
        if contentChanged { reloadContent(animated: true) } else { updateTrailingItem() }
    }

    private func reloadContent(animated: Bool, reconfigureAll: Bool = false) {
        title = row.name
        updateTrailingItem()

        let model = library?.model(for: row)
        // Apps installed outside Lots borrow the manifest entry for their exact build (polish P7).
        let installedRecord = model.flatMap { model -> LotsVersion? in
            let appInfo = model.appInfo
            return appInfo.lotsInstalledVersion
                ?? LotsLibraryBuilder.matchingVersion(bundleId: appInfo.bundleIdentifier() ?? "",
                                                      version: appInfo.version() ?? "",
                                                      build: appInfo.lotsBuildVersion,
                                                      in: library?.currentSources ?? [])
        }
        let shown: LotsVersion? = row.candidate ?? installedRecord
        let isUpdate = row.kind == .installed && row.candidate != nil
        let isInstall = row.kind == .available

        var info: [Item] = []
        func add(_ title: String, _ value: String?) {
            if let value, !value.isEmpty { info.append(.info(title: title, value: value)) }
        }
        if let shown {
            let pushed = shown.date.flatMap(Self.parseISO).map {
                $0.formatted(date: .abbreviated, time: .shortened)
            }
            add(LotsStrings.notesVersion, shown.version)
            // A build stamp repeats the Pushed row, so leave it out when both are there (polish P8).
            if shown.buildVersion.flatMap(LotsLibraryBuilder.parseBuildStamp) == nil || pushed == nil {
                add(LotsStrings.notesBuild, shown.buildVersion)
            }
            add(LotsStrings.notesChannel, Self.channelWord(shown.lots?.channel))
            if let commit = shown.lots?.commit {
                let short = String(commit.prefix(7))
                add(LotsStrings.notesCommit, shown.lots?.dirty == true ? LotsStrings.notesDirty(short) : short)
            }
            add(LotsStrings.notesPushed, pushed)
            add(LotsStrings.notesSize, shown.size.map { ByteCountFormatter.string(fromByteCount: Int64($0), countStyle: .file) })
        } else if let appInfo = model?.appInfo {
            add(LotsStrings.notesVersion, appInfo.version())
            add(LotsStrings.notesBuild, appInfo.lotsBuildVersion)
        } else {
            add(LotsStrings.notesVersion, row.version)
            add(LotsStrings.notesBuild, row.build)
        }
        if isUpdate, let appInfo = model?.appInfo, let version = appInfo.version() {
            let build = appInfo.lotsBuildVersion
            let value: String
            if let date = build.flatMap(LotsLibraryBuilder.parseBuildStamp) {
                value = "\(version) (\(date.formatted(.dateTime.month(.abbreviated).day().hour().minute())))"
            } else {
                value = build.map { $0 != version ? "\(version) (\($0))" : version } ?? version
            }
            add(LotsStrings.notesInstalledVersion, value)
        }
        add(LotsStrings.notesBundleID, row.bundleId ?? model?.appInfo.bundleIdentifier())

        footerText = isUpdate ? LotsStrings.notesUpdateFooter : isInstall ? LotsStrings.notesInstallFooter : nil
        let notes = shown?.localizedDescription?.trimmingCharacters(in: .whitespacesAndNewlines)

        var snapshot = NSDiffableDataSourceSnapshot<Section, Item>()
        snapshot.appendSections([.whatsNew, .information])
        snapshot.appendItems([.notes(notes?.isEmpty == false ? notes : nil)], toSection: .whatsNew)
        snapshot.appendItems(info, toSection: .information)
        if reconfigureAll { snapshot.reconfigureItems(snapshot.itemIdentifiers) }
        collectionView.collectionViewLayout.invalidateLayout()
        dataSource.apply(snapshot, animatingDifferences: animated)
        // Footer text may change without an item change.
        if let footer = collectionView.supplementaryView(forElementKind: UICollectionView.elementKindSectionFooter,
                                                         at: IndexPath(item: 0, section: Section.information.rawValue))
            as? UICollectionViewListCell {
            var content = UIListContentConfiguration.footer()
            content.text = footerText
            footer.contentConfiguration = content
        }
    }

    private func updateTrailingItem() {
        guard let library, let title = library.primaryActionTitle(for: row) else {
            navigationItem.rightBarButtonItem = nil
            return
        }
        if let item = navigationItem.rightBarButtonItem, item.title == title { return }
        let id = row.id
        navigationItem.rightBarButtonItem = UIBarButtonItem(title: title, style: .prominent, target: nil, action: nil)
        navigationItem.rightBarButtonItem?.primaryAction = UIAction(title: title) { [weak self, weak library] _ in
            self?.dismiss(animated: true) {
                library?.performPrimaryAction(for: id)
            }
        }
    }

    static func channelWord(_ channel: LotsVersionInfo.Channel?) -> String? {
        switch channel {
        case .dev: return LotsStrings.badgeDev
        case .release: return LotsStrings.badgeRelease
        case nil: return nil
        }
    }

    static func parseISO(_ string: String) -> Date? {
        let f = ISO8601DateFormatter()
        if let d = f.date(from: string) { return d }
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f.date(from: string)
    }
}
