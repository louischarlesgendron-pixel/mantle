import Foundation

/// Reads one frame from macOS's private trackpad service. Apple doesn't document the layout,
/// so every finger is checked against facts that only hold if it hasn't changed; a frame that
/// fails returns nil and Mantle switches the feature off instead of acting on garbage.
public enum TouchFrame {
    public static let stride = 96
    public static let maxFingers = 20

    /// `frame` and `timestamp` come with the frame, and each finger repeats them.
    public static func read(_ base: UnsafeRawPointer?, count: Int, frame: Int32, timestamp: Double) -> [PadContact]? {
        if count == 0 { return [] }
        guard let base, (1...maxFingers).contains(count) else { return nil }
        var out: [PadContact] = []
        for i in 0..<count {
            let p = base + i * stride
            let f = p.loadUnaligned(fromByteOffset: 0, as: Int32.self)
            let t = p.loadUnaligned(fromByteOffset: 8, as: Double.self)
            let id = p.loadUnaligned(fromByteOffset: 16, as: Int32.self)
            let state = p.loadUnaligned(fromByteOffset: 20, as: Int32.self)
            let x = p.loadUnaligned(fromByteOffset: 32, as: Float.self)
            let y = p.loadUnaligned(fromByteOffset: 36, as: Float.self)
            let force = p.loadUnaligned(fromByteOffset: 52, as: Float.self)
            guard f == frame, abs(t - timestamp) < 1, (0...7).contains(state),
                  x.isFinite, y.isFinite, (-0.2...1.2).contains(x), (-0.2...1.2).contains(y) else { return nil }
            // 3 = just touched, 4 = touching. The others hover, or are lifting off.
            if state == 3 || state == 4 {
                out.append(PadContact(id: id, x: Double(min(max(x, 0), 1)), y: Double(min(max(y, 0), 1)),
                                      force: force.isFinite ? Double(max(force, 0)) : 0))
            }
        }
        return out
    }
}
