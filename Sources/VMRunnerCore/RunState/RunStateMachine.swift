import Foundation

public enum RunLifecycleState: String, Codable, Equatable, Sendable {
    case created
    case booting
    case ready
    case runningJob = "running_job"
    case suspended
    case stopping
    case stopped
    case failed
}

public enum RunStateError: Error, Equatable {
    case invalidTransition(from: RunLifecycleState, to: RunLifecycleState)
}

public struct RunStateMachine: Sendable {
    public private(set) var state: RunLifecycleState

    public init(initialState: RunLifecycleState = .created) {
        self.state = initialState
    }

    public mutating func transition(to next: RunLifecycleState) throws {
        guard isValidTransition(from: state, to: next) else {
            throw RunStateError.invalidTransition(from: state, to: next)
        }
        state = next
    }

    private func isValidTransition(from current: RunLifecycleState, to next: RunLifecycleState) -> Bool {
        switch current {
        case .created:
            return next == .booting || next == .failed
        case .booting:
            return next == .ready || next == .failed
        case .ready:
            return next == .runningJob || next == .stopping || next == .failed
        case .runningJob:
            return next == .stopping || next == .suspended || next == .failed
        case .suspended:
            return next == .booting || next == .runningJob || next == .stopping || next == .failed
        case .stopping:
            return next == .stopped || next == .failed
        case .stopped, .failed:
            return false
        }
    }
}

