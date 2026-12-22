import Foundation

@main struct Probe {
  static func main() throws {
    let group = CommandLine.arguments[1]
    let a = Array(CommandLine.arguments.dropFirst())
    let lib = Library()
    lib.makeSession = {
      let s = Session()
      s.testExecutable = URL(fileURLWithPath: FileManager.default.currentDirectoryPath + "/Guard")
      return s
    }
    let t = Date()
    func emit(_ s: String) {
      print(String(format: "%.2f", Date().timeIntervalSince(t)), s)
      fflush(stdout)
    }
    func spin(_ duration: Double) { RunLoop.main.run(until: Date().addingTimeInterval(duration)) }
    func wait(_ duration: Double, _ predicate: () -> Bool) throws {
      let end = Date().addingTimeInterval(duration)
      while Date() < end && !predicate() { spin(0.05) }
      if !predicate() {
        emit("TIMEOUT \(lib.logs)")
        throw Issue("Timeout")
      }
    }
    func signal(_ mode: String) throws {
      try mode.write(toFile: "mode", atomically: true, encoding: .utf8)
      spin(0.12)
    }
    func ok(_ port: String) -> Bool {
      let task = Process()
      task.executableURL = URL(fileURLWithPath: "/usr/bin/curl")
      task.arguments = [
        "-q", "--noproxy", "*", "-fsS", "--max-time", "1", "http://127.0.0.1:" + port,
      ]
      task.standardOutput = FileHandle.nullDevice
      task.standardError = FileHandle.nullDevice
      try? task.run()
      task.waitUntilExit()
      return task.terminationStatus == 0
    }
    var p = Profile(
      name: "A", host: "127.0.0.1", port: a[1], user: "test", key: "client",
      options: "IdentitiesOnly=yes")
    p.rules = [Rule(port: a[4], destination: "127.0.0.1", target: a[3])]
    var b = p
    b.id = UUID()
    b.name = "B"
    b.port = a[2]
    b.rules[0].port = a[5]
    defer {
      lib.stop(p)
      lib.stop(b)
      spin(0.3)
    }
    var c = b
    c.id = UUID()
    c.name = "C"
    c.rules = [
      Rule(port: a[4], destination: "127.0.0.1", target: a[3]),
      Rule(port: a[7], destination: "127.0.0.1", target: a[3]),
    ]
    lib.start(p)
    lib.start(b)
    lib.start(c)
    try wait(7) { lib.connected == 3 }
    let original = lib.sessions[c.id]!.process.processIdentifier
    precondition(lib.waiting(c.rules[0], in: c) && !lib.waiting(c.rules[1], in: c))
    precondition(ok(a[7]) && ok(a[4]) && ok(a[5]))
    emit("Three masters, C joined with only its free port")
    lib.stop(p)
    try wait(5) { !lib.waiting(c.rules[0], in: c) }
    precondition(lib.sessions[c.id]?.process.processIdentifier == original && ok(a[7]) && ok(a[4]))
    emit("Released port added without restarting C")
    lib.stop(c)
    try wait(4) { !lib.running(c) }
    lib.start(p)
    try wait(8) { lib.connected == 2 }
    let baseline = lib.sessions[b.id]?.process.processIdentifier
    func report(_ s: String) {
      precondition(lib.sessions[b.id]?.process.processIdentifier == baseline && ok(a[5]))
      if lib.sessions[p.id]?.connected == true { precondition(ok(a[4])) }
      emit(
        "\(s) A=\(lib.status(p)) HTTP=\(ok(a[4])) B=\(lib.status(b)) HTTP=\(ok(a[5])) sameB=\(baseline==lib.sessions[b.id]?.process.processIdentifier)"
      )
    }
    report("start")
    if group == "ports" {
      var first = b
      first.id = UUID()
      first.name = "Batch 1"
      first.rules = a[8...].map { Rule(port: $0, destination: "127.0.0.1", target: a[3]) }
      var second = first
      second.id = UUID()
      second.name = "Batch 2"
      second.rules.append(Rule(port: a[7], destination: "127.0.0.1", target: a[3]))
      lib.start(first)
      lib.start(second)
      try wait(8) { lib.connected == 4 }
      precondition(lib.sessions[second.id]?.waiting.count == 24 && ok(a[7]))
      let batchPID = lib.sessions[second.id]?.process.processIdentifier
      for port in a[8...] { precondition(ok(port)) }
      lib.stop(first)
      try wait(14) { lib.sessions[second.id]?.waiting.isEmpty == true }
      precondition(lib.sessions[second.id]?.process.processIdentifier == batchPID)
      for port in a[7...] { precondition(ok(port)) }
      lib.stop(second)
      try wait(4) { !lib.running(second) }
      report("24 overlapping ports and one free, all 25 passed HTTP on release")
      var denied = b
      denied.id = UUID()
      denied.user = "denied"
      denied.rules = []
      lib.start(denied)
      try wait(4) { lib.errors.contains(denied.id) }
      precondition(lib.pending[denied.id] == nil)
      emit("Authentication failure stopped")
      var alias = b
      alias.id = UUID()
      alias.host = "remotealias"
      alias.rules = []
      lib.start(alias)
      spin(0.7)
      precondition(lib.sessions[alias.id]?.ready == false)
      try wait(6) { lib.sessions[alias.id]?.ready == true }
      precondition(ok(a[6]))
      lib.stop(alias)
      try wait(4) { !lib.running(alias) }
      emit("Delayed remote confirmation PASS")
      // Port 80 is refused by the test server. The local rule must still work.
      var remote = b
      remote.id = UUID()
      remote.rules = [
        Rule(mode: .remote, port: "80", destination: "127.0.0.1", target: a[3]),
        Rule(port: a[6], destination: "127.0.0.1", target: a[3]),
      ]
      remote.retry = false
      lib.start(remote)
      try wait(12) { lib.refused(remote.rules[0], in: remote) && ok(a[6]) }
      precondition(lib.waiting(remote.rules[0], in: remote))
      lib.stop(remote)
      try wait(4) { !lib.running(remote) }
      emit("Refused remote rule kept apart PASS")
      try signal("cut")
      try wait(6) { lib.pending[p.id] != nil }
      let fd = socket(AF_INET, SOCK_STREAM, 0)
      var addr = sockaddr_in()
      addr.sin_family = sa_family_t(AF_INET)
      addr.sin_port = UInt16(a[4])!.bigEndian
      addr.sin_addr.s_addr = inet_addr("127.0.0.1")
      var yes: Int32 = 1
      setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &yes, 4)
      let rc = withUnsafePointer(to: &addr) { ptr in
        ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.bind(fd, $0, 16) }
      }
      precondition(rc == 0 && listen(fd, 1) == 0)
      try signal("on")
      lib.start(p)
      try wait(4) { lib.sessions[p.id]?.connected == true }
      precondition(lib.waiting(p.rules[0], in: p))
      let owner = lib.sessions[p.id]!.process.processIdentifier
      close(fd)
      try wait(6) { lib.connected == 2 }
      try wait(6) { !lib.waiting(p.rules[0], in: p) }
      precondition(lib.sessions[p.id]?.process.processIdentifier == owner)
      report("port released")
      for _ in 0..<50 {
        lib.stop(p)
        lib.start(p)
        try wait(5) { lib.connected == 2 }
        precondition(ok(a[4]))
      }
      report("50 restarts")
      // This local forwarding is inherited entirely from a test ssh_config alias.
      alias.host = "fixedalias"
      lib.start(p)
      try wait(5) { lib.sessions[p.id]?.connected == true }
      lib.start(alias)
      try wait(4) { lib.pending[alias.id] != nil }
      lib.stop(p)
      try wait(7) { lib.sessions[alias.id]?.connected == true }
      precondition(ok(a[4]))
      lib.stop(alias)
      try wait(4) { !lib.running(alias) }
      emit("Alias conflict recovered PASS")
    } else if group == "network" {
      precondition(lib.sessions[p.id]?.log.contains("Permission denied") == true)
      try signal("cut")
      try wait(5) { lib.pending[p.id] != nil }
      report("cut")
      // Another profile must not take the port while its owner reconnects.
      var rival = b
      rival.id = UUID()
      rival.rules = [Rule(port: a[4], destination: "127.0.0.1", target: a[3])]
      lib.start(rival)
      try wait(4) { lib.sessions[rival.id]?.connected == true }
      spin(2.5)
      precondition(lib.waiting(rival.rules[0], in: rival) && !ok(a[4]))
      try signal("on")
      lib.networkChanged()
      try wait(8) { lib.connected == 3 }
      precondition(lib.waiting(rival.rules[0], in: rival) && !lib.waiting(p.rules[0], in: p))
      lib.stop(rival)
      try wait(4) { !lib.running(rival) }
      emit("Port reserved for its owner during the outage PASS")
      try wait(8) { lib.connected == 2 }
      report("recovery after banner")
      try signal("blackhole")
      try wait(24) { lib.pending[p.id] != nil }
      report("silent loss detected")
      try signal("on")
      try wait(10) { lib.connected == 2 }
      report("back")
      // Keep the second SSH transport healthy during simulated path changes.
      try signal("blackhole")
      for _ in 0..<8 { lib.networkChanged() }
      try wait(3) { lib.sessions[p.id]?.checking == true }
      try wait(11) { lib.pending[p.id] != nil }
      report("route changed")
      try signal("on")
      lib.networkChanged()
      try wait(4) { lib.sessions[p.id]?.connected == true }
      try wait(8) { lib.connected == 2 }
      report("wake")
      lib.attempts[p.id] = 5
      try signal("cut")
      try wait(4) { lib.pending[p.id] != nil }
      try signal("on")
      lib.networkChanged()
      try wait(3) { lib.sessions[p.id]?.connected == true }
      try wait(8) { lib.connected == 2 }
      report("wake bypassed long delay")
    } else {
      // A long keepalive must not delay checks after a network change.
      lib.stop(p)
      try wait(4) { !lib.running(p) }
      p.options += "\nServerAliveInterval=15"
      lib.start(p)
      try wait(8) { lib.connected == 2 }
      spin(1)
      let slowPID = lib.sessions[p.id]?.process.processIdentifier
      lib.networkChanged()
      try wait(2) { lib.sessions[p.id]?.checking == true }
      try wait(2) { lib.connected == 2 }
      spin(0.5)
      precondition(lib.sessions[p.id]?.process.processIdentifier == slowPID)
      precondition(lib.sessions[p.id]?.log.contains("open failed") == false)
      report("healthy session answered the active check")
      let link = Transport.find(under: lib.sessions[p.id]!.process.processIdentifier)!
      precondition(link.remote == "127.0.0.1" && link.port == UInt16(a[1])! && !link.addressLost)
      // A server that accepts new connections proves that the old one is dead.
      try signal("blackhole")
      var began = Date()
      lib.networkChanged()
      try wait(7) { lib.pending[p.id] != nil }
      emit(String(format: "dead session replaced in %.1f s", Date().timeIntervalSince(began)))
      try signal("on")
      try wait(6) { lib.connected == 2 }
      report("recovered after comparison")
      // Losing the local address restarts the session at once.
      try signal("blackhole")
      began = Date()
      Transport.simulatedLoss = link.port
      let lost = lib.sessions[p.id]?.process.processIdentifier
      lib.networkChanged()
      try wait(2) { lib.sessions[p.id]?.process.processIdentifier != lost }
      Transport.simulatedLoss = nil
      try signal("on")
      try wait(5) { lib.connected == 2 }
      emit(String(format: "lost address recovered in %.1f s", Date().timeIntervalSince(began)))
      // The address disappears for a moment and returns. Keep the same session.
      let kept = lib.sessions[p.id]?.process.processIdentifier
      try signal("hold")
      Transport.simulatedLoss = link.port
      lib.networkChanged()
      spin(5)
      precondition(lib.sessions[p.id]?.checking == true)
      Transport.simulatedLoss = nil
      try signal("on")
      try wait(4) { lib.connected == 2 }
      precondition(lib.sessions[p.id]?.process.processIdentifier == kept)
      report("brief outage kept the session")
      // While the server is unreachable, another change extends the check.
      try signal("dark")
      lib.networkChanged()
      spin(5)
      lib.networkChanged()
      spin(5)
      precondition(lib.sessions[p.id]?.checking == true, "deadline not extended")
      try wait(11) { lib.pending[p.id] != nil }
      report("route changed with 15 s keepalive")
      try signal("on")
      lib.networkChanged()
      try wait(8) { lib.connected == 2 }
      report("recovered with 15 s keepalive")
      try signal("cut")
      try wait(4) { lib.pending[p.id] != nil }
      lib.stop(p)
      try signal("on")
      lib.networkChanged()
      spin(3)
      precondition(!lib.running(p))
      report("cancel")
      p.retry = false
      lib.start(p)
      try wait(10) { lib.connected == 2 }
      try signal("cut")
      spin(0.6)
      try signal("on")
      spin(3)
      precondition(!lib.running(p))
      report("retry disabled")
    }
    var done = false
    lib.shutdown { done = true }
    try wait(5) { done }
    precondition(lib.sessions.isEmpty)
    emit("PASS")
  }
}
