import Metal

enum GameRenderer: String, CaseIterable, Identifiable, Sendable {
    case metal
    case openGL

    static let metalAvailable: Bool = {
        guard let device = MTLCreateSystemDefaultDevice() else { return false }
        return device.supportsFamily(.apple7) && device.supportsBCTextureCompression
    }()

    static var available: [GameRenderer] {
        metalAvailable ? allCases : [.openGL]
    }

    var id: String { rawValue }

    var title: String {
        switch self {
        case .metal: "Metal · R4"
        case .openGL: "OpenGL · R3"
        }
    }

    static func preferred(_ stored: String?, supported: Bool = metalAvailable) -> Self {
        guard supported else { return .openGL }
        guard let stored else { return .metal }
        return Self(rawValue: stored) ?? .openGL
    }
}
