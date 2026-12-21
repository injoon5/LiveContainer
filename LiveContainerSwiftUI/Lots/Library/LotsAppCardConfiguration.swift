//
//  LotsAppCardConfiguration.swift
//  Lots: the Library card, a content configuration for UICollectionViewListCell
//  (docs/design/library.md §2.5, §2.10, §4.1). The cell keeps its system list background.
//

import UIKit

@available(iOS 26.0, *)
struct LotsAppCardConfiguration: UIContentConfiguration, Hashable {
    var icon: UIImage?
    var name: String = ""
    var channel: LotsVersionInfo.Channel?
    /// Nil for pending rows (their VoiceOver value is the state only).
    var version: String?
    var build: String?
    var buildDate: Date?
    var notesPreview: String?
    var state: CardState = .open
    var progress: Progress?

    // Not part of == / hash.
    var primaryAction: (() -> Void)?
    /// Same as a row tap (VoiceOver double-tap).
    var selectAction: (() -> Void)?
    var accessibilityActions: [UIAccessibilityCustomAction] = []

    static func == (a: Self, b: Self) -> Bool {
        a.icon === b.icon && a.name == b.name && a.channel == b.channel && a.version == b.version
            && a.build == b.build && a.buildDate == b.buildDate && a.notesPreview == b.notesPreview
            && a.state == b.state && a.progress.map(ObjectIdentifier.init) == b.progress.map(ObjectIdentifier.init)
    }

    func hash(into h: inout Hasher) {
        h.combine(icon.map(ObjectIdentifier.init))
        h.combine(name); h.combine(channel); h.combine(version); h.combine(build)
        h.combine(buildDate); h.combine(notesPreview); h.combine(state)
        h.combine(progress.map(ObjectIdentifier.init))
    }

    func makeContentView() -> UIView & UIContentView { LotsAppCardContentView(configuration: self) }
    func updated(for state: UIConfigurationState) -> Self { self }

    // MARK: Shared text helpers (also used by the release notes sheet)

    /// Short form for the card's meta line: "41s ago", "2h ago", "6mo ago".
    static let relativeFormatter: RelativeDateTimeFormatter = {
        let f = RelativeDateTimeFormatter()
        f.unitsStyle = .abbreviated
        f.dateTimeStyle = .numeric
        return f
    }()

    /// Spoken form for VoiceOver: "2 hours ago".
    static let spokenRelativeFormatter: RelativeDateTimeFormatter = {
        let f = RelativeDateTimeFormatter()
        f.unitsStyle = .full
        f.dateTimeStyle = .named
        return f
    }()

    static func relative(_ date: Date) -> String {
        relativeFormatter.localizedString(for: date, relativeTo: Date())
    }

    static func spokenRelative(_ date: Date) -> String {
        spokenRelativeFormatter.localizedString(for: date, relativeTo: Date())
    }

    /// The §4.1 VoiceOver state value.
    var stateValue: String {
        switch state {
        case .open: return LotsStrings.a11yInstalled
        case .opening: return LotsStrings.a11yOpening
        case .update: return LotsStrings.a11yUpdateAvailable
        case .install: return LotsStrings.a11yNotInstalled
        case .waiting: return LotsStrings.a11yWaiting
        case .downloading(let f): return LotsStrings.a11yDownloading(percent(f))
        case .installing(let f): return LotsStrings.a11yInstalling(percent(f))
        }
    }

    private func percent(_ fallback: Double) -> String {
        (progress?.fractionCompleted ?? fallback).formatted(.percent.precision(.fractionLength(0)))
    }

    var accessibilityValueText: String {
        var parts: [String] = []
        switch channel {
        case .dev: parts.append(LotsStrings.a11yDevBuild)
        case .release: parts.append(LotsStrings.a11yReleaseBuild)
        case nil: break
        }
        if let version, !version.isEmpty { parts.append(LotsStrings.a11yVersion(version)) }
        if let buildDate { parts.append(Self.spokenRelative(buildDate)) }
        parts.append(stateValue)
        return parts.joined(separator: ", ")
    }
}

extension CardState {
    /// Waiting, downloading or installing (a task owns the row).
    var isTaskBusy: Bool {
        switch self {
        case .waiting, .downloading, .installing: return true
        default: return false
        }
    }

    var showsProgress: Bool {
        switch self {
        case .downloading, .installing: return true
        default: return false
        }
    }
}

@available(iOS 26.0, *)
final class LotsAppCardContentView: UIView, UIContentView {
    /// Exposed so the cell can align its separator with the text column (§2.5).
    let textStack = UIStackView()

    private let rootStack = UIStackView()
    private let iconView = UIImageView()
    private let nameLabel = UILabel()
    private let metaLabel = UILabel()
    private let notesLabel = UILabel()
    private let progressView = UIProgressView(progressViewStyle: .default)
    private let button = UIButton(configuration: .gray())

    private var applied: LotsAppCardConfiguration
    private var accessibilityTextWidth: NSLayoutConstraint!
    private var separatorConstraint: NSLayoutConstraint?
    private weak var separatorCell: UICollectionViewListCell?

    var configuration: UIContentConfiguration {
        get { applied }
        set {
            guard let new = newValue as? LotsAppCardConfiguration else { return }
            apply(new)
        }
    }

    init(configuration: LotsAppCardConfiguration) {
        applied = configuration
        super.init(frame: .zero)
        setUpViews()
        apply(configuration, force: true)
        updateLayoutForSizeCategory()
        updateIconBorder()

        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (view: LotsAppCardContentView, _) in
            view.updateLayoutForSizeCategory()
            view.metaLabel.attributedText = view.makeMetaText()
            view.button.setNeedsUpdateConfiguration()
        }
        registerForTraitChanges([UITraitUserInterfaceStyle.self, UITraitAccessibilityContrast.self, UITraitDisplayScale.self]) {
            (view: LotsAppCardContentView, _) in
            view.updateIconBorder()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    // MARK: Setup

    private func setUpViews() {
        isAccessibilityElement = true
        accessibilityTraits = .button

        iconView.contentMode = .scaleAspectFill
        iconView.clipsToBounds = true
        iconView.layer.cornerRadius = 13.5
        iconView.layer.cornerCurve = .continuous
        iconView.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            iconView.widthAnchor.constraint(equalToConstant: 60),
            iconView.heightAnchor.constraint(equalToConstant: 60),
        ])

        for (label, style, color) in [(nameLabel, UIFont.TextStyle.headline, UIColor.label),
                                      (metaLabel, .subheadline, .secondaryLabel),
                                      (notesLabel, .footnote, .secondaryLabel)] {
            label.font = UIFont.preferredFont(forTextStyle: style)
            label.textColor = color
            label.adjustsFontForContentSizeCategory = true
            label.numberOfLines = 0
        }

        textStack.axis = .vertical
        textStack.alignment = .fill
        textStack.spacing = 2
        [nameLabel, metaLabel, notesLabel, progressView].forEach(textStack.addArrangedSubview)
        textStack.setCustomSpacing(6, after: notesLabel)

        button.isAccessibilityElement = false
        button.setContentHuggingPriority(.required, for: .horizontal)
        button.setContentCompressionResistancePriority(.required, for: .horizontal)
        button.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            button.heightAnchor.constraint(greaterThanOrEqualToConstant: 44),
            button.widthAnchor.constraint(greaterThanOrEqualToConstant: 72),
        ])
        button.configurationUpdateHandler = { [weak self] button in
            guard let self else { return }
            button.configuration = Self.buttonConfiguration(for: self.applied.state)
            button.isUserInteractionEnabled = Self.buttonIsInteractive(self.applied.state)
        }
        button.addAction(UIAction { [weak self] _ in self?.applied.primaryAction?() }, for: .primaryActionTriggered)

        rootStack.addArrangedSubview(iconView)
        rootStack.addArrangedSubview(textStack)
        rootStack.addArrangedSubview(button)
        rootStack.setCustomSpacing(8, after: textStack)
        rootStack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(rootStack)

        // 10 pt top/bottom; leading/trailing come from the cell (system list margins).
        preservesSuperviewLayoutMargins = true
        directionalLayoutMargins = NSDirectionalEdgeInsets(top: 10, leading: 0, bottom: 10, trailing: 0)
        let guide = layoutMarginsGuide
        NSLayoutConstraint.activate([
            rootStack.leadingAnchor.constraint(equalTo: guide.leadingAnchor),
            rootStack.trailingAnchor.constraint(equalTo: guide.trailingAnchor),
            rootStack.topAnchor.constraint(equalTo: guide.topAnchor),
            rootStack.bottomAnchor.constraint(equalTo: guide.bottomAnchor),
        ])
        accessibilityTextWidth = textStack.widthAnchor.constraint(equalTo: rootStack.widthAnchor)
    }

    /// Aligns the cell separator with the text column (deactivated at accessibility sizes).
    func attachSeparator(to cell: UICollectionViewListCell) {
        guard separatorCell !== cell else { return }
        separatorConstraint?.isActive = false
        separatorCell = cell
        separatorConstraint = cell.separatorLayoutGuide.leadingAnchor.constraint(equalTo: textStack.leadingAnchor)
        separatorConstraint?.isActive = !traitCollection.preferredContentSizeCategory.isAccessibilityCategory
    }

    // MARK: Apply

    private func apply(_ new: LotsAppCardConfiguration, force: Bool = false) {
        let old = applied
        applied = new
        guard force || old != new else { return }

        iconView.image = new.icon
        iconView.backgroundColor = new.icon == nil ? .systemGray5 : nil

        nameLabel.text = new.name
        metaLabel.attributedText = makeMetaText()
        metaLabel.isHidden = metaLabel.attributedText?.length ?? 0 == 0

        notesLabel.text = new.notesPreview
        notesLabel.isHidden = new.notesPreview == nil

        if force || old.progress !== new.progress {
            progressView.observedProgress = new.progress
        }
        progressView.isHidden = !new.state.showsProgress || new.progress == nil

        if force || old.state != new.state {
            button.setNeedsUpdateConfiguration()
        }
    }

    private func updateLayoutForSizeCategory() {
        let isAX = traitCollection.preferredContentSizeCategory.isAccessibilityCategory
        if isAX {
            rootStack.axis = .vertical
            rootStack.alignment = .leading
            rootStack.spacing = 8
            notesLabel.numberOfLines = 0
            notesLabel.lineBreakMode = .byWordWrapping
        } else {
            rootStack.axis = .horizontal
            rootStack.alignment = .center
            rootStack.spacing = 12
            notesLabel.numberOfLines = 2
            notesLabel.lineBreakMode = .byTruncatingTail
        }
        accessibilityTextWidth.isActive = isAX
        separatorConstraint?.isActive = !isAX
    }

    private func updateIconBorder() {
        iconView.layer.borderWidth = 1 / max(traitCollection.displayScale, 1)
        iconView.layer.borderColor = UIColor.separator.resolvedColor(with: traitCollection).cgColor
    }

    // MARK: Meta line

    /// `[badge word version] · date` (§2.5). Rebuilt on apply and on content-size changes so the symbol rescales.
    /// Spaces inside a segment are no-break spaces, so the line can break only after a "·".
    private func makeMetaText() -> NSAttributedString {
        let font = UIFont.preferredFont(forTextStyle: .subheadline, compatibleWith: traitCollection)
        let base: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: UIColor.secondaryLabel]
        let nbsp = "\u{00A0}"
        func unbreakable(_ s: String) -> String { s.replacingOccurrences(of: " ", with: nbsp) }

        var segments: [NSAttributedString] = []
        let version = applied.version ?? ""

        if let channel = applied.channel {
            let (symbol, color, word): (String, UIColor, String) = switch channel {
            case .dev: ("hammer.fill", .systemOrange, LotsStrings.badgeDev)
            case .release: ("tag.fill", .systemGreen, LotsStrings.badgeRelease)
            }
            let segment = NSMutableAttributedString()
            let symbolConfig = UIImage.SymbolConfiguration(textStyle: .subheadline, scale: .small)
                .applying(UIImage.SymbolConfiguration(font: font, scale: .small))
            if let image = UIImage(systemName: symbol, withConfiguration: symbolConfig)?.withRenderingMode(.alwaysTemplate) {
                let attachment = NSMutableAttributedString(attachment: NSTextAttachment(image: image))
                attachment.addAttributes([.font: font, .foregroundColor: color], range: NSRange(location: 0, length: attachment.length))
                segment.append(attachment)
                segment.append(NSAttributedString(string: nbsp, attributes: base))
            }
            var words = unbreakable(word)
            if !version.isEmpty { words += nbsp + unbreakable(version) }
            segment.append(NSAttributedString(string: words, attributes: base))
            segments.append(segment)
        } else if !version.isEmpty {
            segments.append(NSAttributedString(string: unbreakable(version), attributes: base))
        }

        if let buildDate = applied.buildDate {
            segments.append(NSAttributedString(string: unbreakable(LotsAppCardConfiguration.relative(buildDate)), attributes: base))
        }

        let text = NSMutableAttributedString()
        for (index, segment) in segments.enumerated() {
            if index > 0 { text.append(NSAttributedString(string: nbsp + "· ", attributes: base)) }
            text.append(segment)
        }
        return text
    }

    // MARK: Button (§2.5 table)

    static func buttonIsInteractive(_ state: CardState) -> Bool {
        switch state {
        case .opening, .waiting, .installing: return false
        default: return true
        }
    }

    static func buttonConfiguration(for state: CardState) -> UIButton.Configuration {
        var config: UIButton.Configuration
        switch state {
        case .open:
            config = .gray()
            config.title = LotsStrings.open
        case .update:
            config = .filled()
            config.title = LotsStrings.update
        case .install:
            config = .tinted()
            config.title = LotsStrings.install
        case .opening, .waiting, .installing:
            config = .gray()
            config.showsActivityIndicator = true
        case .downloading:
            config = .gray()
            config.image = UIImage(systemName: "stop.fill")
            config.preferredSymbolConfigurationForImage = UIImage.SymbolConfiguration(textStyle: .subheadline, scale: .small)
        }
        config.cornerStyle = .capsule
        config.buttonSize = .medium
        config.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var out = incoming
            let base = UIFont.preferredFont(forTextStyle: .subheadline)
            if let bold = base.fontDescriptor.withSymbolicTraits(.traitBold) {
                out.font = UIFont(descriptor: bold, size: 0)
            } else {
                out.font = base
            }
            return out
        }
        config.titleLineBreakMode = .byTruncatingTail   // one line, so the intrinsic width is the full title
        return config
    }

    // MARK: VoiceOver (§2.10): one element per card

    override var accessibilityLabel: String? {
        get { applied.name }
        set {}
    }

    override var accessibilityValue: String? {
        get { applied.accessibilityValueText }
        set {}
    }

    override var accessibilityCustomActions: [UIAccessibilityCustomAction]? {
        get { applied.accessibilityActions }
        set {}
    }

    override func accessibilityActivate() -> Bool {
        guard let select = applied.selectAction else { return false }
        select()
        return true
    }
}
