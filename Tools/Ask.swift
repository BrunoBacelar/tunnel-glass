import AppKit

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let env = ProcessInfo.processInfo.environment
let prompt = CommandLine.arguments.dropFirst().joined(separator: " ")
let confirm = env["SSH_ASKPASS_PROMPT"] == "confirm" || prompt.contains("(yes/no")
let info = env["SSH_ASKPASS_PROMPT"] == "none"
let alert = NSAlert()
alert.messageText = "Tunnel Glass · " + (env["TG_HOST"] ?? "SSH")
alert.informativeText = prompt
let field = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 350, height: 24))
if !confirm && !info {
  alert.accessoryView = field
  alert.window.initialFirstResponder = field
}
alert.addButton(withTitle: confirm ? "Recusar" : "OK")
if !info { alert.addButton(withTitle: confirm ? "Confiar" : "Cancelar") }
let parent = getppid()
let folder = env["TG_FOLDER"].map { URL(fileURLWithPath: $0) }
let marker = folder?.appending(path: "asking")
func clear() { if let marker { try? FileManager.default.removeItem(at: marker) } }
func cancel() -> Never {
  if let folder { try? Data().write(to: folder.appending(path: "cancelled")) }
  clear()
  exit(1)
}
if parent == 1 { exit(1) }
if let marker { try? String(getpid()).write(to: marker, atomically: true, encoding: .utf8) }
let watch = Timer(timeInterval: 0.25, repeats: true) { _ in
  if getppid() != parent {
    clear()
    exit(1)
  }
}
RunLoop.main.add(watch, forMode: .common)
RunLoop.main.add(watch, forMode: .modalPanel)
app.activate(ignoringOtherApps: true)
let result = alert.runModal()
clear()
if confirm {
  guard result == .alertSecondButtonReturn else { cancel() }
  print("yes")
} else {
  guard result == .alertFirstButtonReturn else { cancel() }
  print(field.stringValue)
}
