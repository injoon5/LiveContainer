//
//  LotsLibraryViewController.swift
//  Lots: the Library tab (docs/design/library.md §2, §3.2, §4).
//  Collection view list, diffable data source, nav bar, search, refresh, empty states,
//  context menu, swipe, install outcomes (haptics, announcements, alerts).
//

import UIKit
import Combine

extension LotsSourceStatus {
    /// Mac problems that show the status row / an empty state with an action.
    var isProblem: Bool {
        switch self {
        case .notFound, .localNetworkDenied, .failed: return true
        default: return false
        }
    }

    /// A check has finished (successfully or not).
    var isSettled: Bool {
        switch self {
        case .searching, .checking: return false
        default: return true
        }
    }
}

/// Not annotated `@available(iOS 26.0, *)` itself, because the root instantiates it unconditionally;
/// everything that needs iOS 26 lives in the annotated extension below and is reached through `#available`.
final class LotsLibraryViewController: UIViewController {
    /// One row action, shared by the context menu and the VoiceOver custom actions (§2.10, §3.2).
    private struct RowAction {
        let title: String
        let symbol: String
        var destructive = false
        let handler: () -> Void
    }

    private struct Batch {
        var pending: Set<UUID>
        var failed: [(name: String, kind: LotsInstallTask.Kind)] = []
    }

    private var collectionView: UICollectionView!
    private var dataSource: UICollectionViewDiffableDataSource<LibrarySection, LibraryItemID>!
    private lazy var searchController: UISearchController = {
        let search = UISearchController(searchResultsController: nil)
        search.obscuresBackgroundDuringPresentation = false
        search.searchResultsUpdater = self
        search.delegate = self
        return search
    }()
    private lazy var updateAllItem: UIBarButtonItem = {
        let item = UIBarButtonItem(title: LotsStrings.updateAll, style: .plain, target: nil, action: nil)
        item.primaryAction = UIAction(title: LotsStrings.updateAll) { [weak self] _ in
            if #available(iOS 26.0, *) { self?.updateAllTapped() }
        }
        return item
    }()
    private var feedback: UINotificationFeedbackGenerator?

    private var current = LibrarySnapshot(sections: [], rows: [:], updateCount: 0)
    private let rowsSubject = CurrentValueSubject<[LibraryItemID: LibraryRow], Never>([:])
    /// Emits the row table after every rebuild (the release notes sheet follows its row with it).
    var rowsPublisher: AnyPublisher<[LibraryItemID: LibraryRow], Never> { rowsSubject.eraseToAnyPublisher() }

    private var models: [String: LCAppModel] = [:]
    /// `lotsHasOwnIcon` per relativeBundlePath, so the plist isn't read on every reconfigure.
    private var hasOwnIconCache: [String: Bool] = [:]
    private var plainIconCache: [String: UIImage] = [:]
    /// The sources the last rebuild used (empty unless the store is `.ready`).
    private(set) var currentSources: [LotsSource] = []
    private var query = ""
    private var totalAppRows = 0
    private var hasAppliedFirstSnapshot = false
    private var lastCheckFinished: Date?

    private let rebuildRequests = PassthroughSubject<Void, Never>()
    private var cancellables = Set<AnyCancellable>()
    private var modelsCancellable: AnyCancellable?
    private var taskCancellables: [UUID: AnyCancellable] = [:]
    private var handledTasks = Set<UUID>()
    private var batches: [UUID: Batch] = [:]
    private var loadingIcons = Set<URL>()
    private var alertQueue: [UIAlertController] = []

    // MARK: Lifecycle

    override func viewDidLoad() {
        super.viewDidLoad()
        if #available(iOS 26.0, *) { setUp() }
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        if #available(iOS 26.0, *) { updateBadge() }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        presentNextAlertIfPossible()
    }

    @available(iOS 17.0, *)
    override func updateContentUnavailableConfiguration(using state: UIContentUnavailableConfigurationState) {
        if #available(iOS 26.0, *) { updateEmptyState(using: state) }
    }

    // MARK: Alerts (present one at a time from the top-most presented controller)

    fileprivate func showAlert(title: String, message: String) {
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.addAction(alertAction(LotsStrings.ok, style: .cancel))
        enqueueAlert(alert)
    }

    fileprivate func alertAction(_ title: String, style: UIAlertAction.Style, handler: (() -> Void)? = nil) -> UIAlertAction {
        UIAlertAction(title: title, style: style) { [weak self] _ in
            handler?()
            self?.presentNextAlertIfPossible()
        }
    }

    fileprivate func enqueueAlert(_ alert: UIAlertController) {
        alertQueue.append(alert)
        presentNextAlertIfPossible()
    }

    private func presentNextAlertIfPossible() {
        guard !alertQueue.isEmpty, view.window != nil else { return }
        var presenter: UIViewController = self
        while let next = presenter.presentedViewController, !next.isBeingDismissed { presenter = next }
        guard !(presenter is UIAlertController), !presenter.isBeingPresented else {
            // Another alert (or a transition) is up; try again shortly.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in self?.presentNextAlertIfPossible() }
            return
        }
        presenter.present(alertQueue.removeFirst(), animated: true)
    }
}

@available(iOS 26.0, *)
extension LotsLibraryViewController {
    private func setUp() {
        navigationItem.title = LotsStrings.libraryTitle
        navigationItem.largeTitleDisplayMode = .always

        setUpCollectionView()
        subscribe()

        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (vc: LotsLibraryViewController, _) in
            vc.reconfigureAll()   // LC's darkModeIcon icons follow the appearance (§7)
        }
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (vc: LotsLibraryViewController, _) in
            vc.setNeedsUpdateContentUnavailableConfiguration()
            vc.reconfigureAll()
        }

        rebuildNow()
        // §2.11: start() browses and does the first refresh. Idempotent (the root also calls it).
        LotsSourceStore.shared.start()
    }

    // MARK: Collection view

    private func setUpCollectionView() {
        var config = UICollectionLayoutListConfiguration(appearance: .insetGrouped)
        config.headerMode = .supplementary
        config.trailingSwipeActionsConfigurationProvider = { [weak self] indexPath in
            self?.swipeActions(at: indexPath)
        }
        collectionView = UICollectionView(frame: view.bounds,
                                          collectionViewLayout: UICollectionViewCompositionalLayout.list(using: config))
        collectionView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        collectionView.delegate = self
        view.addSubview(collectionView)
        feedback = UINotificationFeedbackGenerator(view: collectionView)

        let refresh = UIRefreshControl()
        refresh.addAction(UIAction { [weak refresh] _ in
            Task { @MainActor in
                await LotsSourceStore.shared.refresh()
                refresh?.endRefreshing()
            }
        }, for: .valueChanged)
        collectionView.refreshControl = refresh

        let card = UICollectionView.CellRegistration<UICollectionViewListCell, LibraryItemID> { [weak self] cell, _, id in
            guard let self, let row = self.current.rows[id] else { return }
            cell.contentConfiguration = self.cardConfiguration(for: row)
            let cardView = (cell.contentView as? LotsAppCardContentView)
                ?? cell.contentView.subviews.lazy.compactMap { $0 as? LotsAppCardContentView }.first
            cardView?.attachSeparator(to: cell)
        }
        let status = UICollectionView.CellRegistration<UICollectionViewListCell, LibraryItemID> { [weak self] cell, _, _ in
            self?.configureStatusCell(cell)
        }
        let header = UICollectionView.SupplementaryRegistration<UICollectionViewListCell>(
            elementKind: UICollectionView.elementKindSectionHeader) { [weak self] cell, _, indexPath in
            guard let self, let section = self.dataSource.sectionIdentifier(for: indexPath.section) else { return }
            var content = UIListContentConfiguration.header()
            content.text = Self.headerText(section)
            cell.contentConfiguration = content
        }

        dataSource = UICollectionViewDiffableDataSource(collectionView: collectionView) { cv, indexPath, id in
            if id == .status {
                return cv.dequeueConfiguredReusableCell(using: status, for: indexPath, item: id)
            }
            return cv.dequeueConfiguredReusableCell(using: card, for: indexPath, item: id)
        }
        dataSource.supplementaryViewProvider = { cv, _, indexPath in
            cv.dequeueConfiguredReusableSupplementary(using: header, for: indexPath)
        }
    }

    private static func headerText(_ section: LibrarySection) -> String? {
        switch section {
        case .status: return nil
        case .updates: return LotsStrings.headerUpdates
        case .installed: return LotsStrings.headerInstalled
        case .available: return LotsStrings.headerAvailable
        }
    }

    // MARK: Data flow (§2.2)

    private func subscribe() {
        let shared = DataManager.shared.model
        let store = LotsSourceStore.shared
        let queue = LotsInstallQueue.shared

        shared.$apps
            .receive(on: RunLoop.main)
            .sink { [weak self] apps in self?.appsChanged(apps) }
            .store(in: &cancellables)
        shared.$hiddenApps
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.rebuildRequests.send() }
            .store(in: &cancellables)
        store.$status
            .receive(on: RunLoop.main)
            .sink { [weak self] status in
                if status.isSettled { self?.lastCheckFinished = Date() }
                self?.rebuildRequests.send()
            }
            .store(in: &cancellables)
        store.$sources
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.rebuildRequests.send() }
            .store(in: &cancellables)
        queue.$tasks
            .receive(on: RunLoop.main)
            .sink { [weak self] tasks in self?.tasksChanged(tasks) }
            .store(in: &cancellables)

        rebuildRequests
            .debounce(for: .milliseconds(50), scheduler: RunLoop.main)
            .sink { [weak self] in self?.rebuildNow() }
            .store(in: &cancellables)

        NotificationCenter.default.publisher(for: UIScene.willEnterForegroundNotification)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.refreshIfStale() }
            .store(in: &cancellables)
    }

    private func appsChanged(_ apps: [LCAppModel]) {
        hasOwnIconCache.removeAll()
        plainIconCache.removeAll()
        for model in apps { model.delegate = LotsAppActions.shared }   // §3.6
        modelsCancellable = Publishers.MergeMany(apps.map(\.objectWillChange))
            .sink { [weak self] _ in self?.rebuildRequests.send() }
        rebuildRequests.send()
    }

    private func tasksChanged(_ tasks: [LotsInstallTask]) {
        let ids = Set(tasks.map(\.id))
        for id in taskCancellables.keys where !ids.contains(id) { taskCancellables[id] = nil }
        for task in tasks where taskCancellables[task.id] == nil {
            let phase = task.$phase
                .receive(on: RunLoop.main)
                .sink { [weak self, weak task] phase in
                    guard let self, let task else { return }
                    self.taskPhaseChanged(task, phase)
                    self.rebuildRequests.send()
                }
            let other = task.$bundleId
                .receive(on: RunLoop.main)
                .sink { [weak self] _ in self?.rebuildRequests.send() }
            taskCancellables[task.id] = AnyCancellable { phase.cancel(); other.cancel() }
        }
        rebuildRequests.send()
    }

    private func refreshIfStale() {
        guard lastCheckFinished.map({ Date().timeIntervalSince($0) > 60 }) ?? true else { return }
        Task { await LotsSourceStore.shared.refresh() }
    }

    private func isDarkIcon() -> Bool {
        LCUtils.appGroupUserDefault.bool(forKey: "darkModeIcon") && traitCollection.userInterfaceStyle == .dark
    }

    private func builderInput(_ model: LCAppModel) -> LibraryInstalledInput {
        let info = model.appInfo
        return LibraryInstalledInput(relativeBundlePath: info.relativeBundlePath ?? "",
                                     name: info.displayName() ?? "",
                                     bundleId: info.bundleIdentifier() ?? "",
                                     version: info.version() ?? "",
                                     build: info.lotsBuildVersion,
                                     installed: info.lotsInstalledVersion,
                                     isOpening: model.isAppRunning || model.isSigningInProgress)
    }

    private func builderInput(_ task: LotsInstallTask) -> LibraryTaskInput {
        var updating: String?
        var bundleId = task.bundleId
        var pendingName: String?
        switch task.kind {
        case .update(let model, let app, _):
            updating = model.appInfo.relativeBundlePath
            bundleId = bundleId ?? app.bundleIdentifier
        case .install(let app, _):
            bundleId = bundleId ?? app.bundleIdentifier
        case .file(let url), .remote(let url):
            pendingName = url.deletingPathExtension().lastPathComponent
        }
        let phase: LibraryTaskPhase = switch task.phase {
        case .waiting: .waiting
        case .downloading: .downloading
        case .installing: .installing
        case .finished, .failed, .cancelled: .done
        }
        return LibraryTaskInput(taskID: task.id, updating: updating, bundleId: bundleId, pendingName: pendingName,
                                phase: phase, fraction: task.progress.fractionCompleted)
    }

    private func rebuildNow() {
        let shared = DataManager.shared.model
        let store = LotsSourceStore.shared
        let apps = shared.apps
        models = Dictionary(apps.map { ($0.appInfo.relativeBundlePath ?? "", $0) }, uniquingKeysWith: { first, _ in first })

        let installed = apps.map(builderInput)
        let hidden = Set(shared.hiddenApps.compactMap { $0.appInfo.bundleIdentifier() })
        let sources: [LotsSource]
        if case .ready = store.status { sources = store.sources } else { sources = [] }
        currentSources = sources
        let tasks = LotsInstallQueue.shared.tasks.map(builderInput)
        let showStatus = store.status.isProblem

        let snapshot = LotsLibraryBuilder.build(installed: installed, hiddenBundleIds: hidden, sources: sources,
                                                tasks: tasks, query: query, showStatusRow: showStatus && query.isEmpty)
        let unfiltered = query.isEmpty ? snapshot
            : LotsLibraryBuilder.build(installed: installed, hiddenBundleIds: hidden, sources: sources,
                                       tasks: tasks, query: "", showStatusRow: false)
        totalAppRows = Self.appRowCount(unfiltered)
        apply(snapshot)
    }

    private static func appRowCount(_ snapshot: LibrarySnapshot) -> Int {
        snapshot.sections.filter { $0.section != .status }.reduce(0) { $0 + $1.items.count }
    }

    private func apply(_ new: LibrarySnapshot) {
        let old = current
        let oldIDs = Set(dataSource.snapshot().itemIdentifiers)
        current = new

        var snapshot = NSDiffableDataSourceSnapshot<LibrarySection, LibraryItemID>()
        for (section, items) in new.sections where !items.isEmpty {
            snapshot.appendSections([section])
            snapshot.appendItems(items, toSection: section)
        }
        let changed = snapshot.itemIdentifiers.filter { id in
            guard oldIDs.contains(id) else { return false }
            return id == .status || old.rows[id] != new.rows[id]
        }
        snapshot.reconfigureItems(changed)

        let animate = hasAppliedFirstSnapshot && query.isEmpty
        dataSource.apply(snapshot, animatingDifferences: animate)
        hasAppliedFirstSnapshot = true

        rowsSubject.send(new.rows)
        updateNavigationBar()
        updateBadge()
        updateSearchControllerPresence()
        setNeedsUpdateContentUnavailableConfiguration()
    }

    private func reconfigureAll() {
        guard dataSource != nil else { return }
        var snapshot = dataSource.snapshot()
        snapshot.reconfigureItems(snapshot.itemIdentifiers)
        dataSource.apply(snapshot, animatingDifferences: false)
    }

    private func reconfigure(_ id: LibraryItemID) {
        var snapshot = dataSource.snapshot()
        guard snapshot.indexOfItem(id) != nil else { return }
        snapshot.reconfigureItems([id])
        dataSource.apply(snapshot, animatingDifferences: false)
    }

    // MARK: Card configuration (§2.5, §4.1)

    private func cardConfiguration(for row: LibraryRow) -> LotsAppCardConfiguration {
        var config = LotsAppCardConfiguration()
        config.icon = icon(for: row)
        config.name = row.name
        config.state = row.state

        if let candidate = row.candidate {
            // Update and Install rows describe the new build.
            config.channel = candidate.lots?.channel ?? row.channel
            config.version = candidate.version
            config.build = candidate.buildVersion
            config.buildDate = LotsLibraryBuilder.buildDate(of: candidate)
        } else if row.kind != .pending {
            config.channel = row.channel
            config.version = row.version
            config.build = row.build
            config.buildDate = row.date
        }

        switch row.state {
        case .open: config.notesPreview = nil
        case .opening: config.notesPreview = LotsStrings.statusOpening
        case .waiting: config.notesPreview = LotsStrings.statusWaiting
        case .downloading: config.notesPreview = LotsStrings.statusDownloading
        case .installing: config.notesPreview = LotsStrings.statusInstalling
        case .update, .install: config.notesPreview = Self.notesPreview(row.candidate?.localizedDescription ?? row.notes)
        }

        if row.state.showsProgress, let taskID = row.taskID {
            config.progress = LotsInstallQueue.shared.tasks.first { $0.id == taskID }?.progress
        }

        let id = row.id
        config.primaryAction = { [weak self] in self?.performPrimaryAction(for: id) }
        if row.kind != .pending {
            config.selectAction = { [weak self] in self?.presentReleaseNotes(for: id) }
        }
        config.accessibilityActions = accessibilityActions(for: row)
        return config
    }

    private func hasOwnIcon(_ model: LCAppModel) -> Bool {
        let path = model.appInfo.relativeBundlePath ?? ""
        if let cached = hasOwnIconCache[path] { return cached }
        let value = model.appInfo.lotsHasOwnIcon
        hasOwnIconCache[path] = value
        return value
    }

    /// The app's icon without the system mask and border. LC's `iconIsDarkIcon` bakes in a Home Screen mask
    /// with an inset edge, which looks like a second frame inside the card's own rounded icon view.
    /// Cached in memory and next to LC's own icon cache in the bundle (an update replaces the bundle).
    private func plainIcon(for model: LCAppModel) -> UIImage? {
        let dark = isDarkIcon()
        // Keyed by the LCAppInfo object: an update installs a new bundle and LC makes a new LCAppInfo for it.
        let key = "\(ObjectIdentifier(model.appInfo).hashValue)|\(dark)"
        if let cached = plainIconCache[key] { return cached }
        guard let bundlePath = model.appInfo.bundlePath() else { return model.appInfo.iconIsDarkIcon(dark) }
        let fileURL = URL(fileURLWithPath: bundlePath).appendingPathComponent(dark ? "LotsIconDark.png" : "LotsIconLight.png")
        var image = UIImage(contentsOfFile: fileURL.path)
        if image == nil {
            let generated = UIImage.generateIcon(forBundleURL: URL(fileURLWithPath: bundlePath),
                                                 style: dark ? .Dark : .Light, hasBorder: false)
            if let generated, generated.cgImage != nil, generated.size.width > 0 {
                image = generated
                try? generated.pngData()?.write(to: fileURL, options: .atomic)
            }
        }
        let result = image ?? model.appInfo.iconIsDarkIcon(dark)
        plainIconCache[key] = result
        return result
    }

    private func icon(for row: LibraryRow) -> UIImage? {
        if row.kind == .installed, let model = model(for: row), hasOwnIcon(model) {
            return plainIcon(for: model)
        }
        guard let url = row.iconURL else { return nil }
        if let image = LotsIconCache.shared.cachedImage(for: url) { return image }
        if !loadingIcons.contains(url) {
            loadingIcons.insert(url)
            let id = row.id
            Task { [weak self] in
                let image = await LotsIconCache.shared.image(for: url)
                guard let self else { return }
                self.loadingIcons.remove(url)
                if image != nil { self.reconfigure(id) }
            }
        }
        return nil
    }

    /// First non-empty line of the notes, without a leading list marker (§2.5).
    static func notesPreview(_ notes: String?) -> String? {
        guard let notes else { return nil }
        for raw in notes.split(whereSeparator: \.isNewline) {
            var line = raw.trimmingCharacters(in: .whitespaces)
            for marker in ["- ", "* ", "• "] where line.hasPrefix(marker) {
                line = String(line.dropFirst(marker.count)).trimmingCharacters(in: .whitespaces)
                break
            }
            if !line.isEmpty { return line }
        }
        return nil
    }

    private func configureStatusCell(_ cell: UICollectionViewListCell) {
        var content = UIListContentConfiguration.subtitleCell()
        let status = LotsSourceStore.shared.status
        switch status {
        case .localNetworkDenied:
            content.image = UIImage(systemName: "hand.raised")
            content.text = LotsStrings.statusLocalNetworkTitle
            content.secondaryText = LotsStrings.statusLocalNetworkSecondary
        case .failed(let macName, _):
            content.image = UIImage(systemName: "exclamationmark.triangle")
            content.text = LotsStrings.statusFailedTitle(macName)
            content.secondaryText = LotsStrings.statusPullToRetry
        default:
            content.image = UIImage(systemName: "wifi.exclamationmark")
            content.text = LotsStrings.statusNotFoundTitle
            content.secondaryText = LotsStrings.statusPullToRetry
        }
        content.imageProperties.tintColor = .secondaryLabel
        content.textProperties.numberOfLines = 0
        content.secondaryTextProperties.numberOfLines = 0
        cell.contentConfiguration = content
        cell.accessories = status == .localNetworkDenied ? [.disclosureIndicator()] : []
    }

    // MARK: Navigation bar, badge, search (§2.6, §2.7, §1.2)

    private func updateNavigationBar() {
        navigationItem.subtitle = switch LotsSourceStore.shared.status {
        case .searching: LotsStrings.subtitleSearching
        case .checking: LotsStrings.subtitleChecking
        case .ready(let macName, _): macName
        case .notFound: LotsStrings.subtitleNotFound
        case .localNetworkDenied: LotsStrings.subtitleLocalNetworkDenied
        case .failed(let macName, _): LotsStrings.subtitleFailed(macName)
        }
        navigationItem.rightBarButtonItem = updatableRowIDs().count >= 2 ? updateAllItem : nil
    }

    private func updateBadge() {
        let value = current.updateCount > 0 ? "\(current.updateCount)" : nil
        if let root = tabBarController as? LotsRootViewController {
            root.setLibraryBadge(value)
        } else {
            tabBarController?.tab(forIdentifier: "library")?.badgeValue = value
        }
    }

    private func updateSearchControllerPresence() {
        if totalAppRows > 8 {
            guard navigationItem.searchController == nil else { return }
            navigationItem.preferredSearchBarPlacement = .stacked
            navigationItem.hidesSearchBarWhenScrolling = true
            navigationItem.searchController = searchController
        } else if navigationItem.searchController != nil, !searchController.isActive {
            navigationItem.searchController = nil
        }
    }

    // MARK: Empty and offline states (§2.8)

    private func updateEmptyState(using state: UIContentUnavailableConfigurationState) {
        guard Self.appRowCount(current) == 0 else {
            contentUnavailableConfiguration = nil
            return
        }
        if !query.isEmpty {
            contentUnavailableConfiguration = UIContentUnavailableConfiguration.search()
            return
        }
        let store = LotsSourceStore.shared
        var config: UIContentUnavailableConfiguration
        switch store.status {
        case .searching:
            config = .loading()
            config.text = LotsStrings.emptySearching
        case .checking:
            config = .loading()
            config.text = LotsStrings.emptyChecking
        case .ready:
            config = emptyConfiguration(symbol: "macbook.and.iphone", text: LotsStrings.emptyNoApps,
                                        secondary: LotsStrings.emptyNoAppsSecondary, command: LotsStrings.emptyNoAppsCommand,
                                        button: LotsStrings.emptyLearnMore) { [weak self] in
                self?.present(LotsPushHelpViewController.makeSheet(), animated: true)
            }
        case .notFound:
            config = emptyConfiguration(symbol: "wifi.exclamationmark", text: LotsStrings.emptyNotFound,
                                        secondary: LotsStrings.emptyNotFoundSecondary, command: LotsStrings.emptyNotFoundCommand,
                                        button: LotsStrings.emptyTryAgain) {
                Task { await LotsSourceStore.shared.refresh() }
            }
        case .localNetworkDenied:
            config = emptyConfiguration(symbol: "hand.raised", text: LotsStrings.emptyLocalNetwork,
                                        secondary: LotsStrings.emptyLocalNetworkSecondary, command: nil,
                                        button: LotsStrings.emptyOpenSettings) {
                Self.openSettings()
            }
        case .failed(let macName, let message):
            config = emptyConfiguration(symbol: "exclamationmark.triangle", text: LotsStrings.emptyFailed,
                                        secondary: LotsStrings.emptyFailedSecondary(macName, message), command: nil,
                                        button: LotsStrings.emptyTryAgain) {
                Task { await LotsSourceStore.shared.refresh() }
            }
        }
        contentUnavailableConfiguration = config
    }

    private func emptyConfiguration(symbol: String, text: String, secondary: String, command: String?,
                                    button: String, action: @escaping () -> Void) -> UIContentUnavailableConfiguration {
        var config = UIContentUnavailableConfiguration.empty()
        config.image = UIImage(systemName: symbol)
        config.text = text
        let font = config.secondaryTextProperties.font
        let style = (font.fontDescriptor.object(forKey: .textStyle) as? String).map(UIFont.TextStyle.init(rawValue:)) ?? .body
        // Command spans: bold, in the monospaced design of the same text style (§2.8).
        config.secondaryAttributedText = LotsPushHelpViewController.commandText(
            secondary, command: command, style: style, bold: true,
            color: config.secondaryTextProperties.color, traits: traitCollection)
        config.button = .gray()
        config.button.title = button
        config.buttonProperties.primaryAction = UIAction { _ in action() }
        return config
    }

    private static func openSettings() {
        if let url = URL(string: UIApplication.openSettingsURLString) {
            UIApplication.shared.open(url)
        }
    }

    // MARK: Lookups used by the release notes sheet

    func model(for row: LibraryRow) -> LCAppModel? {
        guard case .installed(let path) = row.id else { return nil }
        return models[path]
    }

    /// The row for `id`, or for an Available row that has since been installed, the installed row.
    func currentRow(following id: LibraryItemID) -> LibraryRow? {
        if let row = current.rows[id] { return row }
        if case .available(let bundleId) = id {
            return current.rows.values.first { $0.kind == .installed && $0.bundleId == bundleId }
        }
        return nil
    }

    /// Title of the row's primary action for the sheet's trailing item; nil while busy (§3.3).
    func primaryActionTitle(for row: LibraryRow) -> String? {
        switch row.state {
        case .open: return LotsStrings.open
        case .update: return LotsStrings.update
        case .install: return LotsStrings.install
        default: return nil
        }
    }

    // MARK: Actions

    func performPrimaryAction(for id: LibraryItemID) {
        guard let row = currentRow(following: id) else { return }
        switch row.state {
        case .open:
            if let model = model(for: row) { LotsAppActions.shared.open(model) }
        case .update:
            startUpdate(row, batchID: nil)
        case .install:
            startInstall(row)
        case .downloading:
            stop(row)
        case .opening, .waiting, .installing:
            break
        }
    }

    private func manifestApp(bundleId: String?, containing version: LotsVersion?) -> LotsApp? {
        guard let bundleId else { return nil }
        let apps = LotsSourceStore.shared.sources.compactMap { $0.app(bundleIdentifier: bundleId) }
        if let version, let app = apps.first(where: { $0.versions.contains(version) }) { return app }
        return apps.first
    }

    /// True when it enqueued. Shows A4 instead when the app is open in a multitask window (§4.2).
    @discardableResult
    private func startUpdate(_ row: LibraryRow, batchID: UUID?, alertIfInUse: Bool = true) -> LotsInstallTask? {
        guard let model = model(for: row), let candidate = row.candidate,
              let app = manifestApp(bundleId: row.bundleId, containing: candidate) else { return nil }
        return enqueue(.update(model, app, candidate), batchID: batchID, alertIfInUse: alertIfInUse)
    }

    private func startInstall(_ row: LibraryRow) {
        guard let candidate = row.candidate,
              let app = manifestApp(bundleId: row.bundleId, containing: candidate) else { return }
        enqueue(.install(app, candidate), batchID: nil)
    }

    @discardableResult
    private func enqueue(_ kind: LotsInstallTask.Kind, batchID: UUID?, alertIfInUse: Bool = true) -> LotsInstallTask? {
        if case .update(let model, _, _) = kind, Self.isInUse(model) {
            if alertIfInUse { showInUseAlert(model) }
            return nil
        }
        return LotsInstallQueue.shared.enqueue(kind, batchID: batchID)
    }

    private static func isInUse(_ model: LCAppModel) -> Bool {
        guard let folder = model.uiSelectedContainer?.folderName else { return false }
        return MultitaskManager.isUsing(container: folder)
    }

    private func showInUseAlert(_ model: LCAppModel) {
        let name = model.appInfo.displayName() ?? ""
        showAlert(title: LotsStrings.alertCloseToUpdateTitle(name), message: LotsStrings.alertCloseToUpdateMessage(name))
    }

    private func stop(_ row: LibraryRow) {
        guard let taskID = row.taskID else { return }
        LotsInstallQueue.shared.tasks.first { $0.id == taskID }?.cancel()
    }

    private func updatableRowIDs() -> [LibraryItemID] {
        let updates = current.sections.first { $0.section == .updates }?.items ?? []
        return updates.filter { current.rows[$0]?.state == .update }
    }

    private func updateAllTapped() {
        let batchID = UUID()
        var enqueued = Set<UUID>()
        var firstInUse: LCAppModel?
        for id in updatableRowIDs() {   // already in name order (§2.3)
            guard let row = current.rows[id] else { continue }
            if let model = model(for: row), Self.isInUse(model) {
                firstInUse = firstInUse ?? model
                continue
            }
            if let task = startUpdate(row, batchID: batchID, alertIfInUse: false) { enqueued.insert(task.id) }
        }
        if !enqueued.isEmpty { batches[batchID] = Batch(pending: enqueued) }
        if let firstInUse { showInUseAlert(firstInUse) }
    }

    private func presentReleaseNotes(for id: LibraryItemID) {
        guard let row = currentRow(following: id), row.kind != .pending else { return }
        present(LotsReleaseNotesViewController.makeSheet(row: row, library: self), animated: true)
    }

    // MARK: Context menu and custom actions (§3.2, §2.10)

    private func menuGroups(for row: LibraryRow) -> [[RowAction]] {
        let id = row.id
        let releaseNotes = RowAction(title: LotsStrings.menuReleaseNotes, symbol: "doc.text") { [weak self] in
            self?.presentReleaseNotes(for: id)
        }
        if row.state.isTaskBusy {
            var groups: [[RowAction]] = []
            if case .downloading = row.state {
                groups.append([RowAction(title: LotsStrings.stopDownload, symbol: "stop.circle") { [weak self] in
                    self?.performPrimaryAction(for: id)
                }])
            }
            groups.append([releaseNotes])
            return groups
        }

        let model = model(for: row)
        var a: [RowAction] = []
        if row.state == .update {
            a.append(RowAction(title: LotsStrings.menuUpdate, symbol: "arrow.down.circle") { [weak self] in
                self?.performPrimaryAction(for: id)
            })
        }
        if row.state == .install {
            a.append(RowAction(title: LotsStrings.menuInstall, symbol: "arrow.down.circle") { [weak self] in
                self?.performPrimaryAction(for: id)
            })
        }
        if let model, row.state != .opening {
            a.append(RowAction(title: LotsStrings.menuOpen, symbol: "arrow.up.forward.app") {
                LotsAppActions.shared.open(model)
            })
        }

        var b = [releaseNotes]
        var c: [RowAction] = []
        if let model {
            b.append(RowAction(title: LotsStrings.menuAddToHomeScreen, symbol: "plus.app") {
                LotsAppActions.shared.addToHomeScreen(model)
            })
            b.append(RowAction(title: LotsStrings.menuAppSettings, symbol: "gearshape") {
                LotsAppActions.shared.showSettings(model)
            })
            if !model.uiIsShared, row.state != .opening {
                c.append(RowAction(title: LotsStrings.menuDeleteApp, symbol: "trash", destructive: true) {
                    LotsAppActions.shared.delete(model)
                })
            }
        }
        return [a, b, c].filter { !$0.isEmpty }
    }

    private func primaryRowAction(for row: LibraryRow) -> RowAction? {
        let id = row.id
        let run: () -> Void = { [weak self] in self?.performPrimaryAction(for: id) }
        switch row.state {
        case .open: return RowAction(title: LotsStrings.menuOpen, symbol: "arrow.up.forward.app", handler: run)
        case .update: return RowAction(title: LotsStrings.menuUpdate, symbol: "arrow.down.circle", handler: run)
        case .install: return RowAction(title: LotsStrings.menuInstall, symbol: "arrow.down.circle", handler: run)
        case .downloading: return RowAction(title: LotsStrings.stopDownload, symbol: "stop.circle", handler: run)
        case .opening, .waiting, .installing: return nil
        }
    }

    /// The primary action first, then the context menu items in order (a duplicate of the primary is dropped).
    private func accessibilityActions(for row: LibraryRow) -> [UIAccessibilityCustomAction] {
        let primary = primaryRowAction(for: row)
        var actions = primary.map { [$0] } ?? []
        if row.kind != .pending {
            actions += menuGroups(for: row).flatMap { $0 }.filter { $0.title != primary?.title }
        }
        return actions.map { action in
            UIAccessibilityCustomAction(name: action.title, image: UIImage(systemName: action.symbol)) { _ in
                action.handler()
                return true
            }
        }
    }

    private func swipeActions(at indexPath: IndexPath) -> UISwipeActionsConfiguration? {
        guard let id = dataSource.itemIdentifier(for: indexPath), let row = current.rows[id],
              row.kind == .installed, !row.state.isTaskBusy, row.state != .opening,
              let model = model(for: row), !model.uiIsShared else { return nil }
        let delete = UIContextualAction(style: .destructive, title: LotsStrings.swipeDelete) { _, _, completion in
            LotsAppActions.shared.delete(model)   // shows the confirmation; the row leaves via the model update
            completion(false)
        }
        delete.image = UIImage(systemName: "trash")
        return UISwipeActionsConfiguration(actions: [delete])
    }

    // MARK: Install outcomes (§4.3)

    private func taskName(_ task: LotsInstallTask) -> String {
        switch task.kind {
        case .update(let model, _, _): return model.appInfo.displayName() ?? ""
        case .install(let app, _): return app.name
        case .file(let url), .remote(let url):
            return task.resultModel?.appInfo.displayName() ?? url.deletingPathExtension().lastPathComponent
        }
    }

    private func taskPhaseChanged(_ task: LotsInstallTask, _ phase: LotsInstallTask.Phase) {
        let isUpdate: Bool
        if case .update = task.kind { isUpdate = true } else { isUpdate = false }
        let batchID = task.batchID.flatMap { batches[$0] != nil ? $0 : nil }

        switch phase {
        case .waiting, .downloading:
            return
        case .installing:
            feedback?.prepare()
            return
        case .finished, .failed, .cancelled:
            guard handledTasks.insert(task.id).inserted else { return }
        }

        let name = taskName(task)
        switch phase {
        case .finished(let warning):
            let warning = warning?.trimmingCharacters(in: .whitespacesAndNewlines)
            let hasWarning = warning?.isEmpty == false
            if batchID == nil { feedback?.notificationOccurred(hasWarning ? .warning : .success) }
            UIAccessibility.post(notification: .announcement,
                                 argument: isUpdate ? LotsStrings.announceUpdated(name) : LotsStrings.announceInstalled(name))
            if hasWarning, let warning {
                showAlert(title: LotsStrings.alertWarningTitle(name), message: warning)
            }
        case .failed(let message):
            if let batchID {
                batches[batchID]?.failed.append((name, task.kind))
            } else {
                feedback?.notificationOccurred(.error)
                let kind = task.kind
                let alert = UIAlertController(
                    title: isUpdate ? LotsStrings.alertUpdateFailedTitle(name) : LotsStrings.alertInstallFailedTitle(name),
                    message: message, preferredStyle: .alert)
                alert.addAction(alertAction(LotsStrings.tryAgain, style: .default) { [weak self] in
                    self?.enqueue(kind, batchID: nil)
                })
                alert.addAction(alertAction(LotsStrings.ok, style: .cancel))
                enqueueAlert(alert)
            }
        default:
            break   // cancelled: back to update/install, no alert
        }

        LotsInstallQueue.shared.acknowledge(task)
        if let batchID { finishBatchTask(task.id, batchID: batchID) }
    }

    private func finishBatchTask(_ taskID: UUID, batchID: UUID) {
        guard var batch = batches[batchID] else { return }
        batch.pending.remove(taskID)
        batches[batchID] = batch
        guard batch.pending.isEmpty else { return }
        batches[batchID] = nil

        feedback?.notificationOccurred(batch.failed.isEmpty ? .success : .error)
        guard !batch.failed.isEmpty else { return }
        let names = ListFormatter.localizedString(byJoining: batch.failed.map(\.name))
        let alert = UIAlertController(title: LotsStrings.alertBatchFailedTitle(batch.failed.count),
                                      message: LotsStrings.alertBatchFailedMessage(names), preferredStyle: .alert)
        let kinds = batch.failed.map(\.kind)
        alert.addAction(alertAction(LotsStrings.tryAgain, style: .default) { [weak self] in
            guard let self else { return }
            let retryID = UUID()
            var enqueued = Set<UUID>()
            for kind in kinds {
                if let task = self.enqueue(kind, batchID: retryID) { enqueued.insert(task.id) }
            }
            if !enqueued.isEmpty { self.batches[retryID] = Batch(pending: enqueued) }
        })
        alert.addAction(alertAction(LotsStrings.ok, style: .cancel))
        enqueueAlert(alert)
    }
}

// MARK: - UICollectionViewDelegate

extension LotsLibraryViewController: UICollectionViewDelegate {
    func collectionView(_ collectionView: UICollectionView, shouldSelectItemAt indexPath: IndexPath) -> Bool {
        guard #available(iOS 26.0, *) else { return false }
        switch dataSource.itemIdentifier(for: indexPath) {
        case .status: return LotsSourceStore.shared.status == .localNetworkDenied
        case .pending, nil: return false
        default: return true
        }
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: true)
        guard #available(iOS 26.0, *), let id = dataSource.itemIdentifier(for: indexPath) else { return }
        switch id {
        case .status:
            if LotsSourceStore.shared.status == .localNetworkDenied { Self.openSettings() }
        case .installed, .available:
            presentReleaseNotes(for: id)
        case .pending:
            break
        }
    }

    func collectionView(_ collectionView: UICollectionView, contextMenuConfigurationForItemsAt indexPaths: [IndexPath],
                        point: CGPoint) -> UIContextMenuConfiguration? {
        guard #available(iOS 26.0, *), indexPaths.count == 1, let id = dataSource.itemIdentifier(for: indexPaths[0]),
              let row = current.rows[id], id != .status, row.kind != .pending else { return nil }
        return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] _ in
            guard let self else { return nil }
            let sections = self.menuGroups(for: row).map { group in
                UIMenu(options: .displayInline, children: group.map { action in
                    UIAction(title: action.title, image: UIImage(systemName: action.symbol),
                             attributes: action.destructive ? .destructive : []) { _ in action.handler() }
                })
            }
            return UIMenu(children: sections)
        }
    }
}

// MARK: - Search (§2.7)

extension LotsLibraryViewController: UISearchResultsUpdating, UISearchControllerDelegate {
    func updateSearchResults(for searchController: UISearchController) {
        guard #available(iOS 26.0, *) else { return }
        let text = (searchController.searchBar.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard text != query else { return }
        query = text
        rebuildRequests.send()
    }

    func didDismissSearchController(_ searchController: UISearchController) {
        if #available(iOS 26.0, *) { updateSearchControllerPresence() }
    }
}
