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
let watch = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { _ in
  if parent == 1 || getppid() != parent { exit(1) }
}
app.activate(ignoringOtherApps: true)
let result = alert.runModal()
if confirm {
  guard result == .alertSecondButtonReturn else { exit(1) }
  print("yes")
} else {
  guard result == .alertFirstButtonReturn else { exit(1) }
  print(field.stringValue)
}
