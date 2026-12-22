import Darwin
import Foundation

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
  var labels: [String] {
    tags.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter {
      !$0.isEmpty
    }
  }
  var endpoint: String {
    (user.isEmpty ? "" : user + "@") + host + (port.isEmpty ? "" : ":" + port)
  }
  // OpenSSH keeps the first value it receives for an option.
  func option(_ name: String) -> String? {
    for line in options.split(whereSeparator: { $0.isNewline }) {
      let pair = line.split(separator: "=", maxSplits: 1).map {
        $0.trimmingCharacters(in: .whitespaces)
      }
      if pair.count == 2 && pair[0].lowercased() == name.lowercased() { return pair[1] }
    }
    return nil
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
      "-oLogVerbose=*ssh_confirm_remote_forward*,*forwarding_success*,*ssh_packet_read_poll2*,*ssh_init_forwarding*",
      "-N", "-M", "-S", socket, "-oControlPersist=no", "-oExitOnForwardFailure=yes",
      "-oStrictHostKeyChecking=ask", "-oPermitLocalCommand=no", "-oForkAfterAuthentication=no",
    ]
    #if TEST_LOCAL
      a += [
        "-F", FileManager.default.fileExists(atPath: "test_config") ? "test_config" : "/dev/null",
        "-oUserKnownHostsFile=known", "-oBatchMode=yes",
      ]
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
      "-oServerAliveInterval=5", "-oServerAliveCountMax=3", "-oConnectTimeout=15",
      "-oUseKeychain=yes",
    ]
    var local = Set<String>()
    for rule in rules where rule.disabled != true {
      if rule.mode != .remote && !local.insert(rule.bind + ":" + rule.port).inserted {
        throw Issue("Escuta local repetida: " + rule.bind + ":" + rule.port)
      }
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

// Only packet arrival times reach the UI. Never record traffic or packet traces.
// Read stderr serially, through EOF, before deciding whether an exit is fatal.
private final class SSHOutput {
  private var lastPacket = -Double.infinity
  private let ended = DispatchSemaphore(value: 0)
  func childExited() { ended.signal() }
  private var buffer = Data()
  private weak var session: Session?
  init(_ session: Session) { self.session = session }
  func read(_ handle: FileHandle) {
    var endTime: Double?
    var descriptor = pollfd(fd: handle.fileDescriptor, events: Int16(POLLIN), revents: 0)
    while true {
      let clock = ProcessInfo.processInfo.systemUptime
      if endTime == nil && ended.wait(timeout: .now()) == .success { endTime = clock + 1 }
      if let endTime, clock >= endTime { break }
      let rc = Darwin.poll(&descriptor, 1, 500)
      if rc == 0 || (rc < 0 && errno == EINTR) { continue }
      if rc < 0 { break }
      let chunk = handle.availableData
      buffer.append(chunk)
      var lines = [String]()
      var received = false
      while let end = buffer.firstIndex(of: 10) {
        let line = buffer[..<end]
        if line.starts(with: "debug3: packet.c:ssh_packet_read_poll2".utf8) {
          received = true
        } else {
          lines.append(String(decoding: line, as: UTF8.self))
        }
        buffer.removeSubrange(...end)
      }
      if buffer.count > 32768 || chunk.isEmpty {
        if !buffer.isEmpty { lines.append(String(decoding: buffer.suffix(16000), as: UTF8.self)) }
        buffer.removeAll()
      }
      let now = ProcessInfo.processInfo.systemUptime
      let notify = received && now - lastPacket > 0.25
      if notify { lastPacket = now }
      let eof = chunk.isEmpty
      if notify || !lines.isEmpty || eof {
        DispatchQueue.main.async { [weak session, lines] in
          session?.receive(lines, packet: notify ? now : nil, eof: eof)
        }
      }
      if eof { break }
    }
  }
}

final class Session {
  let process = Process()
  let folder = "/tmp/tg-" + UUID().uuidString
  var socket: String { folder + "/s" }
  private(set) var ready = false
  private(set) var stopping = false
  private(set) var checking = false
  private(set) var cancelled = false
  private(set) var timedOut = false
  private(set) var stable = false
  var connected: Bool { ready && !checking && !stopping }
  var log = ""
  var onChange: () -> Void = {}
  var onExit: (Int32) -> Void = { _ in }
  private var timer: Timer?
  private var exitCode: Int32?
  private var drained = false
  private var finished = false
  private var expectedRemote = false
  private var confirmed = false
  private var readyAt: Double?
  private var checkingSince: Double?
  private var lastPacket: Double?
  private var heartbeat = 5.0
  private(set) var patience = 8.0
  private var socketSeen = false
  private var lastTick = 0.0
  private var elapsed = 0.0
  private var now: Double { ProcessInfo.processInfo.systemUptime }
  var startupLimit = 45.0
  #if TEST_LOCAL
    var testExecutable: URL?
  #endif
  private var prompting: Bool {
    guard let text = try? String(contentsOfFile: folder + "/asking", encoding: .utf8),
      let pid = Int32(text.trimmingCharacters(in: .whitespacesAndNewlines)), pid > 1
    else { return false }
    return kill(pid, 0) == 0
  }
  func start(_ p: Profile) throws {
    let args = try p.arguments(socket: socket)
    listening = Set((p.rules + waiting).filter { $0.mode != .remote }.compactMap { UInt16($0.port) })
    expectedRemote = p.rules.contains { $0.disabled != true && $0.mode == .remote }
    // OpenSSH also accepts time expressions such as 1m. For an unrecognised
    // format, let OpenSSH implement its own timeout.
    if let interval = p.option("ServerAliveInterval") { heartbeat = Double(interval) ?? 0 }
    // A profile that tolerates more missed replies than the default gets a
    // proportionally longer check. A longer ConnectTimeout extends the startup.
    if let count = p.option("ServerAliveCountMax").flatMap(Double.init), count > 3 {
      patience += (count - 3) * heartbeat
    }
    if let limit = p.option("ConnectTimeout").flatMap(Double.init) {
      startupLimit = max(startupLimit, limit + 30)
    }
    try FileManager.default.createDirectory(
      atPath: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    let pipe = Pipe()
    #if TEST_LOCAL
      process.executableURL = testExecutable ?? URL(fileURLWithPath: "/usr/bin/ssh")
    #else
      guard let guardPath = Bundle.main.path(forAuxiliaryExecutable: "Guard") else {
        try? FileManager.default.removeItem(atPath: folder)
        throw Issue("Supervisor SSH em falta. Reinstala a aplicação.")
      }
      process.executableURL = URL(fileURLWithPath: guardPath)
    #endif
    process.arguments = args
    var env = ProcessInfo.processInfo.environment
    env["TG_FOLDER"] = folder
    env["LC_ALL"] = "C"
    if let helper = Bundle.main.path(forAuxiliaryExecutable: "Ask") {
      env["SSH_ASKPASS"] = helper
      env["SSH_ASKPASS_REQUIRE"] = "force"
      env["TG_HOST"] = p.endpoint
    }
    process.environment = env
    process.standardInput = FileHandle.nullDevice
    process.standardError = pipe
    let path = folder
    let output = SSHOutput(self)
    process.terminationHandler = { [weak self] proc in
      output.childExited()
      let code = proc.terminationStatus
      let rejected = FileManager.default.fileExists(atPath: path + "/cancelled")
      try? FileManager.default.removeItem(atPath: path)
      DispatchQueue.main.async { [weak self] in
        guard let self else { return }
        self.cancelled = rejected
        self.timer?.invalidate()
        self.exitCode = code
        self.finish()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
          self?.finish(force: true)
        }
      }
    }
    do { try process.run() } catch {
      try? FileManager.default.removeItem(atPath: folder)
      throw error
    }
    DispatchQueue.global(qos: .utility).async { output.read(pipe.fileHandleForReading) }
    lastTick = now
    let tick = Timer(timeInterval: 0.25, repeats: true) { [weak self] timer in
      guard let self, self.process.isRunning else {
        timer.invalidate()
        return
      }
      self.poll()
    }
    timer = tick
    RunLoop.main.add(tick, forMode: .common)
  }
  fileprivate func receive(_ lines: [String], packet: Double?, eof: Bool) {
    guard !finished else { return }
    if let packet { lastPacket = packet }
    var changed = false
    for line in lines {
      if line.hasPrefix("debug1: ssh.c:") {
        if line.contains("forwarding_success()")
          && line.contains("all expected forwarding replies received")
        {
          confirmed = true
        }
        if line.contains("ssh_init_forwarding()") && line.contains("Remote connections from") {
          expectedRemote = true
        }
        continue
      }
      if line.hasPrefix("debug1: packet.c:") { continue }
      if refusalExpected && line.hasPrefix("channel ") && line.contains(": open failed: ") {
        refusalExpected = false
        continue
      }
      log = String((log + line + "\n").suffix(16000))
      changed = true
    }
    if changed { onChange() }
    if eof {
      drained = true
      finish()
    }
  }
  private func finish(force: Bool = false) {
    guard !finished, let code = exitCode, drained || force else { return }
    finished = true
    onExit(code)
  }
  func pathChanged(retry: Bool = false) {
    guard !stopping else { return }
    guard ready else {
      // Restart an attempt whose TCP connection is still opening. One that
      // started after the change is already on the new route.
      if retry, elapsed > 1, !prompting, Transport.opening(under: process.processIdentifier) {
        routeLost = true
        timeout("A rede mudou durante a ligação.")
        return
      }
      // This attempt may still use the previous interface. Give it a short
      // grace period instead of the full startup limit.
      startupLimit = min(startupLimit, elapsed + 15)
      return
    }
    // If packet telemetry is unavailable, rely on OpenSSH keepalives instead
    // of discarding a healthy session on every path update.
    guard lastPacket != nil else { return }
    if !checking {
      checkingSince = now
      checkDeadline = now + patience
      lastDeadline = now + 2 * patience
      nextComparison = now + patience / 4
      checking = true
      probe()
      onChange()
    } else {
      // The network changed again, for example when Wi-Fi returns after wake.
      // Give TCP time to retransmit on the new path, within a fixed limit.
      checkDeadline = min(lastDeadline, now + patience)
    }
    // The address can return with the same network, so do not give up on it
    // until a new connection proves that the server is reachable another way.
    if transport?.addressLost == true { nextComparison = now }
  }
  // Ask the server to open a channel to its own closed port 1. Any answer,
  // normally a refusal, is an inbound packet, so a long ServerAliveInterval in
  // the profile does not delay the check. ProxyCommand=false stops this client
  // from opening its own connection if the control socket is gone.
  private var transport: Transport?
  private(set) var routeLost = false
  private var listening = Set<UInt16>()
  private var comparing = false
  private var nextComparison = 0.0
  // The network works if the server accepts a new connection. TCP waits about
  // as long as the interruption lasted before it retransmits, so give an existing
  // session that long to answer, unless its own address is gone.
  private func compare() {
    nextComparison = .infinity
    guard !comparing, let transport, let check = checkingSince else { return }
    comparing = true
    transport.reachable { [weak self] accepted in
      guard let self else { return }
      self.comparing = false
      guard self.checkingSince == check else { return }
      if accepted {
        if transport.addressLost {
          self.routeLost = true
          self.timeout("O endereço de rede usado por esta ligação já não existe.")
          return
        }
        let grace = max(self.patience * 3 / 8, self.now - check)
        self.checkDeadline = min(self.lastDeadline, self.now + grace)
        self.lastDeadline = self.checkDeadline
      } else {
        self.nextComparison = self.now + 1
      }
    }
  }
  private var probeTask: Process?
  private var refusalExpected = false
  private var nextProbe = 0.0
  private var checkDeadline = 0.0
  private var lastDeadline = 0.0
  private func probe() {
    guard probeTask == nil, process.isRunning else { return }
    nextProbe = now + 2
    let task = Process()
    task.executableURL = URL(fileURLWithPath: "/usr/bin/ssh")
    task.arguments = [
      "-F", "/dev/null", "-S", socket, "-oControlMaster=no", "-oBatchMode=yes",
      "-oProxyCommand=/usr/bin/false", "-W", "127.0.0.1:1", "--", "localhost",
    ]
    task.standardInput = FileHandle.nullDevice
    task.standardOutput = FileHandle.nullDevice
    task.standardError = FileHandle.nullDevice
    task.terminationHandler = { [weak self] task in
      DispatchQueue.main.async { [weak self] in
        if let self, self.probeTask === task { self.probeTask = nil }
      }
    }
    do {
      try task.run()
      probeTask = task
      refusalExpected = true
      DispatchQueue.main.asyncAfter(deadline: .now() + 8) { [weak task] in
        if let task, task.isRunning { task.terminate() }
      }
    } catch { log += error.localizedDescription + "\n" }
  }
  // Add a released rule to this master only. -O cannot fall back to a
  // separate SSH login. One request at a time keeps the UI responsive.
  var waiting = [Rule]()
  private var addTask: Process?
  private var retryPortsAt = 0.0
  private var refusals = [UUID: (count: Int, until: Double)]()
  func refused(_ rule: Rule) -> Bool { rule.mode == .remote && refusals[rule.id] != nil }
  var mayClaim: (Rule) -> Bool = { _ in false }
  private func activateWaiting(_ time: Double) {
    guard connected, !waiting.isEmpty, addTask == nil, time >= retryPortsAt else { return }
    retryPortsAt = time + 2
    guard let rule = waiting.first(where: {
      time >= refusals[$0.id]?.until ?? 0 && mayClaim($0) && !$0.busy
    }) else { return }
    let task = Process()
    task.executableURL = URL(fileURLWithPath: "/usr/bin/ssh")
    task.arguments = [
      "-F", "/dev/null", "-S", socket, "-O", "forward", "-oBatchMode=yes", "-" + rule.mode.rawValue,
      rule.spec, "--", "localhost",
    ]
    task.standardInput = FileHandle.nullDevice
    task.standardOutput = FileHandle.nullDevice
    task.standardError = FileHandle.nullDevice
    task.terminationHandler = { [weak self] task in
      DispatchQueue.main.async { [weak self] in
        guard let self, self.addTask === task else { return }
        self.addTask = nil
        guard self.process.isRunning, !self.stopping else { return }
        self.waiting.removeAll { $0.id == rule.id }
        if task.terminationStatus == 0 {
          self.log = String(
            (self.log + "\nPorta ativada: " + rule.bind + ":" + rule.port + "\n").suffix(16000))
          self.retryPortsAt = 0
          self.refusals[rule.id] = nil
        } else {
          self.waiting.append(rule)
          let count = (self.refusals[rule.id]?.count ?? 0) + 1
          self.refusals[rule.id] = (count, self.now + min(60, Double(1 << min(count, 6))))
        }
        self.onChange()
      }
    }
    do {
      try task.run()
      addTask = task
      DispatchQueue.main.asyncAfter(deadline: .now() + 12) { [weak task] in
        if let task, task.isRunning { task.terminate() }
      }
    } catch {
      log = error.localizedDescription
      onChange()
    }
  }
  private func poll() {
    guard !stopping else { return }
    let t = now
    if !ready {
      if !prompting { elapsed += t - lastTick }
      lastTick = t
      if (!expectedRemote || confirmed) && FileManager.default.fileExists(atPath: socket) {
        // The socket can appear before queued stderr lines that announce remote
        // forwards inherited from ssh_config. Let those lines arrive first.
        guard socketSeen else {
          socketSeen = true
          DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in self?.poll() }
          return
        }
        ready = true
        readyAt = t
        transport = Transport.find(under: process.processIdentifier, excluding: listening)
        onChange()
      } else if elapsed >= startupLimit {
        timeout("Tempo limite de ligação SSH excedido.")
      }
      return
    }
    activateWaiting(t)
    if !stable, let start = readyAt, t - start >= 30 { stable = true }
    // An inbound SSH packet (including a keepalive reply) proves the current
    // transport is live, unlike a local 'ssh -O check' response.
    if let start = checkingSince {
      if let lastPacket, lastPacket > start {
        checking = false
        checkingSince = nil
        onChange()
      } else if heartbeat > 0 && t >= checkDeadline {
        timeout("O servidor SSH deixou de responder.")
      } else if heartbeat == 0 && t - start >= 8 {
        checking = false
        checkingSince = nil
        onChange()
      } else if heartbeat > 0 && t >= nextComparison {
        compare()
      } else if t >= nextProbe {
        // Packet times are sampled, so one answer can go unnoticed. Ask again.
        probe()
      }
    } else if heartbeat > 0, let lastPacket, t - lastPacket > heartbeat + 2 {
      pathChanged()
    }
  }
  private func timeout(_ reason: String) {
    timedOut = true
    log += reason + "\n"
    stop()
  }
  func stop() {
    guard !stopping else { return }
    stopping = true
    if let addTask, addTask.isRunning { addTask.terminate() }
    if let probeTask, probeTask.isRunning { probeTask.terminate() }
    timer?.invalidate()
    onChange()
    if process.isRunning { process.terminate() }
    let task = process
    DispatchQueue.main.asyncAfter(deadline: .now() + 3.6) {
      if task.isRunning { kill(task.processIdentifier, SIGKILL) }
    }
  }
}

extension Rule {
  func overlaps(_ rhs: Rule, server: Profile, other: Profile) -> Bool {
    guard UInt16(port) == UInt16(rhs.port), (mode == .remote) == (rhs.mode == .remote) else {
      return false
    }
    if mode == .remote
      && (server.host.lowercased() != other.host.lowercased()
        || (server.port.isEmpty ? "22" : server.port) != (other.port.isEmpty ? "22" : other.port))
    {
      return false
    }
    let names = Set([bind.lowercased(), rhs.bind.lowercased()])
    return names.count == 1 || names.contains("0.0.0.0") || names.contains("[::]")
      || (names.contains("localhost") && (names.contains("127.0.0.1") || names.contains("[::1]")))
  }

  // Avoid repeated authentication while a saved loopback port belongs to another
  // listener. Never allocate a replacement. OpenSSH is authoritative at bind time.
  // SO_REUSEADDR lets a loopback listener shadow another program that listens on
  // every interface, so check the wildcard address as well.
  var busy: Bool {
    guard mode != .remote, ["127.0.0.1", "0.0.0.0", "localhost"].contains(bind),
      let number = UInt16(port), number > 0
    else { return false }
    return taken(number, "0.0.0.0") || (bind != "0.0.0.0" && taken(number, "127.0.0.1"))
  }
  private func taken(_ number: UInt16, _ host: String) -> Bool {
    let fd = socket(AF_INET, SOCK_STREAM, 0)
    guard fd >= 0 else { return false }
    defer { close(fd) }
    var reuse: Int32 = 1
    setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &reuse, socklen_t(MemoryLayout<Int32>.size))
    var address = sockaddr_in()
    address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
    address.sin_family = sa_family_t(AF_INET)
    address.sin_addr.s_addr = inet_addr(host)
    address.sin_port = number.bigEndian
    return withUnsafePointer(to: &address) { ptr in
      ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) {
        Darwin.bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) < 0 && errno == EADDRINUSE
      }
    }
  }
}
