#if canImport(UIKit) && os(iOS) && canImport(UniformTypeIdentifiers)
import UIKit
import UniformTypeIdentifiers
import CoreContracts
import BudgelyCaptureAI
import BudgelyCaptureIntents

/// Lightweight, privacy-first iOS Share Extension view controller forwarding shared text,
/// bank/e-wallet alerts, and CSV/text statements through `AppGroupShortcutsBridge`.
///
/// Design invariants:
/// - Zero external network uploads and zero background notification scraping.
/// - Enforces authenticated App Group session (`activeUserID`), `SensitiveTextRedactor` masking,
///   and `±300s` cross-invocation deduplication inside `shortcuts_staging_queue.json`.
/// - Defers heavy image OCR to the main Budgely app (on-device `VisionKit`) to respect the
///   Share Extension's strict memory ceiling.
@objc(ShareExtensionViewController)
final class ShareExtensionViewController: UIViewController {
    private enum ShareResultState {
        case loading
        case success(title: String, detail: String, isDuplicate: Bool)
        case info(title: String, detail: String)
        case warning(title: String, detail: String)
        case failure(title: String, detail: String)
    }

    private enum ExtractedPayload: Sendable {
        case text(String)
        case imageDeferredToMainApp
        case unsupported
    }

    private let bridge = AppGroupShortcutsBridge()
    private var hasStartedProcessing = false

    private let cardView = UIView()
    private let iconView = UIImageView()
    private let activityIndicator = UIActivityIndicatorView(style: .medium)
    private let titleLabel = UILabel()
    private let detailLabel = UILabel()
    private let closeButton = UIButton(type: .system)

    override func viewDidLoad() {
        super.viewDidLoad()
        configureUI()
        applyState(.loading)
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        guard !hasStartedProcessing else { return }
        hasStartedProcessing = true
        Task { [weak self] in
            await self?.processSharedItems()
        }
    }

    // MARK: - UI Setup

    private func configureUI() {
        view.backgroundColor = UIColor.black.withAlphaComponent(0.35)

        cardView.translatesAutoresizingMaskIntoConstraints = false
        cardView.backgroundColor = .secondarySystemBackground
        cardView.layer.cornerRadius = 20
        cardView.layer.cornerCurve = .continuous
        cardView.accessibilityIdentifier = "budgely.share.card"

        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconView.contentMode = .scaleAspectFit
        iconView.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 32, weight: .semibold)
        iconView.isHidden = true

        activityIndicator.translatesAutoresizingMaskIntoConstraints = false
        activityIndicator.hidesWhenStopped = true

        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.font = UIFont.preferredFont(forTextStyle: .headline)
        titleLabel.adjustsFontForContentSizeCategory = true
        titleLabel.textColor = .label
        titleLabel.textAlignment = .center
        titleLabel.numberOfLines = 0

        detailLabel.translatesAutoresizingMaskIntoConstraints = false
        detailLabel.font = UIFont.preferredFont(forTextStyle: .subheadline)
        detailLabel.adjustsFontForContentSizeCategory = true
        detailLabel.textColor = .secondaryLabel
        detailLabel.textAlignment = .center
        detailLabel.numberOfLines = 0

        var buttonConfig = UIButton.Configuration.filled()
        buttonConfig.title = "Selesai"
        buttonConfig.cornerStyle = .medium
        buttonConfig.baseBackgroundColor = .systemBlue
        buttonConfig.baseForegroundColor = .white
        closeButton.configuration = buttonConfig
        closeButton.translatesAutoresizingMaskIntoConstraints = false
        closeButton.accessibilityIdentifier = "budgely.share.closeButton"
        closeButton.addTarget(self, action: #selector(handleClose), for: .touchUpInside)

        let stack = UIStackView(arrangedSubviews: [activityIndicator, iconView, titleLabel, detailLabel, closeButton])
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.axis = .vertical
        stack.alignment = .fill
        stack.spacing = 14

        iconView.heightAnchor.constraint(equalToConstant: 40).isActive = true
        closeButton.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true

        view.addSubview(cardView)
        cardView.addSubview(stack)

        NSLayoutConstraint.activate([
            cardView.leadingAnchor.constraint(greaterThanOrEqualTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 24),
            cardView.trailingAnchor.constraint(lessThanOrEqualTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -24),
            cardView.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            cardView.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            cardView.widthAnchor.constraint(lessThanOrEqualToConstant: 360),
            cardView.widthAnchor.constraint(greaterThanOrEqualToConstant: 260),

            stack.topAnchor.constraint(equalTo: cardView.topAnchor, constant: 24),
            stack.leadingAnchor.constraint(equalTo: cardView.leadingAnchor, constant: 20),
            stack.trailingAnchor.constraint(equalTo: cardView.trailingAnchor, constant: -20),
            stack.bottomAnchor.constraint(equalTo: cardView.bottomAnchor, constant: -20),
        ])
    }

    @MainActor
    private func applyState(_ state: ShareResultState) {
        switch state {
        case .loading:
            activityIndicator.startAnimating()
            iconView.isHidden = true
            titleLabel.text = "Memproses ke Budgely…"
            detailLabel.text = "Menyaring informasi sensitif dan menyimpan ke Antrean Tinjauan secara lokal."
            closeButton.isEnabled = false

        case .success(let title, let detail, let isDuplicate):
            activityIndicator.stopAnimating()
            iconView.isHidden = false
            iconView.image = UIImage(systemName: isDuplicate ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
            iconView.tintColor = isDuplicate ? .systemOrange : .systemGreen
            titleLabel.text = title
            detailLabel.text = detail
            closeButton.isEnabled = true

        case .info(let title, let detail):
            activityIndicator.stopAnimating()
            iconView.isHidden = false
            iconView.image = UIImage(systemName: "doc.viewfinder.fill")
            iconView.tintColor = .systemBlue
            titleLabel.text = title
            detailLabel.text = detail
            closeButton.isEnabled = true

        case .warning(let title, let detail):
            activityIndicator.stopAnimating()
            iconView.isHidden = false
            iconView.image = UIImage(systemName: "person.crop.circle.badge.exclamationmark")
            iconView.tintColor = .systemOrange
            titleLabel.text = title
            detailLabel.text = detail
            closeButton.isEnabled = true

        case .failure(let title, let detail):
            activityIndicator.stopAnimating()
            iconView.isHidden = false
            iconView.image = UIImage(systemName: "xmark.octagon.fill")
            iconView.tintColor = .systemRed
            titleLabel.text = title
            detailLabel.text = detail
            closeButton.isEnabled = true
        }
    }

    // MARK: - Payload Extraction & Ingestion

    private func processSharedItems() async {
        let payload = await extractPayload()
        switch payload {
        case .imageDeferredToMainApp:
            applyState(
                .info(
                    title: "OCR Gambar di Aplikasi Utama",
                    detail: "Untuk menjaga privasi dan efisiensi memori perangkat, pemindaian struk gambar dengan VisionKit dijalankan langsung di aplikasi utama Budgely. Buka Budgely lalu pilih Pindai Struk dari Galeri."
                )
            )

        case .unsupported:
            applyState(
                .failure(
                    title: "Format Tidak Didukung",
                    detail: "Bagikan teks notifikasi bank/e-wallet, berkas CSV/teks mutasi, atau tautan transaksi ke Budgely."
                )
            )

        case .text(let sharedText):
            do {
                let draft = try await bridge.ingestAlertText(sharedText)
                let formatted = Money(amountMinor: draft.amountMinor, currency: draft.currency).formattedPlain
                let isDuplicate = draft.status == .possibleDuplicate
                let title = isDuplicate ? "Kemungkinan Duplikat" : "Tercatat di Antrean Tinjauan"
                let detail = isDuplicate
                    ? "\(draft.merchant) (\(formatted)) menyerupai transaksi lain dalam ±5 menit. Buka Budgely untuk meninjau."
                    : "\(draft.merchant) sebesar \(formatted) telah diamankan ke Antrean Tinjauan Budgely."
                applyState(.success(title: title, detail: detail, isDuplicate: isDuplicate))
            } catch CaptureError.missingAccount {
                applyState(
                    .warning(
                        title: "Masuk Terlebih Dahulu",
                        detail: "Silakan buka aplikasi Budgely dan masuk ke akun Anda agar data dapat disimpan ke Antrean Tinjauan."
                    )
                )
            } catch CaptureError.emptyInput, CaptureError.unparseableAmount {
                applyState(
                    .failure(
                        title: "Nominal Tidak Terbaca",
                        detail: "Teks yang dibagikan tidak berisi nominal transaksi yang valid. Anda tetap dapat mencatatnya secara manual di Budgely."
                    )
                )
            } catch {
                applyState(
                    .failure(
                        title: "Gagal Memproses",
                        detail: "Terjadi kendala saat menyimpan transaksi ke Antrean Tinjauan. Silakan buka aplikasi Budgely."
                    )
                )
            }
        }
    }

    private func extractPayload() async -> ExtractedPayload {
        guard let items = extensionContext?.inputItems as? [NSExtensionItem] else {
            return .unsupported
        }

        let providers = items.flatMap { $0.attachments ?? [] }
        guard !providers.isEmpty else {
            return .unsupported
        }

        let textTypeIdentifiers: [String] = [
            UTType.plainText.identifier,
            UTType.commaSeparatedText.identifier,
            UTType.text.identifier,
        ]

        // 1. Prefer direct plain text or CSV/text file payloads.
        for provider in providers {
            for typeID in textTypeIdentifiers where provider.hasItemConformingToTypeIdentifier(typeID) {
                if let text = await loadText(from: provider, typeIdentifier: typeID),
                   !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    return .text(text)
                }
            }
        }

        // 2. Fallback to shared URL text.
        for provider in providers where provider.hasItemConformingToTypeIdentifier(UTType.url.identifier) {
            if let urlString = await loadURLString(from: provider),
               !urlString.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return .text(urlString)
            }
        }

        // 3. Shared images defer on-device VisionKit OCR to the main Budgely app.
        for provider in providers where provider.hasItemConformingToTypeIdentifier(UTType.image.identifier) {
            return .imageDeferredToMainApp
        }

        return .unsupported
    }

    private func loadText(from provider: NSItemProvider, typeIdentifier: String) async -> String? {
        await withCheckedContinuation { continuation in
            provider.loadItem(forTypeIdentifier: typeIdentifier, options: nil) { item, _ in
                if let string = item as? String {
                    continuation.resume(returning: string)
                    return
                }
                if let data = item as? Data, let string = String(data: data, encoding: .utf8) {
                    continuation.resume(returning: string)
                    return
                }
                if let url = item as? URL {
                    let accessed = url.startAccessingSecurityScopedResource()
                    defer {
                        if accessed {
                            url.stopAccessingSecurityScopedResource()
                        }
                    }
                    let string = try? String(contentsOf: url, encoding: .utf8)
                    continuation.resume(returning: string)
                    return
                }
                continuation.resume(returning: nil)
            }
        }
    }

    private func loadURLString(from provider: NSItemProvider) async -> String? {
        await withCheckedContinuation { continuation in
            provider.loadItem(forTypeIdentifier: UTType.url.identifier, options: nil) { item, _ in
                if let url = item as? URL {
                    continuation.resume(returning: url.absoluteString)
                    return
                }
                if let string = item as? String {
                    continuation.resume(returning: string)
                    return
                }
                continuation.resume(returning: nil)
            }
        }
    }

    @objc private func handleClose() {
        extensionContext?.completeRequest(returningItems: nil, completionHandler: nil)
    }
}
#endif
