import Network
import SwiftUI
import UniformTypeIdentifiers

final class Library: ObservableObject {
  static let shared = Library()
  var started = false
  @Published var profiles = [Profile]()
  @Published var sessions = [UUID: Session]()
  @Published var pending = [UUID: UUID]()
  @Published var logs = [UUID: String]()
  @Published var errors = Set<UUID>()
  @Published var message: String?
  var attempts = [UUID: Int]()
  @Published var sharedFile = UserDefaults.standard.string(forKey: "sharedFile").map {
    URL(fileURLWithPath: $0)
  }
  var snapshot: Data?
  var isEditing = false
  let localFile = URL.applicationSupportDirectory.appending(path: "Tunnel Glass/profiles.json")
  var active: [Profile] { profiles.filter { !$0.trash } }
  var connected: Int { sessions.values.filter { $0.connected }.count }
  init() {
    #if TEST_LOCAL
      sharedFile = nil
      return
    #else
      if sharedFile != nil || FileManager.default.fileExists(atPath: file.path) {
        do { try readLibrary(file) } catch {
          message = error.localizedDescription
          blocked = true
        }
      }
      _ = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
        self?.refresh()
      }
    #endif
  }
  var blocked = false
  func save(_ items: [Profile]) {
    guard !blocked else {
      message =
        "Não foi possível ler profiles.json. A escrita foi bloqueada para proteger os dados."
      return
    }
    do {
      if sharedFile != nil {
        guard try Data(contentsOf: file) == snapshot else {
          throw Issue(
            "A biblioteca mudou noutro Mac. Desliga os túneis e volta a editar após a atualização.")
        }
      } else {
        try FileManager.default.createDirectory(
          at: file.deletingLastPathComponent(), withIntermediateDirectories: true,
          attributes: [.posixPermissions: 0o700])
      }
      let data = try JSONEncoder().encode(items)
      try data.write(to: file, options: .atomic)
      snapshot = data
      profiles = items
    } catch { message = error.localizedDescription }
  }
  func update(_ p: Profile) {
    var items = profiles
    if let i = items.firstIndex(where: { $0.id == p.id }) { items[i] = p } else { items.append(p) }
    save(items)
  }
  private var wanted = [UUID: Profile]()
  // Keep the original route reserved across network outages. Another profile
  // must never silently receive that profile's traffic while it reconnects.
  private var priority = [UUID]()
  private var established = Set<UUID>()
  private var attachIndividually = Set<UUID>()
  private func blockedByEarlier(_ rule: Rule, profile p: Profile) -> Bool {
    for id in priority {
      if id == p.id { break }
      guard let earlier = wanted[id] else { continue }
      for existing in earlier.rules where existing.disabled != true {
        if rule.overlaps(existing, server: p, other: earlier) { return true }
      }
    }
    return false
  }
  private func release(_ id: UUID) {
    wanted[id] = nil
    attempts[id] = nil
    priority.removeAll { $0 == id }
    established.remove(id)
    attachIndividually.remove(id)
  }
  func waiting(_ rule: Rule, in p: Profile) -> Bool {
    sessions[p.id]?.waiting.contains(where: { $0.id == rule.id }) == true
  }
  func refused(_ rule: Rule, in p: Profile) -> Bool { sessions[p.id]?.refused(rule) == true }
  private var waitingForPort = Set<UUID>()
  private var shutdownReply: (() -> Void)?
  private var quitting = false
  private var activity: NSObjectProtocol?
  private var monitor: NWPathMonitor?
  private var wake: NSObjectProtocol?
  private var networkEvent: DispatchWorkItem?
  #if TEST_LOCAL
    var makeSession: () -> Session = { Session() }
  #endif

  func observeNetwork() {
    guard monitor == nil else { return }
    let path = NWPathMonitor()
    monitor = path
    // The first update reports the current state, not a change.
    var initial = true
    path.pathUpdateHandler = { [weak self] _ in
      if initial {
        initial = false
        return
      }
      DispatchQueue.main.async { self?.networkChanged() }
    }
    path.start(queue: .main)
    wake = NSWorkspace.shared.notificationCenter.addObserver(
      forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
    ) { [weak self] _ in self?.networkChanged() }
  }

  func networkChanged() {
    networkEvent?.cancel()
    let event = DispatchWorkItem { [weak self] in
      guard let self, !self.quitting else { return }
      for (id, s) in self.sessions {
        s.pathChanged(retry: self.wanted[id]?.retry == true)
      }
      for id in Array(self.pending.keys) {
        guard let p = self.wanted[id] else { continue }
        self.attempts[id] = nil
        self.schedule(p, delay: Double.random(in: 0.03...0.45))
      }
    }
    networkEvent = event
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.75, execute: event)
  }

  private func keepResponsive() {
    if wanted.isEmpty && sessions.isEmpty {
      if let activity {
        ProcessInfo.processInfo.endActivity(activity)
        self.activity = nil
      }
    } else if activity == nil {
      activity = ProcessInfo.processInfo.beginActivity(
        options: .userInitiatedAllowingIdleSystemSleep, reason: "Supervisão dos túneis SSH")
    }
  }

  func shutdown(_ reply: @escaping () -> Void) {
    quitting = true
    monitor?.cancel()
    networkEvent?.cancel()
    if let wake { NSWorkspace.shared.notificationCenter.removeObserver(wake) }
    wanted.removeAll()
    pending.removeAll()
    shutdownReply = reply
    for s in sessions.values { s.stop() }
    finishShutdown()
    DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in
      self?.finishShutdown(force: true)
    }
  }
  private func finishShutdown(force: Bool = false) {
    guard quitting, sessions.isEmpty || force else { return }
    let reply = shutdownReply
    shutdownReply = nil
    keepResponsive()
    reply?()
  }
  func running(_ p: Profile) -> Bool { sessions[p.id] != nil || wanted[p.id] != nil }
  func status(_ p: Profile) -> String {
    if let s = sessions[p.id] {
      if s.stopping { return "A desligar…" }
      if s.checking { return "A verificar a ligação…" }
      if s.ready && !s.waiting.isEmpty {
        let total = p.rules.filter { $0.disabled != true }.count
        return "Ligado · \(total-s.waiting.count)/\(total) portas"
      }
      return s.ready ? "Ligado" : "A ligar…"
    }
    if pending[p.id] != nil {
      if waitingForPort.contains(p.id) { return "A aguardar porta livre…" }
      return "A tentar novamente…"
    }
    return errors.contains(p.id) ? "Falhou" : "Desligado"
  }
  private func clearRetry(_ id: UUID) {
    pending[id] = nil
    waitingForPort.remove(id)
  }
  func stop(_ p: Profile) {
    let id = p.id
    release(id)
    clearRetry(id)
    errors.remove(id)
    sessions[id]?.stop()
    keepResponsive()
  }
  func start(_ p: Profile) {
    guard !quitting, !p.trash else { return }
    let id = p.id

    if let s = sessions[id] {
      if s.stopping { wanted[id] = p }
      return
    }
    errors.remove(id)
    clearRetry(id)
    wanted[id] = p
    keepResponsive()
    launch(p)
  }

  private func schedule(_ p: Profile, delay: Double) {
    let id = p.id
    let ticket = UUID()
    pending[id] = ticket
    DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
      guard let self, self.pending[id] == ticket, self.wanted[id] != nil, !self.quitting else {
        return
      }
      self.clearRetry(id)
      self.launch(p)
    }
  }

  private func failed(_ p: Profile, fatal: Bool = false, port: Bool = false, stable: Bool = false) {
    let id = p.id
    guard !fatal, p.retry, !quitting else {
      release(id)
      errors.insert(id)
      keepResponsive()
      return
    }
    if port { waitingForPort.insert(id) }
    let n = stable ? 0 : min(5, attempts[id, default: 0])
    attempts[id] = n + 1
    // Every attempt authenticates again, so repeated port conflicts back off too.
    let delay = max(port ? 3 : 2, Double(2 << n))
    schedule(p, delay: delay + Double.random(in: 0...0.25))
  }

  // OpenSSH can print a disconnect notice after the real cause, and a jump host
  // reports its own errors first. Search the closing lines for exact messages.
  // Banners and "Permission denied, please try again." must not match.
  static func needsAttention(_ lines: [String]) -> Bool {
    let last = lines.last ?? ""
    return lines.suffix(5).contains { line in
      [
        "permission denied (", "too many authentication failures", "host key verification failed",
      ].contains(where: line.contains)
        || (line.hasPrefix("bind [") && line.hasSuffix(": permission denied"))
    }
      || [
        "bad configuration", "authentication failed", "bad owner or permissions",
        "invalid format", "no matching host key type", "no matching key exchange",
        "unsupported option", "bad port", "bad forwarding",
      ].contains(where: last.contains)
  }

  private func launch(_ p: Profile) {
    let id = p.id
    guard !quitting, sessions[id] == nil, wanted[id] != nil else { return }
    #if TEST_LOCAL
      let s = makeSession()
    #else
      let s = Session()
    #endif
    if !priority.contains(id) { priority.append(id) }
    var initial = p
    s.waiting = p.rules.filter {
      $0.disabled != true
        && (attachIndividually.contains(id) || blockedByEarlier($0, profile: p) || $0.busy)
    }
    initial.rules.removeAll { rule in s.waiting.contains(where: { $0.id == rule.id }) }
    s.mayClaim = { [weak self] rule in self?.blockedByEarlier(rule, profile: p) == false }
    sessions[id] = s
    s.onChange = { [weak self] in self?.objectWillChange.send() }
    s.onExit = { [weak self, weak s] code in
      guard let self, let s, self.sessions[id] === s else { return }
      self.logs[id] = s.log + "\nSSH · código \(code)"
      self.sessions[id] = nil
      if s.ready && self.wanted[id] != nil { self.established.insert(id) }
      // An unreachable server that never authenticated must not monopolise
      // ports. Only reserve them during recovery of an established profile.
      if !self.established.contains(id) { self.priority.removeAll { $0 == id } }
      defer {
        self.keepResponsive()
        self.finishShutdown()
      }
      guard let next = self.wanted[id], !self.quitting else { return }
      if s.stopping && !s.timedOut {
        self.launch(next)
        return
      }
      // Cancelling one prompt does not matter if a later method succeeded.
      if s.cancelled && !s.ready {
        self.release(id)
        return
      }
      // The network already changed, so the first new attempt need not wait.
      if s.routeLost && next.retry {
        self.schedule(next, delay: Double.random(in: 0.05...0.3))
        return
      }
      let lines = s.log.lowercased().split(whereSeparator: { $0.isNewline }).map(String.init)
      let diagnostic = lines.last ?? ""
      let fatal = !s.ready && !s.timedOut && Self.needsAttention(lines)
      let conflict =
        !s.ready
        && (s.log.lowercased().contains("address already in use")
          || diagnostic.contains("remote port forwarding failed"))
      // A listener can appear between the preflight and bind. If OpenSSH
      // rejected the batch, attach individual rules on the next master.
      if conflict && !next.rules.isEmpty {
        let first = self.attachIndividually.insert(id).inserted
        // Without automatic retry, still connect once with the free ports.
        if first && !next.retry {
          self.launch(next)
          return
        }
      }
      self.failed(next, fatal: fatal, port: conflict, stable: s.stable)
    }
    do {
      // Validate deferred rules too, before they can reach the control socket.
      _ = try p.arguments(socket: s.socket)
      try s.start(initial)
    } catch {
      if !established.contains(id) { priority.removeAll { $0 == id } }
      sessions[id] = nil
      logs[id] = error.localizedDescription
      failed(p, fatal: error is Issue)
    }
  }
  func loadFile() {
    let panel = NSOpenPanel()
    panel.allowedContentTypes = [.json]
    guard panel.runModal() == .OK, let url = panel.url else { return }
    do {
      var items = try JSONDecoder().decode([Profile].self, from: Data(contentsOf: url))
      for i in items.indices {
        items[i].id = UUID()
        items[i].auto = false
        items[i].trash = false
        for j in items[i].rules.indices { items[i].rules[j].id = UUID() }
        _ = try items[i].arguments(socket: "test")
      }
      save(profiles + items)
    } catch { message = error.localizedDescription }
  }
  func export(_ items: [Profile]) {
    let panel = NSSavePanel()
    panel.nameFieldStringValue = "Tunnel Glass.json"
    guard panel.runModal() == .OK, let url = panel.url else { return }
    do { try JSONEncoder().encode(items).write(to: url, options: .atomic) } catch {
      message = error.localizedDescription
    }
  }
  func aliases() -> [String] {
    let url = URL.homeDirectory.appending(path: ".ssh/config")
    guard let text = try? String(contentsOf: url, encoding: .utf8) else { return [] }
    var result = Set<String>()
    for line in text.components(separatedBy: .newlines) {
      let words = line.prefix { $0 != "#" }.split { $0.isWhitespace || $0 == "=" }
      if words.first?.lowercased() == "host" {
        for w in words.dropFirst()
        where w.range(of: "^[A-Za-z0-9_][A-Za-z0-9_.-]*$", options: .regularExpression) != nil {
          result.insert(String(w))
        }
      }
    }
    return result.sorted()
  }
}
