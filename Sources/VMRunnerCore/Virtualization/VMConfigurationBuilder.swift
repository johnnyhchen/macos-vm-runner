import Foundation
import Virtualization

public enum VMNetworkConfiguration: Equatable, Sendable {
    case nat
    case bridged(interfaceIdentifier: String?)
}

public enum VMPlatformSource {
    case provided(VZMacPlatformConfiguration)
    case persisted(
        hardwareModelData: Data,
        machineIdentifierData: Data,
        auxiliaryStorageURL: URL
    )
}

public struct VMConfigurationBuildRequest {
    public let platform: VMPlatformSource
    public let cpuCount: Int
    public let memoryBytes: UInt64
    public let diskImageURL: URL
    public let sharedDirectoryURL: URL
    public let sharedDirectoryTag: String
    public let network: VMNetworkConfiguration
    public let bridgedAllowed: Bool

    public init(
        platform: VMPlatformSource,
        cpuCount: Int,
        memoryBytes: UInt64,
        diskImageURL: URL,
        sharedDirectoryURL: URL,
        sharedDirectoryTag: String = "shared",
        network: VMNetworkConfiguration,
        bridgedAllowed: Bool
    ) {
        self.platform = platform
        self.cpuCount = cpuCount
        self.memoryBytes = memoryBytes
        self.diskImageURL = diskImageURL
        self.sharedDirectoryURL = sharedDirectoryURL
        self.sharedDirectoryTag = sharedDirectoryTag
        self.network = network
        self.bridgedAllowed = bridgedAllowed
    }
}

public enum VMConfigurationBuilderError: Error, Equatable {
    case invalidHardwareModel
    case unsupportedHardwareModel
    case invalidMachineIdentifier
    case bridgedNetworkingNotAllowed
    case bridgedInterfaceNotFound(String)
    case bridgedNetworkUnavailable
    case validationFailed(String)
}

extension VMConfigurationBuilderError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .invalidHardwareModel:
            return "invalid macOS hardware model data"
        case .unsupportedHardwareModel:
            return "the hardware model isn't supported on the current host"
        case .invalidMachineIdentifier:
            return "invalid macOS machine identifier data"
        case .bridgedNetworkingNotAllowed:
            return "bridged networking is disabled; use NAT or enable bridged networking explicitly."
        case let .bridgedInterfaceNotFound(identifier):
            return "bridged network interface not found: \(identifier)"
        case .bridgedNetworkUnavailable:
            return "bridged networking unavailable (no interfaces or missing runtime capability)."
        case let .validationFailed(reason):
            return "virtual machine configuration validation failed: \(reason)"
        }
    }
}

public struct VMConfigurationBuilder {
    public init() {}

    public func build(request: VMConfigurationBuildRequest) throws -> VZVirtualMachineConfiguration {
        let config = VZVirtualMachineConfiguration()
        config.bootLoader = VZMacOSBootLoader()
        config.platform = try buildPlatform(from: request.platform)

        config.cpuCount = request.cpuCount
        config.memorySize = request.memoryBytes
        config.storageDevices = [try makeStorageDevice(diskImageURL: request.diskImageURL)]
        config.networkDevices = [try makeNetworkDevice(mode: request.network, bridgedAllowed: request.bridgedAllowed)]
        config.directorySharingDevices = [makeSharedDirectoryDevice(
            sharedDirectoryURL: request.sharedDirectoryURL,
            tag: request.sharedDirectoryTag
        )]
        config.socketDevices = [VZVirtioSocketDeviceConfiguration()]
        config.graphicsDevices = [defaultGraphicsDevice()]
        config.keyboards = [defaultKeyboardDevice()]
        config.pointingDevices = [defaultPointingDevice()]
        config.audioDevices = [defaultAudioDevice()]

        do {
            try config.validate()
        } catch {
            throw VMConfigurationBuilderError.validationFailed(error.localizedDescription)
        }
        return config
    }

    private func buildPlatform(from source: VMPlatformSource) throws -> VZMacPlatformConfiguration {
        switch source {
        case let .provided(platform):
            return platform
        case let .persisted(hardwareModelData, machineIdentifierData, auxiliaryStorageURL):
            guard let hardwareModel = VZMacHardwareModel(dataRepresentation: hardwareModelData) else {
                throw VMConfigurationBuilderError.invalidHardwareModel
            }
            guard hardwareModel.isSupported else {
                throw VMConfigurationBuilderError.unsupportedHardwareModel
            }
            guard let machineIdentifier = VZMacMachineIdentifier(dataRepresentation: machineIdentifierData) else {
                throw VMConfigurationBuilderError.invalidMachineIdentifier
            }

            let auxiliaryStorage = VZMacAuxiliaryStorage(contentsOf: auxiliaryStorageURL)
            let platform = VZMacPlatformConfiguration()
            platform.hardwareModel = hardwareModel
            platform.machineIdentifier = machineIdentifier
            platform.auxiliaryStorage = auxiliaryStorage
            return platform
        }
    }

    private func makeStorageDevice(diskImageURL: URL) throws -> VZVirtioBlockDeviceConfiguration {
        let attachment = try VZDiskImageStorageDeviceAttachment(url: diskImageURL, readOnly: false)
        return VZVirtioBlockDeviceConfiguration(attachment: attachment)
    }

    private func makeNetworkDevice(
        mode: VMNetworkConfiguration,
        bridgedAllowed: Bool
    ) throws -> VZVirtioNetworkDeviceConfiguration {
        let networkDevice = VZVirtioNetworkDeviceConfiguration()

        switch mode {
        case .nat:
            networkDevice.macAddress = makeRandomLocallyAdministeredMACAddress()
            networkDevice.attachment = VZNATNetworkDeviceAttachment()
        case let .bridged(interfaceIdentifier):
            guard bridgedAllowed else {
                throw VMConfigurationBuilderError.bridgedNetworkingNotAllowed
            }
            let interfaces = VZBridgedNetworkInterface.networkInterfaces
            guard !interfaces.isEmpty else {
                throw VMConfigurationBuilderError.bridgedNetworkUnavailable
            }
            if let identifier = interfaceIdentifier {
                guard let interface = interfaces.first(where: { $0.identifier == identifier }) else {
                    throw VMConfigurationBuilderError.bridgedInterfaceNotFound(identifier)
                }
                networkDevice.macAddress = makeRandomLocallyAdministeredMACAddress()
                networkDevice.attachment = VZBridgedNetworkDeviceAttachment(interface: interface)
            } else {
                guard let interface = interfaces.first else {
                    throw VMConfigurationBuilderError.bridgedNetworkUnavailable
                }
                networkDevice.macAddress = makeRandomLocallyAdministeredMACAddress()
                networkDevice.attachment = VZBridgedNetworkDeviceAttachment(interface: interface)
            }
        }

        return networkDevice
    }

    private func makeSharedDirectoryDevice(sharedDirectoryURL: URL, tag: String) -> VZVirtioFileSystemDeviceConfiguration {
        let sharedDirectory = VZSharedDirectory(url: sharedDirectoryURL, readOnly: false)
        let share = VZSingleDirectoryShare(directory: sharedDirectory)
        let config = VZVirtioFileSystemDeviceConfiguration(tag: tag)
        config.share = share
        return config
    }

    private func defaultGraphicsDevice() -> VZMacGraphicsDeviceConfiguration {
        let graphics = VZMacGraphicsDeviceConfiguration()
        graphics.displays = [
            VZMacGraphicsDisplayConfiguration(widthInPixels: 1920, heightInPixels: 1200, pixelsPerInch: 80),
        ]
        return graphics
    }

    private func makeRandomLocallyAdministeredMACAddress() -> VZMACAddress {
        let bytes = [0x02, Int.random(in: 0...255), Int.random(in: 0...255), Int.random(in: 0...255), Int.random(in: 0...255), Int.random(in: 0...255)]
        let string = bytes.map { String(format: "%02x", $0) }.joined(separator: ":")
        return VZMACAddress(string: string)!
    }

    private func defaultPointingDevice() -> VZPointingDeviceConfiguration {
        if #available(macOS 14.0, *) {
            return VZMacTrackpadConfiguration()
        }
        return VZUSBScreenCoordinatePointingDeviceConfiguration()
    }

    private func defaultKeyboardDevice() -> VZKeyboardConfiguration {
        if #available(macOS 14.0, *) {
            return VZMacKeyboardConfiguration()
        }
        return VZUSBKeyboardConfiguration()
    }

    private func defaultAudioDevice() -> VZVirtioSoundDeviceConfiguration {
        let device = VZVirtioSoundDeviceConfiguration()
        let input = VZVirtioSoundDeviceInputStreamConfiguration()
        input.source = VZHostAudioInputStreamSource()
        let output = VZVirtioSoundDeviceOutputStreamConfiguration()
        output.sink = VZHostAudioOutputStreamSink()
        device.streams = [input, output]
        return device
    }
}
