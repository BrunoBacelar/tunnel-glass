import AppKit

extension Library {
  var file: URL { sharedFile ?? localFile }

  func selectSharedFile() {
    let alert = NSAlert()
    alert.messageText = "Biblioteca sincronizada"
    alert.informativeText =
      "Escolhe uma pasta privada do iCloud Drive ou de outro serviço de sincronização. Os perfis, incluindo o lixo, ficam em texto simples. Uma biblioteca existente substitui a vista local. A ligação automática fica suspensa nesta vista. As alterações externas são lidas quando todos os túneis estiverem desligados."
    alert.addButton(withTitle: "Escolher pasta…")
    alert.addButton(withTitle: "Cancelar")
    guard alert.runModal() == .alertFirstButtonReturn else { return }
    let panel = NSOpenPanel()
    panel.canChooseDirectories = true
    panel.canChooseFiles = false
    panel.canCreateDirectories = true
    guard panel.runModal() == .OK, let url = panel.url else { return }
    let target = url.appending(path: "Tunnel Glass.json")
    do {
      if !FileManager.default.fileExists(atPath: target.path) {
        try JSONEncoder().encode(profiles).write(to: target, options: .withoutOverwriting)
      }
      try readLibrary(target)
      sharedFile = target
      UserDefaults.standard.set(target.path, forKey: "sharedFile")
    } catch { message = error.localizedDescription }
  }

  func useLocal() {
    do {
      if FileManager.default.fileExists(atPath: localFile.path) {
        try readLibrary(localFile)
      } else {
        profiles = []
        blocked = false
      }
      sharedFile = nil
      UserDefaults.standard.removeObject(forKey: "sharedFile")
    } catch { message = error.localizedDescription }
  }

  func readLibrary(_ url: URL) throws {
    let data = try Data(contentsOf: url)
    let items = try JSONDecoder().decode([Profile].self, from: data)
    guard Set(items.map(\.id)).count == items.count else {
      throw Issue("Perfis com identificadores repetidos.")
    }
    for p in items {
      _ = try p.arguments(socket: "check")
      guard Set(p.rules.map(\.id)).count == p.rules.count else { throw Issue("Regras repetidas.") }
    }
    snapshot = data
    profiles = items
    blocked = false
  }

  func refresh() {
    guard let url = sharedFile, sessions.isEmpty, pending.isEmpty, !isEditing else { return }
    do {
      if try Data(contentsOf: url) != snapshot || blocked { try readLibrary(url) }
    } catch {
      if !blocked { message = error.localizedDescription }
      blocked = true
    }
  }
}
