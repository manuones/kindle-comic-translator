import Foundation
import Cocoa

/// Guarantees only ONE instance of KindleComicTranslator can run at a time
/// (even if launched both via Finder/.app and via terminal binary).
final class SingleInstanceGuard {
    static let shared = SingleInstanceGuard()
    static let activateNotification = Notification.Name("com.local.kindle-comic-translator.activate")

    private var lockFD: Int32 = -1

    private init() {}

    /// Attempts to acquire the exclusive process lock.
    /// Returns `true` if this is the primary instance, `false` if another instance is already running.
    func acquireOrNotifyExisting() -> Bool {
        let dir = ConfigStore.shared.configDir
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let lockPath = dir.appendingPathComponent("app.lock").path

        let fd = open(lockPath, O_CREAT | O_RDWR, 0o600)
        guard fd >= 0 else { return true }

        if flock(fd, LOCK_EX | LOCK_NB) != 0 {
            close(fd)
            // Notify the already-running instance to bring up its Settings window
            DistributedNotificationCenter.default().postNotificationName(
                Self.activateNotification,
                object: nil,
                userInfo: nil,
                deliverImmediately: true
            )
            return false
        }

        lockFD = fd
        return true
    }

    func release() {
        if lockFD >= 0 {
            flock(lockFD, LOCK_UN)
            close(lockFD)
            lockFD = -1
        }
    }
}
