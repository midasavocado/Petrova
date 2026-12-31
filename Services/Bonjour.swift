import Darwin
import Foundation

// Also browse domains and peer interfaces available to macOS Bonjour.
final class TVBrowser: NSObject, NetServiceBrowserDelegate, NetServiceDelegate {
  private let browser = NetServiceBrowser()
  private var pending: [NetService] = []
  private var receive: ((Event) -> Void)?

  func start(_ callback: @escaping (Event) -> Void) {
    receive = callback
    browser.delegate = self
    browser.includesPeerToPeer = true
    browser.searchForServices(ofType: "_airplay._tcp.", inDomain: "")
  }

  func stop() {
    receive = nil
    browser.stop()
    for service in pending { service.stop() }
    pending.removeAll()
  }

  func netServiceBrowser(
    _ browser: NetServiceBrowser, didFind service: NetService, moreComing: Bool
  ) {
    guard receive != nil else { return }
    pending.append(service)
    service.delegate = self
    service.includesPeerToPeer = true
    service.resolve(withTimeout: 3)
  }

  static func address(_ data: Data) -> String? {
    guard data.count >= MemoryLayout<sockaddr_in>.size else { return nil }
    var addr = data.withUnsafeBytes { $0.loadUnaligned(as: sockaddr_in.self) }
    guard addr.sin_family == AF_INET else { return nil }
    let ip = addr.sin_addr.s_addr.bigEndian
    guard ip >> 24 == 10 || ip >> 20 == 0xac1 || ip >> 16 == 0xc0a8 || ip >> 16 == 0xa9fe else {
      return nil
    }
    var buffer = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
    guard inet_ntop(AF_INET, &addr.sin_addr, &buffer, socklen_t(buffer.count)) != nil else {
      return nil
    }
    return String(cString: buffer)
  }

  func netServiceDidResolveAddress(_ sender: NetService) {
    guard let txt = sender.txtRecordData() else { return }
    let fields = NetService.dictionary(fromTXTRecord: txt)
    guard let model = fields["model"], String(decoding: model, as: UTF8.self).hasPrefix("AppleTV"),
      let host = sender.addresses?.compactMap(Self.address).first
    else { return }
    let id = fields["deviceid"].map { String(decoding: $0, as: UTF8.self).lowercased() }
    receive?(
      Event(
        event: "found", name: sender.name, host: host, identifier: id, hostname: sender.hostName))
  }
}
