import Foundation

@main struct SyncTest {
  static func main() throws {
    let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: dir) }
    let file = dir.appending(path: "profiles.json")
    try Data("[]".utf8).write(to: file)
    let a = Library()
    let b = Library()
    for model in [a, b] {
      model.sharedFile = file
      try model.readLibrary(file)
    }
    let p = Profile(name: "Example", host: "example.org", rules: [])
    a.save([p])
    b.save([])
    precondition(b.message != nil)
    b.refresh()
    precondition(b.active.first?.id == p.id)
    b.save([])
    a.refresh()
    precondition(a.active.isEmpty)
    print("Sync PASS")
  }
}
