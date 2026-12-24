import ApplicationServices

/// What the system must allow before a phone can see and use this Mac.
public enum Permission: CaseIterable {
    case see, use

    public var granted: Bool {
        switch self {
        case .see: return CGPreflightScreenCaptureAccess()
        case .use: return AXIsProcessTrusted()
        }
    }

    /// Lets the system ask the owner. It does so only once.
    public func request() {
        switch self {
        case .see: CGRequestScreenCaptureAccess()
        case .use: _ = AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary)
        }
    }
}
