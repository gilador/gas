import AppKit
import ServiceManagement
import SwiftUI
import UsageCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var viewModel: UsageViewModel?
    private var statusItemController: StatusItemController?
    private let panelController = DesktopPanelController()
    private var defaultsObserver: NSObjectProtocol?
    private var appliedPanel: (shown: Bool, scope: PanelSpaceScope)?
    private let noticeDialog = NoticeDialogPresenter()

    func applicationDidFinishLaunching(_ notification: Notification) {
        // macOS waits 1.5 s before a tooltip; this is the system's own setting, in milliseconds.
        UserDefaults.standard.register(defaults: ["showDesktopPanel": true, "NSInitialToolTipDelay": 500])
        let viewModel = UsageViewModel()
        self.viewModel = viewModel
        SetupTraceStore.shared.load(from: StorageLocation.containerURL(appGroupID: UsageViewModel.appGroupID)
            .appendingPathComponent("setup-trace.json"))
        UpdateModel.shared.start()
        AnalyticsService.shared.notificationsAllowed = { [weak viewModel] in
            guard let notifications = viewModel?.notifications else { return false }
            await notifications.refreshPermission()
            return notifications.permission == .allowed
        }
        AnalyticsService.shared.start()
        panelController.viewModel = viewModel
        let setupModel = SetupModel(viewModel: viewModel)
        panelController.setupModel = setupModel
        panelController.onQuit = { [weak self] in self?.confirmQuit() }
        panelController.onMenuClose = { [weak self] in self?.noticeDialog.rearm() }
        statusItemController = StatusItemController(viewModel: viewModel) { [weak self] in
            self?.panelController.openSettings()
        } onAbout: { [weak self] in
            self?.panelController.openAbout()
        } onSetup: { [weak self] in
            self?.panelController.openSetup()
        } onSignIn: { [weak self] provider in
            self?.panelController.signIn(provider)
        } onQuit: { [weak self] in
            self?.confirmQuit()
        } onMenuClose: { [weak self] in
            self?.noticeDialog.rearm()
        }
        let defaults = UserDefaults.standard
        let freshInstall = !defaults.bool(forKey: "setupShown")
        #if !DEBUG
        if freshInstall { try? SMAppService.mainApp.register() }
        #endif
        let showWhatsNew = {
            let lastSeen = defaults.object(forKey: WhatsNew.seenKey) as? Int
            if WhatsNewDecision.shouldShow(lastSeen: lastSeen, latest: WhatsNew.revision, freshInstall: false) {
                WhatsNewModel.shared.markUnseen()
            }
        }
        #if DEBUG
        let debugPrivacy = ProcessInfo.processInfo.environment["GAS_DEBUG_PRIVACY"] != nil
        #else
        let debugPrivacy = false
        #endif
        Task {
            if freshInstall {
                await viewModel.refresh()
                await setupModel.followInstalled()
                await setupModel.inspect()
                defaults.set(true, forKey: "setupShown")
                if setupModel.needsAttention {
                    panelController.openSetup()
                } else {
                    defaults.set(WhatsNew.revision, forKey: WhatsNew.seenKey)
                    panelController.openPrivacy()
                }
                return
            }
            if PrivacyNotice.needsShowing || debugPrivacy {
                panelController.openPrivacy(onClose: showWhatsNew)
            } else {
                showWhatsNew()
            }
            await viewModel.refresh()
            await setupModel.followInstalled()
        }
        #if DEBUG
        assert(WhatsNew.notes.problems.isEmpty, "What's new: \(WhatsNew.notes.problems)")
        if ProcessInfo.processInfo.environment["GAS_DEBUG_WHATSNEW"] != nil { WhatsNewModel.shared.markUnseen() }
        #endif
        viewModel.alerts.onFirstAlert = { [weak self] in self?.panelController.showForAlert() }
        viewModel.alerts.onAllAlertsEnded = { [weak self] in self?.panelController.hideAfterAlertIfUnpinned() }
        viewModel.alerts.onCritical = { [weak viewModel, weak self] crossings in
            // macOS notifications replace the dialog whenever the system allows them.
            guard viewModel?.notifications.permission != .allowed else { return }
            let text = crossings.map { "\($0.provider.displayName) · \($0.limit.label) is at \($0.limit.displayPercent)%." }.joined(separator: "\n")
            Task { @MainActor in self?.noticeDialog.show(.critical(text)) }
        }
        viewModel.resets.onNewReset = { [weak viewModel, weak self] notice in
            guard viewModel?.notifications.permission != .allowed else { return }
            self?.noticeDialog.show(.reset(notice))
        }
        viewModel.resets.onConfirm = { [weak self] request, answer in
            self?.noticeDialog.confirm(request, answer: answer)
        }
        #if DEBUG
        let sample = DialogNotice.critical("Claude · Session is at 92%.\nCodex · Weekly is at 88%.")
        if ProcessInfo.processInfo.environment["GAS_DEBUG_CRITICAL"] != nil {
            Task {
                try? await Task.sleep(for: .seconds(2))
                noticeDialog.show(sample)
            }
        }
        _ = NotificationCenter.default.addObserver(forName: .debugCriticalNotice, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.noticeDialog.show(sample) }
        }
        #endif
        applyPanelVisibility()
        defaultsObserver = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.applyPanelVisibility() }
        }
    }

    private func confirmQuit() {
        noticeDialog.confirm(.quit) { confirmed in
            if confirmed { NSApplication.shared.terminate(nil) }
        }
    }

    private func applyPanelVisibility() {
        let shown = UserDefaults.standard.bool(forKey: "showDesktopPanel")
        let scope = PanelSpaceScope.current()
        guard appliedPanel?.shown != shown || appliedPanel?.scope != scope else { return }
        appliedPanel = (shown, scope)
        panelController.applySpaceScope()
        if shown {
            panelController.show()
        } else {
            panelController.hide()
        }
    }
}

#if DEBUG
extension Notification.Name {
    static let debugCriticalNotice = Notification.Name("gas.debug.criticalNotice")
}
#endif
