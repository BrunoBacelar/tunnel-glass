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
  @Published var effective = [UUID: Profile]()
  var attempts = [UUID: Int]()
  @Published var sharedFile = UserDefaults.standard.string(forKey: "sharedFile").map {
    URL(fileURLWithPath: $0)
  }
  var snapshot: Data?
  var isEditing = false
  let localFile = URL.applicationSupportDirectory.appending(path: "Tunnel Glass/profiles.json")
  var active: [Profile] { profiles.filter { !$0.trash } }
  var connected: Int { sessions.values.filter { $0.ready }.count }
  init() {
    if sharedFile != nil || FileManager.default.fileExists(atPath: file.path) {
      do { try readLibrary(file) } catch {
        message = error.localizedDescription
        blocked = true
      }
    }
    _ = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in self?.refresh()
    }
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
  func running(_ p: Profile) -> Bool { sessions[p.id] != nil || pending[p.id] != nil }
  func status(_ p: Profile) -> String {
    if let s = sessions[p.id] { return s.ready ? "Ligado" : "A ligar…" }
    if pending[p.id] != nil { return "A tentar novamente…" }
    return errors.contains(p.id) ? "Falhou" : "Desligado"
  }
  func stop(_ p: Profile) {
    let id = p.id
    effective[id] = nil
    attempts[id] = nil
    pending[id] = nil
    if let s = sessions.removeValue(forKey: id) {
      logs[id] = s.log
      s.stop()
    }
    errors.remove(id)
  }
  func start(_ p: Profile) {
    guard !running(p), !p.trash else { return }
    let s = Session()
    let id = p.id
    errors.remove(id)
    sessions[id] = s
    s.onChange = { [weak self] in self?.objectWillChange.send() }
    s.onExit = { [weak self, weak s] code in
      guard let self, let s, self.sessions[id] === s else { return }
      self.logs[id] = s.log + "\nSSH · código \(code)"
      self.sessions[id] = nil
      let fatal = [
        "permission denied", "host key verification failed", "address already in use",
        "bad configuration", "too many authentication", "authentication failed",
      ].contains { s.log.lowercased().contains($0) }
      guard p.retry, !fatal, code != 0 || s.ready else {
        self.effective[id] = nil
        self.errors.insert(id)
        return
      }
      let ticket = UUID()
      self.pending[id] = ticket
      let n = s.ready ? 0 : min(5, self.attempts[id, default: 0])
      self.attempts[id] = n + 1
      DispatchQueue.main.asyncAfter(deadline: .now() + Double(2 << n)) {
        guard self.pending[id] == ticket else { return }
        self.pending[id] = nil
        self.start(p)
      }
    }
    do {
      if effective[id] == nil {
        let reserved = Set(effective.values.flatMap { $0.listeners.compactMap { Int($0.port) } })
        effective[id] = try p.resolving(reserved)
      }
      try s.start(effective[id] ?? p)
    } catch {
      effective[id] = nil
      sessions[id] = nil
      errors.insert(id)
      logs[id] = error.localizedDescription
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
