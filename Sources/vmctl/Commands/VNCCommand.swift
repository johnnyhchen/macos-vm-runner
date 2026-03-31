import ArgumentParser
import CoreGraphics
import Foundation
import ImageIO
import VMRunnerCore
import RoyalVNCKit

struct VNCGroup: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "vnc",
        abstract: "Interact with a VM's display via VNC.",
        subcommands: [
            VNCScreenshot.self,
            VNCType.self,
            VNCClick.self,
            VNCInfo.self,
        ]
    )
}

// MARK: - Shared VNC helpers

private func resolveGuestIP(runID: String) throws -> String {
    let paths = AppPaths.resolve(env: ProcessInfo.processInfo.environment)
    let runDir = paths.runsDir.appendingPathComponent(runID, isDirectory: true)
    let runJSONFile = runDir.appendingPathComponent("run.json", isDirectory: false)

    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .iso8601

    var macAddress: String?
    if let data = try? Data(contentsOf: runJSONFile),
       let meta = try? decoder.decode(RunMetadata.self, from: data) {
        macAddress = meta.macAddress
    }

    let resolver = GuestIPResolver()
    guard let ip = resolver.resolve(runDirectory: runDir, macAddress: macAddress) else {
        throw ValidationError(
            "cannot determine guest IP. Ensure the VM is running and has booted. " +
            "Check: vmctl info \(runID)"
        )
    }
    return ip
}

// MARK: - VNC Screenshot

struct VNCScreenshot: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "screenshot",
        abstract: "Capture a screenshot of the VM display via VNC."
    )

    @Argument(help: "Run ID.")
    var runID: String

    @Option(name: .long, help: "Output file path (PNG).")
    var output: String = "vm-screenshot.png"

    @Option(name: .long, help: "VNC password (default: vmrunner).")
    var password: String = "vmrunner"

    @Option(name: .long, help: "Connection timeout in seconds.")
    var timeout: Int = 10

    mutating func run() throws {
        let ip = try resolveGuestIP(runID: runID)
        fputs("Connecting to VNC at \(ip):5900...\n", stderr)

        let capturer = VNCScreenCapturer(host: ip, port: 5900, password: password, timeoutSeconds: timeout)
        let image = try capturer.capture()

        let outputURL = URL(fileURLWithPath: output)
        try saveCGImageAsPNG(image, to: outputURL)
        print("screenshot saved: \(outputURL.path)")
        print("dimensions: \(image.width)x\(image.height)")
    }
}

// MARK: - VNC Type

struct VNCType: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "type",
        abstract: "Send keystrokes to the VM via VNC."
    )

    @Argument(help: "Run ID.")
    var runID: String

    @Argument(help: "Text to type.")
    var text: String

    @Option(name: .long, help: "VNC password (default: vmrunner).")
    var password: String = "vmrunner"

    @Option(name: .long, help: "Delay between keystrokes in milliseconds.")
    var delay: Int = 50

    mutating func run() throws {
        let ip = try resolveGuestIP(runID: runID)
        fputs("Connecting to VNC at \(ip):5900...\n", stderr)

        let typer = VNCKeyboardSender(host: ip, port: 5900, password: password)
        try typer.type(text: text, delayMs: delay)
        print("typed \(text.count) characters to VM")
    }
}

// MARK: - VNC Click

struct VNCClick: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "click",
        abstract: "Send a mouse click to the VM via VNC."
    )

    @Argument(help: "Run ID.")
    var runID: String

    @Argument(help: "X coordinate.")
    var x: Int

    @Argument(help: "Y coordinate.")
    var y: Int

    @Option(name: .long, help: "VNC password (default: vmrunner).")
    var password: String = "vmrunner"

    mutating func run() throws {
        let ip = try resolveGuestIP(runID: runID)
        fputs("Connecting to VNC at \(ip):5900...\n", stderr)

        let clicker = VNCMouseSender(host: ip, port: 5900, password: password)
        try clicker.click(x: UInt16(x), y: UInt16(y))
        print("clicked at (\(x), \(y))")
    }
}

// MARK: - VNC Info

struct VNCInfo: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "info",
        abstract: "Show VNC connection details for a VM."
    )

    @Argument(help: "Run ID.")
    var runID: String

    mutating func run() throws {
        let ip = try resolveGuestIP(runID: runID)
        print("host: \(ip)")
        print("port: 5900")
        print("url: vnc://\(ip):5900")
    }
}

// MARK: - VNC Implementation using RoyalVNCKit

final class VNCScreenCapturer: @unchecked Sendable {
    private let host: String
    private let port: UInt16
    private let password: String
    private let timeoutSeconds: Int

    init(host: String, port: UInt16, password: String, timeoutSeconds: Int) {
        self.host = host
        self.port = port
        self.password = password
        self.timeoutSeconds = timeoutSeconds
    }

    func capture() throws -> CGImage {
        let semaphore = DispatchSemaphore(value: 0)
        var capturedImage: CGImage?
        var capturedError: Error?

        let handler = VNCCaptureHandler(password: password) { result in
            switch result {
            case .success(let image):
                capturedImage = image
            case .failure(let error):
                capturedError = error
            }
            semaphore.signal()
        }

        let settings = VNCConnection.Settings(
            isDebugLoggingEnabled: false,
            hostname: host,
            port: port,
            isShared: true,
            isScalingEnabled: false,
            useDisplayLink: false,
            inputMode: .none,
            isClipboardRedirectionEnabled: false,
            colorDepth: .depth24Bit,
            frameEncodings: [.raw]
        )

        let connection = VNCConnection(settings: settings)
        connection.delegate = handler
        handler.connection = connection

        DispatchQueue.global().async {
            connection.connect()
        }

        let result = semaphore.wait(timeout: .now() + .seconds(timeoutSeconds))
        if result == .timedOut {
            connection.disconnect()
            throw VNCError.timeout
        }

        connection.disconnect()

        if let error = capturedError {
            throw error
        }

        guard let image = capturedImage else {
            throw VNCError.noFramebuffer
        }

        return image
    }
}

final class VNCKeyboardSender: @unchecked Sendable {
    private let host: String
    private let port: UInt16
    private let password: String

    init(host: String, port: UInt16, password: String) {
        self.host = host
        self.port = port
        self.password = password
    }

    func type(text: String, delayMs: Int) throws {
        let semaphore = DispatchSemaphore(value: 0)
        var connectionError: Error?

        let handler = VNCInputHandler(password: password) { connection in
            for char in text {
                let keyCodes = VNCKeyCode.withCharacter(char)
                for keyCode in keyCodes {
                    connection.keyDown(keyCode)
                    connection.keyUp(keyCode)
                }
                if delayMs > 0 {
                    Thread.sleep(forTimeInterval: Double(delayMs) / 1000.0)
                }
            }
            // Give time for the last keystrokes to be sent
            Thread.sleep(forTimeInterval: 0.2)
            semaphore.signal()
        } onError: { error in
            connectionError = error
            semaphore.signal()
        }

        let settings = VNCConnection.Settings(
            isDebugLoggingEnabled: false,
            hostname: host,
            port: port,
            isShared: true,
            isScalingEnabled: false,
            useDisplayLink: false,
            inputMode: .forwardKeyboardShortcutsEvenIfInUseLocally,
            isClipboardRedirectionEnabled: false,
            colorDepth: .depth24Bit,
            frameEncodings: [.raw]
        )

        let connection = VNCConnection(settings: settings)
        connection.delegate = handler
        handler.connection = connection

        DispatchQueue.global().async {
            connection.connect()
        }

        let result = semaphore.wait(timeout: .now() + .seconds(15))
        connection.disconnect()

        if result == .timedOut {
            throw VNCError.timeout
        }
        if let error = connectionError {
            throw error
        }
    }
}

final class VNCMouseSender: @unchecked Sendable {
    private let host: String
    private let port: UInt16
    private let password: String

    init(host: String, port: UInt16, password: String) {
        self.host = host
        self.port = port
        self.password = password
    }

    func click(x: UInt16, y: UInt16) throws {
        let semaphore = DispatchSemaphore(value: 0)
        var connectionError: Error?

        let handler = VNCInputHandler(password: password) { connection in
            connection.mouseMove(x: x, y: y)
            Thread.sleep(forTimeInterval: 0.05)
            connection.mouseButtonDown(.left, x: x, y: y)
            Thread.sleep(forTimeInterval: 0.05)
            connection.mouseButtonUp(.left, x: x, y: y)
            Thread.sleep(forTimeInterval: 0.1)
            semaphore.signal()
        } onError: { error in
            connectionError = error
            semaphore.signal()
        }

        let settings = VNCConnection.Settings(
            isDebugLoggingEnabled: false,
            hostname: host,
            port: port,
            isShared: true,
            isScalingEnabled: false,
            useDisplayLink: false,
            inputMode: .forwardKeyboardShortcutsEvenIfInUseLocally,
            isClipboardRedirectionEnabled: false,
            colorDepth: .depth24Bit,
            frameEncodings: [.raw]
        )

        let connection = VNCConnection(settings: settings)
        connection.delegate = handler
        handler.connection = connection

        DispatchQueue.global().async {
            connection.connect()
        }

        let result = semaphore.wait(timeout: .now() + .seconds(10))
        connection.disconnect()

        if result == .timedOut {
            throw VNCError.timeout
        }
        if let error = connectionError {
            throw error
        }
    }
}

// MARK: - VNC Delegate Handlers

private final class VNCCaptureHandler: @unchecked Sendable, VNCConnectionDelegate {
    var connection: VNCConnection?
    private let password: String
    private let completion: (Result<CGImage, Error>) -> Void
    private var gotFramebuffer = false

    init(password: String, completion: @escaping (Result<CGImage, Error>) -> Void) {
        self.password = password
        self.completion = completion
    }

    func connection(_ connection: VNCConnection, stateDidChange connectionState: VNCConnection.ConnectionState) {
        if connectionState.status == .disconnected && !gotFramebuffer {
            if let error = connectionState.error {
                completion(.failure(error))
            } else {
                completion(.failure(VNCError.disconnected))
            }
        }
    }

    func connection(_ connection: VNCConnection,
                    credentialFor authenticationType: VNCAuthenticationType,
                    completion: @escaping (VNCCredential?) -> Void) {
        if authenticationType == .vnc {
            completion(VNCPasswordCredential(password: password))
        } else if authenticationType == .appleRemoteDesktop {
            completion(VNCUsernamePasswordCredential(username: "admin", password: password))
        } else {
            completion(nil)
        }
    }

    func connection(_ connection: VNCConnection, didCreateFramebuffer framebuffer: VNCFramebuffer) {
        // Wait for first update before grabbing
    }

    func connection(_ connection: VNCConnection, didResizeFramebuffer framebuffer: VNCFramebuffer) {
    }

    func connection(_ connection: VNCConnection,
                    didUpdateFramebuffer framebuffer: VNCFramebuffer,
                    x: UInt16, y: UInt16, width: UInt16, height: UInt16) {
        guard !gotFramebuffer else { return }
        gotFramebuffer = true
        if let image = framebuffer.cgImage {
            completion(.success(image))
        } else {
            completion(.failure(VNCError.noFramebuffer))
        }
    }

    func connection(_ connection: VNCConnection, didUpdateCursor cursor: VNCCursor) {}
}

private final class VNCInputHandler: @unchecked Sendable, VNCConnectionDelegate {
    var connection: VNCConnection?
    private let password: String
    private let onReady: (VNCConnection) -> Void
    private let onError: (Error) -> Void
    private var ready = false

    init(password: String, onReady: @escaping (VNCConnection) -> Void, onError: @escaping (Error) -> Void) {
        self.password = password
        self.onReady = onReady
        self.onError = onError
    }

    func connection(_ connection: VNCConnection, stateDidChange connectionState: VNCConnection.ConnectionState) {
        if connectionState.status == .disconnected && !ready {
            if let error = connectionState.error {
                onError(error)
            } else {
                onError(VNCError.disconnected)
            }
        }
    }

    func connection(_ connection: VNCConnection,
                    credentialFor authenticationType: VNCAuthenticationType,
                    completion: @escaping (VNCCredential?) -> Void) {
        if authenticationType == .vnc {
            completion(VNCPasswordCredential(password: password))
        } else if authenticationType == .appleRemoteDesktop {
            completion(VNCUsernamePasswordCredential(username: "admin", password: password))
        } else {
            completion(nil)
        }
    }

    func connection(_ connection: VNCConnection, didCreateFramebuffer framebuffer: VNCFramebuffer) {
        guard !ready else { return }
        ready = true
        onReady(connection)
    }

    func connection(_ connection: VNCConnection, didResizeFramebuffer framebuffer: VNCFramebuffer) {
    }

    func connection(_ connection: VNCConnection,
                    didUpdateFramebuffer framebuffer: VNCFramebuffer,
                    x: UInt16, y: UInt16, width: UInt16, height: UInt16) {
    }

    func connection(_ connection: VNCConnection, didUpdateCursor cursor: VNCCursor) {}
}

// MARK: - VNC Errors

enum VNCError: Error, LocalizedError {
    case timeout
    case noFramebuffer
    case disconnected

    var errorDescription: String? {
        switch self {
        case .timeout:
            return "VNC connection timed out. Ensure Screen Sharing is enabled in the guest."
        case .noFramebuffer:
            return "no framebuffer data received from VNC server"
        case .disconnected:
            return "VNC connection was disconnected unexpectedly"
        }
    }
}

// MARK: - Image helpers

private func saveCGImageAsPNG(_ image: CGImage, to url: URL) throws {
    guard let destination = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil) else {
        throw VNCError.noFramebuffer
    }
    CGImageDestinationAddImage(destination, image, nil)
    guard CGImageDestinationFinalize(destination) else {
        throw VNCError.noFramebuffer
    }
}
