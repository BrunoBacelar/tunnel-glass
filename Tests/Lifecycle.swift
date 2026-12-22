import Foundation

@main struct LifecycleTests {
  static func main() throws {
    let lib = Library()
    let temp = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: temp) }
    let script = temp.appending(path: "fixture")
    func fixture(_ text: String) throws {
      try ("#!/bin/sh\n" + text + "\n").write(to: script, atomically: true, encoding: .utf8)
      try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: script.path)
    }
    var limit = 5.0
    lib.makeSession = {
      let s = Session()
      s.testExecutable = script
      s.startupLimit = limit
      return s
    }
    let p = Profile(name: "test", host: "localhost", rules: [])
    func wait(_ seconds: Double, _ check: () -> Bool) {
      let end = Date().addingTimeInterval(seconds)
      while !check() && Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
      precondition(check(), "timeout: " + lib.status(p))
    }
    try fixture(
      """
      printf '%65536s\\n' x >&2
      echo 'Permission denied (publickey).' >&2
      exit 255
      """)
    for _ in 0..<200 {
      lib.start(p)
      wait(3) { lib.sessions.isEmpty }
      precondition(lib.pending.isEmpty && lib.errors.contains(p.id))
      precondition(lib.logs[p.id]?.contains("Permission denied") == true)
    }
    print("200 late stderr exits PASS")
    try fixture("echo 'Host key verification failed.' >&2; exit 255")
    lib.start(p)
    wait(2) { lib.sessions.isEmpty }
    precondition(lib.pending.isEmpty)
    lib.stop(p)
    // The cause is not always on the last line, and lookalikes must keep retrying.
    let closed = "echo 'Connection closed by UNKNOWN port 65535' >&2; exit 255"
    for (message, stops) in [
      ("Received disconnect from 192.0.2.1 port 22:2: Too many authentication failures", true),
      ("jump@192.0.2.1: Permission denied (publickey).", true),
      ("bind [127.0.0.1]:443: Permission denied", true),
      ("Permission denied for unauthorised users.", false),
      ("Permission denied, please try again.", false),
    ] {
      try fixture("echo '\(message)' >&2; " + closed)
      lib.start(p)
      wait(2) { lib.sessions.isEmpty }
      precondition(lib.errors.contains(p.id) == stops && (lib.pending[p.id] == nil) == stops, message)
      lib.stop(p)
    }
    print("Fatal error classification PASS")
    try fixture(
      "touch \"$TG_FOLDER/cancelled\" \"$TG_FOLDER/s\"; sleep 0.7; exit 255")
    lib.start(p)
    wait(2) { lib.sessions[p.id]?.ready == true }
    wait(2) { lib.sessions.isEmpty }
    precondition(lib.pending[p.id] != nil)
    lib.stop(p)
    try fixture("touch \"$TG_FOLDER/cancelled\"; exit 255")
    lib.start(p)
    wait(2) { lib.sessions.isEmpty }
    precondition(lib.pending[p.id] == nil && !lib.running(p))
    print("Cancelled prompt PASS")
    var patient = p
    patient.options = "serveraliveinterval=5\nServerAliveCountMax=12\nConnectTimeout=90"
    try fixture("exec sleep 5")
    lib.start(patient)
    let tuned = lib.sessions[p.id]!
    precondition(tuned.patience == 53 && tuned.startupLimit == 120)
    lib.stop(patient)
    wait(4) { lib.sessions.isEmpty }
    print("Profile timeouts PASS")
    for family in [AF_INET, AF_INET6] {
      let fd = socket(family, SOCK_STREAM, 0)
      var port: UInt16 = 0
      if family == AF_INET {
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        var size = socklen_t(MemoryLayout<sockaddr_in>.size)
        withUnsafeMutablePointer(to: &address) { ptr in
          ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) {
            precondition(Darwin.bind(fd, $0, size) == 0 && listen(fd, 1) == 0)
            getsockname(fd, $0, &size)
          }
        }
        port = UInt16(bigEndian: address.sin_port)
      } else {
        var address = sockaddr_in6()
        address.sin6_family = sa_family_t(AF_INET6)
        var size = socklen_t(MemoryLayout<sockaddr_in6>.size)
        withUnsafeMutablePointer(to: &address) { ptr in
          ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) {
            precondition(Darwin.bind(fd, $0, size) == 0 && listen(fd, 1) == 0)
            getsockname(fd, $0, &size)
          }
        }
        port = UInt16(bigEndian: address.sin6_port)
      }
      let rule = Rule(port: String(port))
      precondition(rule.busy, "wildcard listener missed, family \(family)")
      close(fd)
      precondition(!rule.busy)
    }
    print("Wildcard listeners PASS")
    try fixture("touch \"$TG_FOLDER/s\"; sleep 0.7; exit 255")
    for n in 1...5 {
      lib.start(p)
      wait(2) { lib.sessions[p.id]?.ready == true }
      wait(2) { lib.pending[p.id] != nil }
      precondition(lib.attempts[p.id] == n)
    }
    lib.stop(p)
    print("Flapping PASS")
    limit = 0.6
    try fixture("echo $$ > \"$TG_FOLDER/asking\"; sleep 1; rm \"$TG_FOLDER/asking\"; exec sleep 15")
    lib.start(p)
    RunLoop.main.run(until: Date().addingTimeInterval(1.05))
    precondition(lib.sessions[p.id]?.stopping == false)
    wait(3) { lib.pending[p.id] != nil }
    lib.stop(p)
    print("Prompt pause and startup limit PASS")
    try fixture("trap '' TERM; touch \"$TG_FOLDER/s\"; exec sleep 30")
    lib.start(p)
    wait(2) { lib.connected == 1 }
    let child = lib.sessions[p.id]!.process
    var replied = false
    lib.shutdown { replied = true }
    wait(4.5) { replied }
    precondition(!child.isRunning && lib.sessions.isEmpty && lib.pending.isEmpty)
    print("Shutdown escalation PASS")
  }
}
