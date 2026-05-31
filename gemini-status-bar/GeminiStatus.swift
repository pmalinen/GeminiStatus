import AppKit
import Foundation
import UserNotifications

// MARK: - Models

struct ToolCall: Codable {
    let name: String
    let result: [JSONValue]?
}

enum JSONValue: Codable {
    case string(String)
    case number(Double)
    case bool(Bool)
    case object([String: JSONValue])
    case array([JSONValue])
    case null

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let x = try? container.decode(String.self) { self = .string(x) }
        else if let x = try? container.decode(Double.self) { self = .number(x) }
        else if let x = try? container.decode(Bool.self) { self = .bool(x) }
        else if let x = try? container.decode([String: JSONValue].self) { self = .object(x) }
        else if let x = try? container.decode([JSONValue].self) { self = .array(x) }
        else { self = .null }
    }
}

struct Message: Codable {
    let type: String
    let timestamp: String?
    let toolCalls: [ToolCall]?
    let content: JSONValue?

    var isContentEmpty: Bool {
        guard let content else { return true }
        switch content {
        case let .string(s):
            return s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case let .array(a):
            return a.isEmpty
        case let .object(o):
            return o.isEmpty
        default:
            return false
        }
    }
}

// MARK: - Settings Manager

class SettingsManager {
    static let shared = SettingsManager()

    private let defaults = UserDefaults.standard

    var visibilityDays: Int {
        get { defaults.integer(forKey: "visibilityDays") == 0 ? 7 : defaults.integer(forKey: "visibilityDays") }
        set { defaults.set(newValue, forKey: "visibilityDays") }
    }

    var refreshInterval: TimeInterval {
        get { let val = defaults.double(forKey: "refreshInterval"); return val == 0 ? 5.0 : val }
        set { defaults.set(newValue, forKey: "refreshInterval") }
    }

    var notificationsEnabled: Bool {
        get { defaults.object(forKey: "notificationsEnabled") == nil ? true : defaults.bool(forKey: "notificationsEnabled") }
        set { defaults.set(newValue, forKey: "notificationsEnabled") }
    }
}

// MARK: - App logic

class AppDelegate: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {
    var statusItem: NSStatusItem!
    var timer: Timer?
    var animationTimer: Timer?
    var animationFrame: Int = 0
    var isThinkingAnimationActive: Bool = false

    var waitingSessions: Set<String> = []
    let geminiTmp = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".gemini/tmp")

    func applicationDidFinishLaunching(_: Notification) {
        NSApp.setActivationPolicy(.accessory)

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = statusItem.button {
            button.image = NSImage(systemSymbolName: "sparkle", accessibilityDescription: "Gemini Idle")
        }

        // Setup Notification Center
        let center = UNUserNotificationCenter.current()
        center.delegate = self

        requestNotificationPermission()

        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(startTimer), name: NSWorkspace.didWakeNotification, object: nil)

        startTimer()
    }

    @objc func requestNotificationPermission() {
        let center = UNUserNotificationCenter.current()
        center.requestAuthorization(options: [.alert, .sound, .badge]) { granted, error in
            if let error {
                print("Notification Authorization Error: \(error)")
            }
            print("Notification Permission Granted: \(granted)")
            // Force a refresh to update the menu status
            DispatchQueue.main.async {
                self.refresh()
            }
        }
    }

    // Allow notifications to show even when app is active
    func userNotificationCenter(_: UNUserNotificationCenter, willPresent _: UNNotification, withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound, .list])
    }

    @objc func startTimer() {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: SettingsManager.shared.refreshInterval, repeats: true) { [weak self] _ in
            self?.refresh()
        }
        refresh()
    }

    @objc func refresh() {
        let sessions = scanSessions()
        let currentWaiting = sessions.filter { $0.status == "Action Required" }
        let thinkingCount = sessions.filter { $0.status == "Thinking" }.count

        let currentWaitingIDs = Set(currentWaiting.map(\.id))

        if SettingsManager.shared.notificationsEnabled {
            for session in currentWaiting {
                if !waitingSessions.contains(session.id) {
                    sendNotification(for: session)
                }
            }
        }
        waitingSessions = currentWaitingIDs

        // Handle Animation State
        if thinkingCount > 0, currentWaiting.isEmpty {
            startAnimation()
        } else {
            stopAnimation()
        }

        updateUI(with: sessions)
    }

    func startAnimation() {
        if isThinkingAnimationActive { return }
        isThinkingAnimationActive = true
        animationTimer = Timer.scheduledTimer(withTimeInterval: 0.8, repeats: true) { [weak self] _ in
            self?.tickAnimation()
        }
    }

    func stopAnimation() {
        isThinkingAnimationActive = false
        animationTimer?.invalidate()
        animationTimer = nil
    }

    @objc func tickAnimation() {
        animationFrame = (animationFrame + 1) % 2
        if let button = statusItem.button {
            button.image = getStatusImage(hasAction: false, isThinking: true)
        }
    }

    struct SessionInfo {
        let id: String
        let name: String
        let status: String
    }

    func scanSessions() -> [SessionInfo] {
        var results: [SessionInfo] = []
        let options: FileManager.DirectoryEnumerationOptions = [.skipsHiddenFiles]
        guard let subdirs = try? FileManager.default.contentsOfDirectory(at: geminiTmp, includingPropertiesForKeys: nil, options: options) else { return [] }

        for dir in subdirs {
            let name = dir.lastPathComponent
            if ["bin", "build", "history", "tmp", "environments", "chats"].contains(name) { continue }

            var isDir: ObjCBool = false
            if !FileManager.default.fileExists(atPath: dir.path, isDirectory: &isDir) || !isDir.boolValue {
                continue
            }

            let status = getStatus(for: dir)
            if status != "Idle" {
                let displayName = getProjectName(for: dir)
                results.append(SessionInfo(id: name, name: displayName, status: status))
            }
        }
        return results
    }

    func getProjectName(for sessionDir: URL) -> String {
        let rootFile = sessionDir.appendingPathComponent(".project_root")
        if let path = try? String(contentsOf: rootFile, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines) {
            return URL(fileURLWithPath: path).lastPathComponent
        }
        return sessionDir.lastPathComponent
    }

    func getStatus(for sessionDir: URL) -> String {
        let chatsDir = sessionDir.appendingPathComponent("chats")
        let options: FileManager.DirectoryEnumerationOptions = [.skipsHiddenFiles]
        guard let files = try? FileManager.default.contentsOfDirectory(at: chatsDir, includingPropertiesForKeys: [.contentModificationDateKey], options: options) else {
            return "Idle"
        }

        let sessionFiles = files.filter { $0.lastPathComponent.hasPrefix("session-") && $0.pathExtension == "jsonl" }
            .sorted { f1, f2 in
                let d1 = (try? f1.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? Date.distantPast
                let d2 = (try? f2.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? Date.distantPast
                return d1 > d2
            }

        guard let latestFile = sessionFiles.first else { return "Idle" }

        let attrs = try? FileManager.default.attributesOfItem(atPath: latestFile.path)
        let mtime = attrs?[.modificationDate] as? Date ?? Date.distantPast

        let visibilityLimit = Double(SettingsManager.shared.visibilityDays) * 86400
        if abs(mtime.timeIntervalSinceNow) > visibilityLimit {
            return "Idle"
        }

        guard let content = try? String(contentsOf: latestFile, encoding: .utf8) else { return "Idle" }
        let lines = content.components(separatedBy: .newlines).filter { !$0.isEmpty }

        var lastActivity = mtime
        var lastMessageTime = mtime
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]

        for line in lines.reversed() {
            guard let data = line.data(using: .utf8) else { continue }

            // 1. Check for $set updates (very frequent, but can mask prompts)
            if let update = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let set = update["$set"] as? [String: Any],
               let lastUpdatedStr = set["lastUpdated"] as? String
            {
                if let date = formatter.date(from: lastUpdatedStr) {
                    lastActivity = max(lastActivity, date)
                    // Keep looking for actual messages
                }
            }

            // 2. Check for message timestamps (the start of a turn/tool call)
            if let msg = try? JSONDecoder().decode(Message.self, from: data),
               let ts = msg.timestamp,
               let date = formatter.date(from: ts)
            {
                lastMessageTime = date
                lastActivity = max(lastActivity, date)
                break
            }
        }

        let isToolStale = abs(lastMessageTime.timeIntervalSinceNow) > 10 // Tools should usually start within 10s
        let isLimboStale = abs(lastActivity.timeIntervalSinceNow) > 60

        for line in lines.reversed() {
            guard let data = line.data(using: .utf8) else { continue }
            if let msg = try? JSONDecoder().decode(Message.self, from: data) {
                if msg.type == "user" {
                    return (abs(lastActivity.timeIntervalSinceNow) < 60) ? "Thinking" : "Done"
                } else if msg.type == "gemini" {
                    if let toolCalls = msg.toolCalls, !toolCalls.isEmpty {
                        if toolCalls.contains(where: { $0.name == "ask_user" && $0.result == nil }) {
                            return "Action Required"
                        }

                        if let pendingTool = toolCalls.first(where: { $0.result == nil }) {
                            let needsConfirmation = ["run_shell_command", "replace", "write_file", "editJiraIssue", "createJiraIssue"].contains(pendingTool.name)

                            if needsConfirmation {
                                // If it's a confirmation tool and it's been a few seconds,
                                // show the hand. Freshness check here is stricter.
                                return isToolStale ? "Action Required" : "Thinking"
                            } else {
                                return "Thinking"
                            }
                        }
                        return "Done"
                    } else {
                        if msg.isContentEmpty {
                            return isLimboStale ? "Action Required" : "Thinking"
                        }
                        return "Done"
                    }
                }
            }
        }
        return "Idle"
    }

    func setupMenu() {
        // This is now handled in updateUI to refresh dynamically
    }

    func updateUI(with sessions: [SessionInfo]) {
        let actionRequiredCount = sessions.filter { $0.status == "Action Required" }.count
        let thinkingCount = sessions.filter { $0.status == "Thinking" }.count

        if let button = statusItem.button {
            button.image = getStatusImage(hasAction: actionRequiredCount > 0, isThinking: thinkingCount > 0)
            button.title = actionRequiredCount > 0 ? "\(actionRequiredCount)" : ""
            button.imagePosition = .imageLeading
        }

        let menu = NSMenu()

        // 1. ACTIVE SESSIONS
        let sortedSessions = sessions.sorted { s1, s2 in
            let p1 = s1.status == "Action Required" ? 0 : (s1.status == "Thinking" ? 1 : 2)
            let p2 = s2.status == "Action Required" ? 0 : (s2.status == "Thinking" ? 1 : 2)
            return p1 < p2
        }
        let activeSessions = sortedSessions.filter { $0.status != "Idle" && $0.status != "Done" }

        if activeSessions.isEmpty {
            menu.addItem(NSMenuItem(title: "No active background tasks", action: nil, keyEquivalent: ""))
        } else {
            for session in activeSessions {
                let statusText = session.status == "Action Required" ? "✋ Action Required" : "✦ Thinking"
                let item = NSMenuItem(title: "\(session.name): \(statusText)", action: nil, keyEquivalent: "")
                if session.status == "Action Required" {
                    item.attributedTitle = NSAttributedString(string: "✋ \(session.name): Action Required", attributes: [.foregroundColor: NSColor.labelColor])
                } else {
                    item.attributedTitle = NSAttributedString(string: "✦ \(session.name): Thinking", attributes: [.foregroundColor: NSColor.secondaryLabelColor])
                }
                menu.addItem(item)
            }
        }

        // 2. RECENT SESSIONS
        let doneSessions = sessions.filter { $0.status == "Done" }
        if !doneSessions.isEmpty {
            menu.addItem(NSMenuItem.separator())
            let doneHeader = NSMenuItem(title: "Recently Finished:", action: nil, keyEquivalent: "")
            doneHeader.isEnabled = false
            menu.addItem(doneHeader)
            for session in doneSessions {
                menu.addItem(NSMenuItem(title: "  \(session.name)", action: nil, keyEquivalent: ""))
            }
        }

        menu.addItem(NSMenuItem.separator())

        // 3. SETTINGS SUBMENU
        let settingsMenu = NSMenu()

        // Notifications Toggle
        let notifItem = NSMenuItem(title: "System Notifications", action: #selector(toggleNotifications), keyEquivalent: "")
        notifItem.state = SettingsManager.shared.notificationsEnabled ? .on : .off
        settingsMenu.addItem(notifItem)
        settingsMenu.addItem(NSMenuItem.separator())

        // Refresh Rate
        let refreshHeader = NSMenuItem(title: "Refresh Rate:", action: nil, keyEquivalent: "")
        refreshHeader.isEnabled = false
        settingsMenu.addItem(refreshHeader)
        for interval in [2.0, 5.0, 10.0, 30.0] {
            let item = NSMenuItem(title: "  \(Int(interval))s", action: #selector(setRefreshRate(_:)), keyEquivalent: "")
            item.representedObject = interval
            item.state = SettingsManager.shared.refreshInterval == interval ? .on : .off
            settingsMenu.addItem(item)
        }
        settingsMenu.addItem(NSMenuItem.separator())

        // Visibility
        let visibilityHeader = NSMenuItem(title: "Show sessions from last:", action: nil, keyEquivalent: "")
        visibilityHeader.isEnabled = false
        settingsMenu.addItem(visibilityHeader)
        for days in [1, 7, 30] {
            let label = days == 1 ? "  1 Day" : "  \(days) Days"
            let item = NSMenuItem(title: label, action: #selector(setVisibility(_:)), keyEquivalent: "")
            item.representedObject = days
            item.state = SettingsManager.shared.visibilityDays == days ? .on : .off
            settingsMenu.addItem(item)
        }

        let settingsRoot = NSMenuItem(title: "Settings", action: nil, keyEquivalent: "")
        settingsRoot.submenu = settingsMenu
        menu.addItem(settingsRoot)

        // Dynamic Test Notification button with status
        UNUserNotificationCenter.current().getNotificationSettings { settings in
            let status: String
            switch settings.authorizationStatus {
            case .authorized: status = "Authorized"
            case .denied: status = "Denied"
            case .notDetermined: status = "Not Requested"
            case .provisional: status = "Provisional"
            case .ephemeral: status = "Ephemeral"
            @unknown default: status = "Unknown"
            }

            DispatchQueue.main.async {
                let testItem = NSMenuItem(title: "Send Test Notification (\(status))", action: #selector(self.testNotification), keyEquivalent: "")
                let settingsIndex = menu.index(of: settingsRoot)
                menu.insertItem(testItem, at: settingsIndex + 1)

                if settings.authorizationStatus == .denied {
                    let fixItem = NSMenuItem(title: "  Fix in System Settings...", action: #selector(self.openNotificationSettings), keyEquivalent: "")
                    menu.insertItem(fixItem, at: menu.index(of: testItem) + 1)
                } else if settings.authorizationStatus == .notDetermined {
                    let reqItem = NSMenuItem(title: "  Request Permissions Again", action: #selector(self.requestNotificationPermission), keyEquivalent: "")
                    menu.insertItem(reqItem, at: menu.index(of: testItem) + 1)
                }
            }
        }

        menu.addItem(NSMenuItem.separator())

        // 4. FOOTER
        let now = Date()
        let timeFormatter = DateFormatter()
        timeFormatter.timeStyle = .medium
        let heartbeatItem = NSMenuItem(title: "Last checked: \(timeFormatter.string(from: now))", action: nil, keyEquivalent: "")
        heartbeatItem.isEnabled = false
        menu.addItem(heartbeatItem)

        menu.addItem(NSMenuItem(title: "Refresh Now", action: #selector(refresh), keyEquivalent: "r"))
        menu.addItem(NSMenuItem(title: "Quit", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        statusItem.menu = menu
    }

    // MARK: - Actions

    @objc func toggleNotifications() {
        SettingsManager.shared.notificationsEnabled.toggle()
        refresh()
    }

    @objc func setRefreshRate(_ sender: NSMenuItem) {
        if let interval = sender.representedObject as? TimeInterval {
            SettingsManager.shared.refreshInterval = interval
            startTimer()
        }
    }

    @objc func setVisibility(_ sender: NSMenuItem) {
        if let days = sender.representedObject as? Int {
            SettingsManager.shared.visibilityDays = days
            refresh()
        }
    }

    @objc func testNotification() {
        let info = SessionInfo(id: "test", name: "Test Session", status: "Action Required")
        sendNotification(for: info)
    }

    @objc func openNotificationSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.notifications") {
            NSWorkspace.shared.open(url)
        }
    }

    func getStatusImage(hasAction: Bool, isThinking: Bool) -> NSImage? {
        let baseSymbol: String = if isThinking, !hasAction {
            // Twinkle effect: alternate between single and multiple sparkles
            (animationFrame == 0) ? "sparkle" : "sparkles"
        } else {
            isThinking ? "sparkles" : "sparkle"
        }

        let config = NSImage.SymbolConfiguration(pointSize: 13, weight: .semibold)
        guard let baseImage = NSImage(systemSymbolName: baseSymbol, accessibilityDescription: nil)?.withSymbolConfiguration(config) else { return nil }
        if !hasAction { baseImage.isTemplate = true; return baseImage }
        guard let handImage = NSImage(systemSymbolName: "hand.raised.fill", accessibilityDescription: nil)?.withSymbolConfiguration(config) else { baseImage.isTemplate = true; return baseImage }

        let spacing: CGFloat = 4
        let width = baseImage.size.width + spacing + handImage.size.width
        let height = max(baseImage.size.height, handImage.size.height)
        let combined = NSImage(size: NSSize(width: width, height: height), flipped: false) { _ in
            baseImage.draw(in: NSRect(x: 0, y: (height - baseImage.size.height) / 2, width: baseImage.size.width, height: baseImage.size.height))
            handImage.draw(in: NSRect(x: baseImage.size.width + spacing, y: (height - handImage.size.height) / 2, width: handImage.size.width, height: handImage.size.height))
            return true
        }
        combined.isTemplate = true
        return combined
    }

    func sendNotification(for session: SessionInfo) {
        let content = UNMutableNotificationContent()
        content.title = "Gemini: Action Required"
        content.body = "Session '\(session.name)' needs your confirmation."
        content.sound = .default
        let request = UNNotificationRequest(identifier: session.id, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request)
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.run()
