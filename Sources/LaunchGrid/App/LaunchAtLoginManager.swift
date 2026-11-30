import Foundation
import ServiceManagement

@MainActor
final class LaunchAtLoginManager {
    enum State: Equatable {
        case enabled
        case disabled
        case requiresApproval
        case unavailable(String)
    }

    var isRunningFromAppBundle: Bool {
        Bundle.main.bundleURL.pathExtension.lowercased() == "app"
    }

    func currentState() -> State {
        guard isRunningFromAppBundle else {
            return .unavailable("请通过打包后的 LaunchGrid.app 运行以启用开机自启")
        }
        switch SMAppService.mainApp.status {
        case .enabled:
            return .enabled
        case .requiresApproval:
            return .requiresApproval
        case .notRegistered, .notFound:
            return .disabled
        @unknown default:
            return .disabled
        }
    }

    @discardableResult
    func setEnabled(_ enabled: Bool) -> Result<State, Error> {
        guard isRunningFromAppBundle else {
            return .success(.unavailable("请通过打包后的 LaunchGrid.app 运行以启用开机自启"))
        }
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            return .success(currentState())
        } catch {
            return .failure(error)
        }
    }
}
