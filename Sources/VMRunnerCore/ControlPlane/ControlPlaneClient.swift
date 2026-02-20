import Foundation
import Darwin

public enum ControlPlaneError: Error, Equatable {
    case readinessTimeout(seconds: TimeInterval)
    case guestReportedError(code: ControlPlaneErrorCode?, detail: String?)
    case invalidReadySignal(String)
}

extension ControlPlaneError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case let .readinessTimeout(seconds):
            return "readiness timeout after \(Int(seconds))s waiting for control-plane ready signal"
        case let .guestReportedError(code, detail):
            if let code, let detail {
                return "guest reported control-plane error [\(code.rawValue)]: \(detail)"
            }
            if let code {
                return "guest reported control-plane error [\(code.rawValue)]"
            }
            return "guest reported control-plane error"
        case let .invalidReadySignal(reason):
            return "invalid ready signal: \(reason)"
        }
    }
}

public protocol ControlPlaneClient {
    func waitForReady(
        sharedDirectory: URL,
        timeout: TimeInterval,
        pollInterval: TimeInterval
    ) throws -> ReadySignal
}

public struct FileBackedControlPlaneClient: ControlPlaneClient {
    private let fileManager: FileManager
    private let dateProvider: () -> Date
    private let sleepImpl: (TimeInterval) -> Void

    public init(
        fileManager: FileManager = .default,
        dateProvider: @escaping () -> Date = Date.init,
        sleepImpl: @escaping (TimeInterval) -> Void = { seconds in
            let microseconds = max(0, Int(seconds * 1_000_000))
            usleep(useconds_t(microseconds))
        }
    ) {
        self.fileManager = fileManager
        self.dateProvider = dateProvider
        self.sleepImpl = sleepImpl
    }

    public func waitForReady(
        sharedDirectory: URL,
        timeout: TimeInterval,
        pollInterval: TimeInterval = 0.2
    ) throws -> ReadySignal {
        let deadline = dateProvider().addingTimeInterval(timeout)
        let readyFile = sharedDirectory.appendingPathComponent("ready.json", isDirectory: false)
        let vsockFile = sharedDirectory.appendingPathComponent("vsock-messages.jsonl", isDirectory: false)

        while dateProvider() < deadline {
            if fileManager.fileExists(atPath: vsockFile.path) {
                if let signal = try loadReadyFromVsockMessages(vsockFile: vsockFile) {
                    return signal
                }
            }

            if fileManager.fileExists(atPath: readyFile.path) {
                let signal = try loadReadyFromFile(readyFile: readyFile)
                guard signal.ok else {
                    throw ControlPlaneError.guestReportedError(code: .bootstrapFailed, detail: signal.errors.joined(separator: "; "))
                }
                return signal
            }

            sleepImpl(pollInterval)
        }

        throw ControlPlaneError.readinessTimeout(seconds: timeout)
    }

    private func loadReadyFromFile(readyFile: URL) throws -> ReadySignal {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let data = try Data(contentsOf: readyFile)
        return try decoder.decode(ReadySignal.self, from: data)
    }

    private func loadReadyFromVsockMessages(vsockFile: URL) throws -> ReadySignal? {
        let data = try Data(contentsOf: vsockFile)
        guard let content = String(data: data, encoding: .utf8) else {
            throw ControlPlaneError.invalidReadySignal("vsock message file is not UTF-8")
        }

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601

        for line in content.split(separator: "\n").reversed() {
            guard let lineData = String(line).data(using: .utf8) else {
                continue
            }
            let message = try decoder.decode(ControlPlaneMessage.self, from: lineData)
            switch message.type {
            case .ready:
                return ReadySignal(bootID: message.bootID, phase: "ready", ok: true, errors: [], updatedAt: message.timestamp)
            case .error:
                throw ControlPlaneError.guestReportedError(code: message.errorCode, detail: message.detail)
            case .hello, .shutdownRequest, .shutdownAck:
                continue
            }
        }
        return nil
    }
}

public enum GuestBootstrapSpec {
    public static let requiredReadyJSONFields: [String] = [
        "schema_version",
        "boot_id",
        "phase",
        "ok",
        "errors",
        "updated_at",
    ]

    public static let requiredVsockMessageTypes: [ControlPlaneMessageType] = [
        .hello,
        .ready,
        .error,
        .shutdownRequest,
        .shutdownAck,
    ]
}
