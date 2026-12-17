import Foundation

/// A process on this Mac that is waiting for TCP connections: a dev server, a database,
/// a debugger. One entry per process and port (its IPv4 and IPv6 sockets are merged).
public struct ListeningPort: Equatable, Hashable, Identifiable, Sendable {
    public var pid: Int32
    /// The process name as lsof reports it ("node", "postgres", "Python").
    public var command: String
    public var user: String
    public var port: Int
    /// Addresses it listens on: "*" (every network), "127.0.0.1", "::1", "192.168.1.4"...
    public var addresses: [String]

    public init(pid: Int32, command: String, user: String = "", port: Int, addresses: [String]) {
        self.pid = pid; self.command = command; self.user = user; self.port = port; self.addresses = addresses
    }

    public var id: String { "\(pid):\(port)" }

    /// Only reachable from this Mac (loopback), not from the network.
    public var isLocalOnly: Bool {
        !addresses.isEmpty && addresses.allSatisfy(ListeningPort.isLoopback)
    }

    static func isLoopback(_ a: String) -> Bool {
        a == "::1" || a == "localhost" || a.hasPrefix("127.") || a.hasPrefix("fe80::1%lo")
    }

    /// What it probably is, from the process name first, then the port.
    public var kind: Kind { Kind.guess(command: command, port: port) }

    /// http://localhost:<port>, for "Open in browser".
    public var browserURL: URL { URL(string: "http://localhost:\(port)")! }

    public enum Kind: String, Sendable {
        case node, vite, python, ruby, java, go, php, deno, bun, docker
        case postgres, mysql, redis, mongo, ollama, jupyter, debugger
        case xcode, editor, other

        public var title: String {
            switch self {
            case .node: return "Node.js"
            case .vite: return "Vite"
            case .python: return "Python"
            case .ruby: return "Ruby"
            case .java: return "Java"
            case .go: return "Go"
            case .php: return "PHP"
            case .deno: return "Deno"
            case .bun: return "Bun"
            case .docker: return "Docker"
            case .postgres: return "PostgreSQL"
            case .mysql: return "MySQL"
            case .redis: return "Redis"
            case .mongo: return "MongoDB"
            case .ollama: return "Ollama"
            case .jupyter: return "Jupyter"
            case .debugger: return "Debugger"
            case .xcode: return "Xcode"
            case .editor: return "Editor"
            case .other: return "Server"
            }
        }

        public var symbol: String {
            switch self {
            case .postgres, .mysql, .redis, .mongo: return "cylinder.split.1x2"
            case .docker: return "shippingbox"
            case .debugger: return "ladybug"
            case .ollama: return "brain"
            case .jupyter: return "book.pages"
            case .xcode, .editor: return "hammer"
            default: return "server.rack"
            }
        }

        /// A web page is likely to answer (databases and debuggers don't speak HTTP).
        public var servesWeb: Bool {
            switch self {
            case .postgres, .mysql, .redis, .mongo, .debugger: return false
            default: return true
            }
        }

        static func guess(command: String, port: Int) -> Kind {
            let c = command.lowercased()
            if c.hasPrefix("postgres") { return .postgres }
            if c.hasPrefix("mysqld") || c.hasPrefix("mariadb") { return .mysql }
            if c.hasPrefix("redis") { return .redis }
            if c.hasPrefix("mongod") { return .mongo }
            if c.hasPrefix("ollama") { return .ollama }
            if c.contains("docker") || c.hasPrefix("vpnkit") { return .docker }
            if c == "deno" { return .deno }
            if c == "bun" { return .bun }
            if c.hasPrefix("python") || c == "uvicorn" || c == "gunicorn" {
                return port == 8888 ? .jupyter : .python
            }
            if c.hasPrefix("ruby") || c == "puma" || c.hasPrefix("rails") { return .ruby }
            if c == "java" || c.hasPrefix("gradle") { return .java }
            if c == "php" || c.hasPrefix("php-fpm") { return .php }
            if c == "xcode" || c.hasPrefix("xcodebuild") { return .xcode }
            if c.hasPrefix("code helper") || c.hasPrefix("cursor") || c.hasPrefix("zed") { return .editor }
            if c == "node" || c.hasPrefix("node ") {
                if port == 9229 { return .debugger }
                if (5173...5179).contains(port) || port == 4173 { return .vite }
                return .node
            }
            switch port {
            case 5432: return .postgres
            case 3306: return .mysql
            case 6379: return .redis
            case 27017: return .mongo
            case 11434: return .ollama
            case 8888: return .jupyter
            case 9229: return .debugger
            case 5173...5179: return .vite
            default: return .other
            }
        }
    }
}

public enum ListeningPorts {
    /// The command that lists them: every TCP socket in LISTEN state, numeric addresses and
    /// ports (no slow DNS lookups), full process names, machine-readable fields.
    public static let lsofArguments = ["+c", "0", "-nP", "-iTCP", "-sTCP:LISTEN", "-FpcLn"]

    /// Parses `lsof -F pcLn` output. Each process starts with a `p<pid>` line, followed by
    /// `c<command>`, `L<login>`, then one `f<fd>` + `n<address:port>` pair per socket.
    public static func parse(_ output: String) -> [ListeningPort] {
        var byKey: [String: ListeningPort] = [:]
        var order: [String] = []
        var pid: Int32 = 0
        var command = ""
        var user = ""
        for raw in output.split(whereSeparator: \.isNewline) {
            guard let tag = raw.first else { continue }
            let value = String(raw.dropFirst())
            switch tag {
            case "p": pid = Int32(value) ?? 0; command = ""; user = ""
            case "c": command = unescape(value)
            case "L": user = value
            case "n":
                guard pid > 0, let (address, port) = splitAddress(value) else { continue }
                let key = "\(pid):\(port)"
                if var existing = byKey[key] {
                    if !existing.addresses.contains(address) { existing.addresses.append(address) }
                    byKey[key] = existing
                } else {
                    byKey[key] = ListeningPort(pid: pid, command: command.isEmpty ? "pid \(pid)" : command,
                                               user: user, port: port, addresses: [address])
                    order.append(key)
                }
            default: continue
            }
        }
        return order.compactMap { byKey[$0] }.sorted { ($0.port, $0.pid) < ($1.port, $1.pid) }
    }

    /// "*:3000" → ("*", 3000); "[::1]:8080" → ("::1", 8080); "127.0.0.1:5432" → ("127.0.0.1", 5432).
    static func splitAddress(_ s: String) -> (String, Int)? {
        // Connected sockets look like "a:1->b:2"; a listener never does, but be safe.
        let local = s.components(separatedBy: "->")[0]
        guard let colon = local.lastIndex(of: ":"), let port = Int(local[local.index(after: colon)...]),
              (1...65535).contains(port) else { return nil }
        var address = String(local[..<colon])
        if address.hasPrefix("["), address.hasSuffix("]") { address = String(address.dropFirst().dropLast()) }
        return (address.isEmpty ? "*" : address, port)
    }

    /// lsof writes unusual characters in names as \xNN (a space is "\x20").
    static func unescape(_ s: String) -> String {
        guard s.contains("\\x") else { return s }
        var out = ""
        var i = s.startIndex
        while i < s.endIndex {
            if s[i] == "\\", s.distance(from: i, to: s.endIndex) >= 4, s[s.index(after: i)] == "x",
               let byte = UInt8(s[s.index(i, offsetBy: 2)..<s.index(i, offsetBy: 4)], radix: 16) {
                out.unicodeScalars.append(UnicodeScalar(byte))
                i = s.index(i, offsetBy: 4)
            } else {
                out.append(s[i])
                i = s.index(after: i)
            }
        }
        return out
    }

    /// Processes that are part of macOS (AirPlay Receiver on 5000/7000, rapportd...). Quitting
    /// them breaks system features, so Mantle doesn't offer it.
    public static func isSystemExecutable(_ path: String?) -> Bool {
        guard let path, !path.isEmpty else { return false }
        return path.hasPrefix("/System/") || path.hasPrefix("/usr/libexec/") || path.hasPrefix("/usr/sbin/")
            || path.hasPrefix("/sbin/") || path.hasPrefix("/Library/Apple/")
    }
}
