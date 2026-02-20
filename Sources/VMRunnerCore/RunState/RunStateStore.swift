import Foundation

public struct RunStateEntry: Codable, Equatable, Sendable {
    public let state: RunLifecycleState
    public let timestamp: Date
    public let note: String?

    public init(state: RunLifecycleState, timestamp: Date = Date(), note: String?) {
        self.state = state
        self.timestamp = timestamp
        self.note = note
    }
}

public struct RunStateFile: Codable, Equatable, Sendable {
    public static let schemaVersion = 1

    public let schemaVersion: Int
    public let runID: String
    public let currentState: RunLifecycleState
    public let history: [RunStateEntry]

    enum CodingKeys: String, CodingKey {
        case schemaVersion = "schema_version"
        case runID = "run_id"
        case currentState = "current_state"
        case history
    }

    public init(runID: String, currentState: RunLifecycleState, history: [RunStateEntry]) {
        self.schemaVersion = Self.schemaVersion
        self.runID = runID
        self.currentState = currentState
        self.history = history
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let decodedVersion = try container.decode(Int.self, forKey: .schemaVersion)
        guard decodedVersion == Self.schemaVersion else {
            throw SchemaError.versionMismatch(schema: "run-state.json", expected: Self.schemaVersion, found: decodedVersion)
        }

        schemaVersion = decodedVersion
        runID = try container.decode(String.self, forKey: .runID)
        currentState = try container.decode(RunLifecycleState.self, forKey: .currentState)
        history = try container.decode([RunStateEntry].self, forKey: .history)
    }
}

public struct RunStateStore {
    private let fileURL: URL
    private let fileManager: FileManager
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder

    public init(fileURL: URL, fileManager: FileManager = .default) {
        self.fileURL = fileURL
        self.fileManager = fileManager

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        self.encoder = encoder

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        self.decoder = decoder
    }

    public func initialize(runID: String, note: String?) throws {
        let created = RunStateEntry(state: .created, note: note)
        let file = RunStateFile(runID: runID, currentState: .created, history: [created])
        try persist(file)
    }

    public func appendTransition(state: RunLifecycleState, note: String?) throws {
        var existing = try read()
        existing = RunStateFile(
            runID: existing.runID,
            currentState: state,
            history: existing.history + [RunStateEntry(state: state, note: note)]
        )
        try persist(existing)
    }

    public func read() throws -> RunStateFile {
        let data = try Data(contentsOf: fileURL)
        return try decoder.decode(RunStateFile.self, from: data)
    }

    private func persist(_ file: RunStateFile) throws {
        let parent = fileURL.deletingLastPathComponent()
        try fileManager.createDirectory(at: parent, withIntermediateDirectories: true)
        let data = try encoder.encode(file)
        try data.write(to: fileURL, options: .atomic)
    }
}
