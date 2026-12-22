import Darwin
import Network

// The TCP connection that carries an SSH session, read from the ssh process.
struct Transport {
  let local: String
  let remote: String
  let port: UInt16

  // ssh connects to its server before it accepts any client, so its first
  // established socket is the transport. With ProxyJump, a child process owns it.
  static func find(under parent: Int32, excluding listening: Set<UInt16> = []) -> Transport? {
    search(parent) { state, ends in
      guard state == Int32(TSI_S_ESTABLISHED), !listening.contains(number(ends.insi_lport)) else {
        return nil
      }
      return Transport(ends)
    }
  }

  // No visible TCP socket is not enough: a ProxyCommand may not use one.
  static func opening(under parent: Int32) -> Bool {
    search(parent) { state, _ in state == Int32(TSI_S_SYN_SENT) ? true : nil } ?? false
  }

  private static func search<T>(_ parent: Int32, _ match: (Int32, in_sockinfo) -> T?) -> T? {
    var queue = [parent]
    var visited = 0
    while !queue.isEmpty && visited < 16 {
      let pid = queue.removeFirst()
      visited += 1
      if let found = first(in: pid, match) { return found }
      var children = [Int32](repeating: 0, count: 64)
      let count = proc_listchildpids(
        pid, &children, Int32(children.count * MemoryLayout<Int32>.size))
      queue += children.prefix(max(0, min(Int(count), children.count))).filter { $0 > 0 }
    }
    return nil
  }

  private static func first<T>(in pid: Int32, _ match: (Int32, in_sockinfo) -> T?) -> T? {
    var files = [proc_fdinfo](repeating: proc_fdinfo(), count: 256)
    let size = Int32(files.count * MemoryLayout<proc_fdinfo>.stride)
    let used = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, &files, size)
    guard used > 0 else { return nil }
    for file in files.prefix(Int(used) / MemoryLayout<proc_fdinfo>.stride)
      .filter({ $0.proc_fdtype == UInt32(PROX_FDTYPE_SOCKET) })
      .sorted(by: { $0.proc_fd < $1.proc_fd })
    {
      var info = socket_fdinfo()
      let length = Int32(MemoryLayout<socket_fdinfo>.size)
      guard proc_pidfdinfo(pid, file.proc_fd, PROC_PIDFDSOCKETINFO, &info, length) == length,
        info.psi.soi_kind == Int32(SOCKINFO_TCP)
      else { continue }
      let tcp = info.psi.soi_proto.pri_tcp
      if let found = match(tcp.tcpsi_state, tcp.tcpsi_ini) { return found }
    }
    return nil
  }

  private static func number(_ networkOrder: Int32) -> UInt16 {
    UInt16(truncatingIfNeeded: networkOrder).byteSwapped
  }

  private init?(_ socket: in_sockinfo) {
    var ends = socket
    let v4 = ends.insi_vflag & UInt8(INI_IPV4) != 0
    let near =
      v4
      ? Self.text(AF_INET, &ends.insi_laddr.ina_46.i46a_addr4)
      : Self.text(AF_INET6, &ends.insi_laddr.ina_6)
    let far =
      v4
      ? Self.text(AF_INET, &ends.insi_faddr.ina_46.i46a_addr4)
      : Self.text(AF_INET6, &ends.insi_faddr.ina_6)
    guard let near, let far else { return nil }
    local = near
    remote = far
    port = Self.number(ends.insi_fport)
  }

  private static func text(_ family: Int32, _ address: UnsafeRawPointer) -> String? {
    var buffer = [CChar](repeating: 0, count: Int(INET6_ADDRSTRLEN))
    guard inet_ntop(family, address, &buffer, socklen_t(buffer.count)) != nil else { return nil }
    return String(cString: buffer)
  }

  #if TEST_LOCAL
    static var simulatedLoss: UInt16?
  #endif
  // True only when the interface address used by the connection no longer exists.
  var addressLost: Bool {
    #if TEST_LOCAL
      if Self.simulatedLoss == port { return true }
    #endif
    // Link-local addresses are reported with an embedded scope.
    if local.lowercased().hasPrefix("fe80") || ["0.0.0.0", "::"].contains(local) { return false }
    var list: UnsafeMutablePointer<ifaddrs>?
    guard getifaddrs(&list) == 0 else { return false }
    defer { freeifaddrs(list) }
    var item = list
    while let current = item {
      item = current.pointee.ifa_next
      guard let address = current.pointee.ifa_addr else { continue }
      let raw = UnsafeRawPointer(address)
      switch Int32(address.pointee.sa_family) {
      case AF_INET:
        var value = raw.loadUnaligned(as: sockaddr_in.self).sin_addr
        if Self.text(AF_INET, &value) == local { return false }
      case AF_INET6:
        var value = raw.loadUnaligned(as: sockaddr_in6.self).sin6_addr
        if Self.text(AF_INET6, &value) == local { return false }
      default: break
      }
    }
    return true
  }

  // Open and close one TCP connection to the same server, without sending data.
  func reachable(_ reply: @escaping (Bool) -> Void) {
    guard let port = NWEndpoint.Port(rawValue: port) else { return reply(false) }
    let connection = NWConnection(host: NWEndpoint.Host(remote), port: port, using: .tcp)
    var done = false
    func finish(_ result: Bool) {
      guard !done else { return }
      done = true
      connection.cancel()
      reply(result)
    }
    connection.stateUpdateHandler = { state in
      switch state {
      case .ready: finish(true)
      case .failed, .cancelled: finish(false)
      default: break
      }
    }
    connection.start(queue: .main)
    DispatchQueue.main.asyncAfter(deadline: .now() + 2) { finish(false) }
  }
}
