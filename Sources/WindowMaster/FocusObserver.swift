import AppKit
import ApplicationServices

/// 监听堆叠中窗口的焦点变化(驱动缩略图高亮)、窗口销毁和应用退出
final class FocusObserver {
    /// 焦点落到堆叠中的某个窗口时回调其 id;焦点离开堆叠(切到其他应用)时回调 nil
    var onFocusChange: ((CGWindowID?) -> Void)?
    var onWindowDestroyed: ((CGWindowID) -> Void)?
    var onAppTerminated: ((pid_t) -> Void)?

    private var axObservers: [pid_t: AXObserver] = [:]
    private var trackedWindows: [(element: AXUIElement, id: CGWindowID)] = []
    private var workspaceTokens: [NSObjectProtocol] = []

    deinit {
        stop()
    }

    func start(windows: [AXWindow]) {
        stop()
        trackedWindows = windows.map { ($0.element, $0.windowID) }
        for pid in Set(windows.map(\.pid)) {
            addAXObserver(for: pid, windows: windows.filter { $0.pid == pid })
        }

        let center = NSWorkspace.shared.notificationCenter
        workspaceTokens.append(center.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] note in
            guard let self,
                  let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
            let pid = app.processIdentifier
            if self.axObservers[pid] != nil {
                // 应用刚激活时焦点窗口可能尚未就绪,稍等片刻再查询
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
                    self?.reportFocusedWindow(ofApp: pid)
                }
            } else if pid != ProcessInfo.processInfo.processIdentifier {
                self.onFocusChange?(nil)
            }
        })
        workspaceTokens.append(center.addObserver(forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main) { [weak self] note in
            guard let self,
                  let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
            let pid = app.processIdentifier
            guard self.axObservers[pid] != nil else { return }
            self.removeAXObserver(for: pid)
            self.trackedWindows.removeAll { AX.pid(of: $0.element) == pid || AX.pid(of: $0.element) == nil }
            self.onAppTerminated?(pid)
        })
    }

    func stop() {
        for pid in Array(axObservers.keys) {
            removeAXObserver(for: pid)
        }
        trackedWindows.removeAll()
        for token in workspaceTokens {
            NSWorkspace.shared.notificationCenter.removeObserver(token)
        }
        workspaceTokens.removeAll()
    }

    private func addAXObserver(for pid: pid_t, windows: [AXWindow]) {
        var observer: AXObserver?
        guard AXObserverCreate(pid, focusObserverCallback, &observer) == .success, let observer else { return }
        let refcon = Unmanaged.passUnretained(self).toOpaque()
        let appElement = AXUIElementCreateApplication(pid)
        _ = AXObserverAddNotification(observer, appElement, kAXFocusedWindowChangedNotification as CFString, refcon)
        for window in windows {
            _ = AXObserverAddNotification(observer, window.element, kAXUIElementDestroyedNotification as CFString, refcon)
        }
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
        axObservers[pid] = observer
    }

    private func removeAXObserver(for pid: pid_t) {
        guard let observer = axObservers.removeValue(forKey: pid) else { return }
        CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
    }

    private func reportFocusedWindow(ofApp pid: pid_t) {
        let appElement = AXUIElementCreateApplication(pid)
        guard let focused = AX.element(of: appElement, kAXFocusedWindowAttribute),
              let id = AX.windowID(of: focused),
              trackedWindows.contains(where: { $0.id == id }) else { return }
        onFocusChange?(id)
    }

    fileprivate func handle(element: AXUIElement, notification: String) {
        switch notification {
        case kAXFocusedWindowChangedNotification:
            if let id = AX.windowID(of: element), trackedWindows.contains(where: { $0.id == id }) {
                onFocusChange?(id)
            } else if let pid = AX.pid(of: element) {
                reportFocusedWindow(ofApp: pid)
            }
        case kAXUIElementDestroyedNotification:
            if let index = trackedWindows.firstIndex(where: { CFEqual($0.element, element) }) {
                let id = trackedWindows.remove(at: index).id
                onWindowDestroyed?(id)
            }
        default:
            break
        }
    }
}

private let focusObserverCallback: AXObserverCallback = { _, element, notification, refcon in
    guard let refcon else { return }
    let observer = Unmanaged<FocusObserver>.fromOpaque(refcon).takeUnretainedValue()
    observer.handle(element: element, notification: notification as String)
}
