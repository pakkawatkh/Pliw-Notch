import AppKit
import Foundation
import PliwNotchCore
import SwiftUI

struct RemoteVersionManifest: Decodable {
    let latestVersion: String
    let downloadUrl: String
    let zipUrl: String
    let releaseNotes: String?
}

/// One-click in-app auto-updater following the Pliw macOS standard.
final class UpdateChecker: ObservableObject {
    static let versionURL = URL(string: "https://pakkawatkh.github.io/public/pliw-notch/version.json")!

    @Published private(set) var availableManifest: RemoteVersionManifest?
    @Published private(set) var isUpdating: Bool = false

    private let config: PliwNotchConfig
    private var toastWindow: NSPanel?

    init(config: PliwNotchConfig) {
        self.config = config
    }

    var currentVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0.0"
    }

    func checkForUpdates(silent: Bool) {
        var request = URLRequest(url: Self.versionURL)
        request.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        request.timeoutInterval = 12

        URLSession.shared.dataTask(with: request) { [weak self] data, _, error in
            guard let self = self else { return }
            DispatchQueue.main.async {
                guard error == nil,
                      let data = data,
                      let manifest = try? JSONDecoder().decode(RemoteVersionManifest.self, from: data)
                else {
                    if !silent {
                        self.showAlert(message: L10n.t(.updateCheckFailed, lang: self.config.language))
                    }
                    return
                }

                if self.isNewerVersion(manifest.latestVersion, than: self.currentVersion) {
                    self.availableManifest = manifest
                    self.showUpdateToast(manifest: manifest)
                } else if !silent {
                    self.showAlert(message: L10n.t(.upToDate, lang: self.config.language))
                }
            }
        }.resume()
    }

    func performOneClickUpdate() {
        guard let manifest = availableManifest,
              let zipURL = URL(string: manifest.zipUrl),
              !isUpdating else { return }
        isUpdating = true

        URLSession.shared.downloadTask(with: zipURL) { [weak self] tempURL, _, error in
            guard let self = self else { return }
            guard error == nil, let tempURL = tempURL else {
                DispatchQueue.main.async {
                    self.isUpdating = false
                    self.showAlert(message: L10n.t(.updateCheckFailed, lang: self.config.language))
                }
                return
            }

            let fm = FileManager.default
            let workDir = fm.temporaryDirectory.appendingPathComponent("pliw-notch-update-\(UUID().uuidString)")
            let zipCopy = workDir.appendingPathComponent("pliw-notch.zip")

            do {
                try fm.createDirectory(at: workDir, withIntermediateDirectories: true)
                try fm.copyItem(at: tempURL, to: zipCopy)

                let unzip = Process()
                unzip.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
                unzip.arguments = ["-xk", zipCopy.path, workDir.path]
                try unzip.run()
                unzip.waitUntilExit()

                let extractedApp = workDir.appendingPathComponent("Pliw Notch.app")
                guard fm.fileExists(atPath: extractedApp.path) else {
                    throw NSError(domain: "PliwNotchUpdater", code: 1)
                }

                let xattr = Process()
                xattr.executableURL = URL(fileURLWithPath: "/usr/bin/xattr")
                xattr.arguments = ["-dr", "com.apple.quarantine", extractedApp.path]
                try? xattr.run()
                xattr.waitUntilExit()

                let targetApp = URL(fileURLWithPath: "/Applications/Pliw Notch.app")
                let script = """
                sleep 1
                rm -rf "\(targetApp.path)"
                cp -R "\(extractedApp.path)" "\(targetApp.path)"
                open "\(targetApp.path)"
                rm -rf "\(workDir.path)"
                """
                let launcher = Process()
                launcher.executableURL = URL(fileURLWithPath: "/bin/sh")
                launcher.arguments = ["-c", script]
                try launcher.run()

                DispatchQueue.main.async {
                    NSApp.terminate(nil)
                }
            } catch {
                DispatchQueue.main.async {
                    self.isUpdating = false
                    self.showAlert(message: L10n.t(.updateCheckFailed, lang: self.config.language))
                }
            }
        }.resume()
    }

    func dismissToast() {
        toastWindow?.orderOut(nil)
        toastWindow = nil
    }

    private func showUpdateToast(manifest: RemoteVersionManifest) {
        dismissToast()
        guard let screen = NSScreen.main else { return }
        let width: CGFloat = 330
        let height: CGFloat = 112
        let frame = CGRect(
            x: screen.visibleFrame.maxX - width - 18,
            y: screen.visibleFrame.maxY - height - 18,
            width: width,
            height: height
        )

        let panel = NSPanel(
            contentRect: frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.level = .floating
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]

        let view = UpdateToastView(checker: self, config: config, manifest: manifest)
        panel.contentView = NSHostingView(rootView: view)
        panel.orderFrontRegardless()
        self.toastWindow = panel
    }

    private func showAlert(message: String) {
        let alert = NSAlert()
        alert.messageText = L10n.t(.appName, lang: config.language)
        alert.informativeText = message
        alert.alertStyle = .informational
        alert.runModal()
    }

    private func isNewerVersion(_ remote: String, than local: String) -> Bool {
        let r = remote.split(separator: ".").compactMap { Int($0) }
        let l = local.split(separator: ".").compactMap { Int($0) }
        let count = max(r.count, l.count)
        for i in 0..<count {
            let rv = i < r.count ? r[i] : 0
            let lv = i < l.count ? l[i] : 0
            if rv != lv { return rv > lv }
        }
        return false
    }
}

private struct UpdateToastView: View {
    @ObservedObject var checker: UpdateChecker
    @ObservedObject var config: PliwNotchConfig
    let manifest: RemoteVersionManifest

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Image(systemName: "arrow.down.circle.fill")
                    .foregroundColor(.accentColor)
                Text("\(L10n.t(.updateAvailable, lang: config.language)) (v\(manifest.latestVersion))")
                    .font(.system(size: 12.5, weight: .semibold))
                Spacer()
            }

            if let notes = manifest.releaseNotes, !notes.isEmpty {
                Text(notes)
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
                    .lineLimit(2)
            }

            HStack {
                Spacer()
                Button(L10n.t(.later, lang: config.language)) {
                    checker.dismissToast()
                }
                .controlSize(.small)

                Button(
                    checker.isUpdating
                        ? L10n.t(.updating, lang: config.language)
                        : L10n.t(.updateNow, lang: config.language)
                ) {
                    checker.performOneClickUpdate()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(checker.isUpdating)
            }
        }
        .padding(14)
        .background(
            ZStack {
                VisualEffectBlur(material: .hudWindow, blendingMode: .behindWindow)
                Color.black.opacity(0.45)
            }
        )
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.white.opacity(0.14), lineWidth: 1)
        )
        .preferredColorScheme(.dark)
    }
}
