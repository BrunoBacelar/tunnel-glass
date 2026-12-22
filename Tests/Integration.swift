import Foundation

@main struct Test {
  static func main() throws {
    func wait(_ condition: () -> Bool) {
      let end = Date().addingTimeInterval(10)
      while !condition() && Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.1)) }
      precondition(condition())
    }
    let ports = CommandLine.arguments
    var p = Profile(
      name: "Test", host: "127.0.0.1", port: ports[1], user: "test", key: "client",
      options: "IdentitiesOnly=yes")
    p.rules[0].port = ports[3]
    p.rules[0].destination = p.host
    p.rules[0].target = ports[2]
    let a = Session()
    let b = Session()
    let c = Session()
    defer {
      a.stop()
      b.stop()
      c.stop()
    }
    for s in [a, b, c] {
      s.onChange = { [weak s] in print(s?.log ?? "") }
    }
    try a.start(p)
    let saved = p
    p = try p.resolving([Int(ports[3])!])
    precondition(p.rules[0].port != saved.rules[0].port && saved.rules[0].port == ports[3])
    let alternative = p.rules[0].port
    var multi = p
    multi.rules.append(Rule(mode: .socks, port: ports[5]))
    multi.rules.append(Rule(mode: .remote, port: ports[6], destination: p.host, target: ports[2]))
    try b.start(multi)
    wait { a.ready && b.ready }
    func check(_ port: String) throws {
      let task = Process()
      task.executableURL = URL(fileURLWithPath: "/usr/bin/curl")
      task.arguments = [
        "-q", "--noproxy", "*", "-fsS", "--max-time", "3", "http://127.0.0.1:" + port,
      ]
      try task.run()
      task.waitUntilExit()
      precondition(task.terminationStatus == 0)
    }
    try check(ports[3])
    try check(alternative)
    try check(ports[6])
    let socks = Process()
    socks.executableURL = URL(fileURLWithPath: "/usr/bin/curl")
    socks.arguments = [
      "-q", "--noproxy", "", "--socks5", "127.0.0.1:" + ports[5], "-fsS", "--max-time", "3",
      "http://127.0.0.1:" + ports[2],
    ]
    try socks.run()
    socks.waitUntilExit()
    precondition(socks.terminationStatus == 0)
    try c.start(p)
    wait { !c.process.isRunning }
    precondition(c.process.terminationStatus != 0)
    a.stop()
    wait { !a.process.isRunning }
    try check(alternative)
    b.stop()
    wait { !b.process.isRunning }
    print("PASS")
  }
}
