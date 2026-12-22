import Darwin
import Foundation

// Probe loopback only. OpenSSH still makes the definitive bind.
private func occupied(_ port: Int) -> Bool {
  guard let number = UInt16(exactly: port), number > 0 else { return false }
  let fd = socket(AF_INET, SOCK_STREAM, 0)
  guard fd >= 0 else { return false }
  defer { close(fd) }
  var address = sockaddr_in()
  address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
  address.sin_family = sa_family_t(AF_INET)
  address.sin_addr.s_addr = inet_addr("127.0.0.1")
  address.sin_port = number.bigEndian
  return withUnsafePointer(to: &address) { ptr in
    ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) {
      Darwin.bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) < 0 && errno == EADDRINUSE
    }
  }
}

enum Mode: String, Codable, CaseIterable {
  case local = "L"
  case remote = "R"
  case socks = "D"
  var title: String {
    switch self {
    case .local: return "Local"
    case .remote: return "Remoto"
    case .socks: return "SOCKS"
    }
  }
}

struct Rule: Identifiable, Codable {
  var id = UUID()
  var mode = Mode.local
  var bind = "127.0.0.1", port = "", destination = "localhost", target = ""
  var disabled: Bool?
  var spec: String { "\(bind):\(port)" + (mode == .socks ? "" : ":\(destination):\(target)") }
}

struct Profile: Identifiable, Codable {
  var id = UUID()
  var name = "", host = "", port = "", user = "", key = "", jump = "", tags = "", options = ""
  var auto = false, retry = true, pin = false, trash = false, compression = false, agent = false
  var rules = [Rule()]
  var keyHint: String?
  var listeners: [Rule] { rules.filter { $0.disabled != true && $0.mode != .remote } }
  func resolving(_ reserved: Set<Int>) throws -> Profile {
    var copy = self
    var used = reserved
    let preferred = Set(listeners.compactMap { Int($0.port) })
    for i in rules.indices {
      let r = rules[i]
      guard r.disabled != true, r.mode != .remote, let port = Int(r.port) else { continue }
      if used.contains(port) || (r.bind == "127.0.0.1" && occupied(port)) {
        guard
          let free = (10000...49151).first(where: {
            !used.contains($0) && !preferred.contains($0) && !occupied($0)
          })
        else { throw Issue("Sem portas alternativas disponíveis.") }
        copy.rules[i].port = String(free)
        used.insert(free)
      } else {
        used.insert(port)
      }
    }
    return copy
  }
  var labels: [String] {
    tags.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter {
      !$0.isEmpty
    }
  }
  var endpoint: String {
    (user.isEmpty ? "" : user + "@") + host + (port.isEmpty ? "" : ":" + port)
  }
  static let allowed =
    "AddressFamily BindAddress Ciphers MACs KexAlgorithms HostKeyAlgorithms PubkeyAcceptedAlgorithms IdentitiesOnly PreferredAuthentications CertificateFile ConnectTimeout ServerAliveInterval ServerAliveCountMax TCPKeepAlive IPQoS LogLevel AddKeysToAgent UseKeychain"
    .components(separatedBy: " ")
  func arguments(socket: String) throws -> [String] {
    func valid(_ s: String, _ pattern: String) -> Bool {
      !s.contains(where: { $0.isNewline })
        && s.range(of: "^" + pattern + "$", options: .regularExpression) != nil
    }
    func number(_ s: String) -> Bool { valid(s, "[0-9]+") && UInt16(s) ?? 0 > 0 }
    let address = "[a-zA-Z0-9_][a-zA-Z0-9_.:-]*"
    guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, valid(host, address),
      user.isEmpty || valid(user, "[a-zA-Z0-9_][a-zA-Z0-9_.-]*"),
      port.isEmpty || number(port)
    else { throw Issue("Verifica o nome, servidor, utilizador e porta SSH.") }
    var a = [
      "-N", "-M", "-S", socket, "-oControlPersist=no", "-oExitOnForwardFailure=yes",
      "-oStrictHostKeyChecking=ask", "-oPermitLocalCommand=no", "-oForkAfterAuthentication=no",
    ]
    #if TEST_LOCAL
      a += ["-F", "/dev/null", "-oUserKnownHostsFile=known"]
    #else
      let trust = URL.applicationSupportDirectory.appending(path: "Tunnel Glass/known_hosts")
      if FileManager.default.fileExists(atPath: trust.path) {
        a.append(
          "-oUserKnownHostsFile=~/.ssh/known_hosts ~/.ssh/known_hosts2 \"~/Library/Application Support/Tunnel Glass/known_hosts\""
        )
      }
    #endif
    if !port.isEmpty { a += ["-p", port] }
    if !user.isEmpty { a += ["-l", user] }
    if !key.isEmpty { a += ["-i", (key as NSString).expandingTildeInPath] }
    if !jump.isEmpty {
      guard valid(jump, "[a-zA-Z0-9_][a-zA-Z0-9_.,@:\\[\\]-]*") else {
        throw Issue("ProxyJump inválido.")
      }
      a += ["-J", jump]
    }
    if agent { a.append("-A") }
    if compression { a.append("-C") }
    for line in options.split(whereSeparator: { $0.isNewline }) {
      let pair = line.split(separator: "=", maxSplits: 1).map {
        $0.trimmingCharacters(in: .whitespaces)
      }
      guard pair.count == 2,
        Self.allowed.contains(where: { $0.lowercased() == pair[0].lowercased() }),
        valid(pair[1], "[^\\s]+")
      else { throw Issue("Opção inválida. Usa Nome=valor, uma por linha.") }
      a += ["-o", pair.joined(separator: "=")]
    }
    a += [
      "-oServerAliveInterval=20", "-oServerAliveCountMax=3", "-oConnectTimeout=15",
      "-oUseKeychain=yes",
    ]
    for rule in rules where rule.disabled != true {
      func node(_ s: String) -> Bool { valid(s, "([a-zA-Z0-9_.-]+|\\[[a-fA-F0-9:]+\\])") }
      guard node(rule.bind), number(rule.port),
        rule.mode == .socks || (node(rule.destination) && number(rule.target))
      else { throw Issue("Verifica os endereços e portas das regras (1–65535).") }
      a += ["-" + rule.mode.rawValue, rule.spec]
    }
    return a + ["--", host]
  }
}

struct Issue: LocalizedError {
  var errorDescription: String?
  init(_ text: String) { errorDescription = text }
}

final class Session {
  let process = Process()
  let folder = "/tmp/tg-" + UUID().uuidString
  var socket: String { folder + "/s" }
  var ready = false
  var log = ""
  var onChange: () -> Void = {}
  var onExit: (Int32) -> Void = { _ in }
  private var timer: Timer?
  func start(_ p: Profile) throws {
    let args = try p.arguments(socket: socket)
    try FileManager.default.createDirectory(
      atPath: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    let pipe = Pipe()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/ssh")
    process.arguments = args
    var env = ProcessInfo.processInfo.environment
    if let helper = Bundle.main.path(forAuxiliaryExecutable: "Ask") {
      env["SSH_ASKPASS"] = helper
      env["SSH_ASKPASS_REQUIRE"] = "force"
      env["TG_HOST"] = p.endpoint
    }
    process.environment = env
    process.standardInput = FileHandle.nullDevice
    process.standardError = pipe
    pipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
      let data = handle.availableData
      if data.isEmpty {
        handle.readabilityHandler = nil
        return
      }
      DispatchQueue.main.async { [weak self] in
        guard let self else { return }
        self.log = String((self.log + String(decoding: data, as: UTF8.self)).suffix(16000))
        self.onChange()
      }
    }
    let path = folder
    process.terminationHandler = { [weak self] proc in
      try? FileManager.default.removeItem(atPath: path)
      DispatchQueue.main.async { [weak self] in
        self?.timer?.invalidate()
        self?.onExit(proc.terminationStatus)
      }
    }
    do { try process.run() } catch {
      try? FileManager.default.removeItem(atPath: path)
      throw error
    }
    timer = Timer.scheduledTimer(withTimeInterval: 0.35, repeats: true) { [weak self] t in
      guard let self, self.process.isRunning else {
        t.invalidate()
        return
      }
      if FileManager.default.fileExists(atPath: self.socket) {
        self.ready = true
        t.invalidate()
        self.onChange()
      }
    }
  }
  func stop() {
    timer?.invalidate()
    if process.isRunning { process.terminate() }
  }
}
