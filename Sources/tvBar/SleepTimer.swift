import Foundation
import Observation

@MainActor
@Observable
final class SleepTimer {
    private(set) var remainingSeconds: Int = 0

    var isActive: Bool {
        remainingSeconds > 0
    }

    var formattedRemaining: String {
        guard remainingSeconds > 0 else { return "0:00" }
        let hours = remainingSeconds / 3600
        let minutes = (remainingSeconds % 3600) / 60
        let seconds = remainingSeconds % 60
        if hours > 0 {
            return minutes > 0 ? "\(hours)h \(minutes)m" : "\(hours)h"
        }
        return String(format: "%d:%02d", minutes, seconds)
    }

    @ObservationIgnored
    private var tickTask: Task<Void, Never>?

    func start(minutes: Int, client: WebOSClient) {
        tickTask?.cancel()
        tickTask = nil

        guard minutes > 0 else {
            remainingSeconds = 0
            return
        }

        remainingSeconds = minutes * 60
        if remainingSeconds == 60 {
            client.showToast("tvBar: TV will turn off in 1 minute")
        }

        tickTask = Task { @MainActor [weak self, weak client] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled, let self else { return }

                self.remainingSeconds = max(0, self.remainingSeconds - 1)

                if self.remainingSeconds == 60 {
                    client?.showToast("tvBar: TV will turn off in 1 minute")
                }

                if self.remainingSeconds == 0 {
                    self.tickTask = nil
                    client?.powerOff()
                    return
                }
            }
        }
    }

    func cancel() {
        tickTask?.cancel()
        tickTask = nil
        remainingSeconds = 0
    }
}
