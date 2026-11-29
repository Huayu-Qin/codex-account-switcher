import AppKit
import Combine
import SwiftUI
import UserNotifications

@MainActor
final class SwitcherAppDelegate: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {
    let model = AppModel.live()
    let updater = AppUpdater()

    private var utilityWindows: [Bool: NSWindow] = [:]
    private var wakeObservation: AnyCancellable?
    private var hasFinishedLaunching = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        hasFinishedLaunching = true
        model.onSettledChange = { [weak self] in
            guard let self else { return }
            self.updater.accountOperationInProgress = self.model.isMutating || self.model.isAddingAccount
        }
        if Bundle.main.bundleIdentifier != nil {
            UNUserNotificationCenter.current().delegate = self
            model.onLowUsage = { [weak model] title, message in
                model?.postLowUsageNotification(title: title, message: message)
            }
        }
        updater.start()
        wakeObservation = NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didWakeNotification)
            .sink { [weak self] _ in
                Task { @MainActor in self?.model.refreshWeeklyUsage() }
            }
        Task { await model.startBackgroundUsageRefresh() }

        if Self.shouldShowAccountsOnLaunch(event: NSAppleEventManager.shared().currentAppleEvent) {
            showAccounts()
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if hasFinishedLaunching { showAccounts() }
        return false
    }

    static func shouldShowAccountsOnLaunch(event: NSAppleEventDescriptor?) -> Bool {
        let launchedAtLogin = event?.eventID == kAEOpenApplication
            && event?.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem
        return !launchedAtLogin
    }

    func showAccounts() { showUtilityWindow(settings: false) }

    func showSettings() { showUtilityWindow(settings: true) }

    private func showUtilityWindow(settings: Bool) {
        let window = utilityWindows[settings] ?? makeUtilityWindow(settings: settings)
        // Rebuild closed windows so each explicit open starts on the first page.
        if !window.isVisible {
            window.contentViewController = NSHostingController(rootView: utilityContent(settings: settings))
            window.setContentSize(NSSize(width: 440, height: settings ? 540 : 520))
            window.center()
        }
        window.title = model.text(settings ? "settings" : "manage")
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    private func makeUtilityWindow(settings: Bool) -> NSWindow {
        let window = NSWindow(contentViewController: NSHostingController(rootView: utilityContent(settings: settings)))
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
        window.isReleasedWhenClosed = false
        window.contentMinSize = NSSize(width: 400, height: 320)
        utilityWindows[settings] = window
        return window
    }

    private func utilityContent(settings: Bool) -> some View {
        AccountUtilityWindow(model: model, updater: updater, settings: settings) { [weak self] in
            self?.utilityWindows[settings]?.close()
        }
        .onExitCommand { [weak self] in self?.utilityWindows[settings]?.close() }
    }

    func applicationWillTerminate(_ notification: Notification) {
        model.cancelAddingAccount()
        model.stopBackgroundUsageRefresh()
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .list]
    }
}
