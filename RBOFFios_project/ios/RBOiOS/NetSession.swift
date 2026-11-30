import Foundation
import MultipeerConnectivity
import UIKit

/// 2인 플레이 시작 정보. slot 0 = 방을 만든 기기(1P), 1 = 참가한 기기(2P).
struct NetLaunch: Equatable {
    let slot: Int
    let delay: Int      // 입력 지연(프레임). 두 기기가 같은 값을 써야 함
}

/// 근거리 2인 플레이: 두 기기가 각자 게임을 돌리고 입력만 주고받는다 (엔진 쪽은 rbo_net.c).
/// 이 클래스는 (1) 기기 찾기/연결 (2) 방장의 저장 데이터를 참가자에게 복사 (3) 양쪽 엔진을 같은 순간에 시작 (4) 게임 중 입력 패킷 전달을 맡는다.
final class NetSession: NSObject, ObservableObject {
    static let shared = NetSession()
    static let serviceType = "rbo-battle"           // Info.plist 의 NSBonjourServices 와 같아야 함 (_rbo-battle._tcp / _udp)
    private static let protocolVersion = 1

    enum Role { case none, host, guest }
    enum Phase: Equatable { case idle, searching, connecting, syncing, ready, started }

    @Published private(set) var role: Role = .none
    @Published private(set) var phase: Phase = .idle
    @Published private(set) var hosts: [MCPeerID] = []      // 참가자: 근처에서 찾은 방
    @Published private(set) var peerName = ""
    @Published private(set) var info = ""                   // 로비에 보여 줄 한 줄 안내
    @Published private(set) var peerReady = false           // 방장: 참가자가 저장 데이터를 받고 준비를 마침

    var gameRoot: URL?                                      // 로비가 지정 (DATA/SaveData 가 있는 게임 폴더)
    var onStart: ((NetLaunch) -> Void)?

    private enum Kind: UInt8 { case game = 1, hello, file, syncDone, ready, start, reject, armed }

    private let myPeer = MCPeerID(displayName: UIDevice.current.name)
    private var session: MCSession?
    private var advertiser: MCNearbyServiceAdvertiser?
    private var browser: MCNearbyServiceBrowser?
    private let lock = NSLock()                             // peer / 도착한 패킷 보관은 에뮬레이터 스레드와 같이 쓰므로 잠금
    private var peer: MCPeerID?
    private var launch: NetLaunch?
    private var received: [(String, Data)] = []             // 참가자: 받는 중인 저장 파일
    private var engineArmed = false
    private var peerArmed = false
    private var earlyPackets: [Data] = []                   // 엔진이 준비되기 전에 도착한 게임 패킷
    private var armedCallback: (() -> Void)?

    // MARK: 로비에서 부르는 함수

    func beginHost() {
        reset(); role = .host; phase = .searching; info = tr("다른 기기를 기다리는 중…")
        let s = makeSession()
        let a = MCNearbyServiceAdvertiser(peer: myPeer, discoveryInfo: nil, serviceType: Self.serviceType)
        a.delegate = self; advertiser = a; _ = s
        a.startAdvertisingPeer()
    }

    func beginGuest() {
        reset(); role = .guest; phase = .searching; info = tr("근처의 방을 찾는 중…")
        _ = makeSession()
        let b = MCNearbyServiceBrowser(peer: myPeer, serviceType: Self.serviceType)
        b.delegate = self; browser = b
        b.startBrowsingForPeers()
    }

    func join(_ host: MCPeerID) {
        guard role == .guest, let s = session, let b = browser else { return }
        phase = .connecting; info = trf("%@ 에 연결하는 중…", host.displayName)
        b.invitePeer(host, to: s, withContext: nil, timeout: 20)
    }

    /// 방장이 "게임 시작"을 누름. 두 기기가 같은 입력 지연으로 시작한다.
    func hostStart(delay: Int) {
        guard role == .host, phase == .ready, peerReady else { return }
        let l = NetLaunch(slot: 0, delay: delay)
        send(.start, Data([UInt8(delay)]))
        lock.lock(); launch = l; lock.unlock()
        phase = .started
        onStart?(l)
    }

    /// 로비를 닫을 때 (게임이 시작되지 않았다면 연결도 끊음)
    func stop() {
        if phase == .started { return }
        reset()
    }

    // MARK: 게임 화면에서 부르는 함수

    /// 게임 화면이 뜬 직후, 에뮬레이터를 시작하기 전에 부른다: 엔진을 2인 모드로 설정하고, 상대도 준비되면 then 을 실행(= 같은 순간에 시작).
    func arm(then: @escaping () -> Void) {
        lock.lock(); let l = launch; lock.unlock()
        guard let l = l else { then(); return }
        var scans = PadAction.allCases.map { GameControls.shared.scan($0) }      // 이 기기의 컨트롤이 내는 스캔코드 (위/아래/왼/오/약/강/방어/특수/일시정지)
        let ok = rbo_net_configure(Int32(l.slot), Int32(l.delay), &scans, { ctx, data, len in
            guard let ctx = ctx, let data = data else { return }
            Unmanaged<NetSession>.fromOpaque(ctx).takeUnretainedValue().sendGame(data, Int(len))
        }, Unmanaged.passUnretained(self).toOpaque())
        guard ok == 0 else { info = tr("2인 플레이를 시작하지 못했어요"); then(); return }
        lock.lock()
        engineArmed = true
        let early = earlyPackets; earlyPackets = []
        let go = peerArmed
        if !go { armedCallback = then }
        lock.unlock()
        for p in early { feedEngine(p) }
        send(.armed, Data())
        if go { then() }
    }

    func shutdownEngine() { rbo_net_shutdown() }

    // MARK: 전송

    private func makeSession() -> MCSession {
        let s = MCSession(peer: myPeer, securityIdentity: nil, encryptionPreference: .none)   // 암호화 끔: 지연을 줄이기 위해
        s.delegate = self; session = s; return s
    }

    private func reset() {
        advertiser?.stopAdvertisingPeer(); advertiser = nil
        browser?.stopBrowsingForPeers(); browser = nil
        session?.disconnect(); session = nil
        lock.lock(); peer = nil; launch = nil; received = []; engineArmed = false; peerArmed = false; earlyPackets = []; armedCallback = nil; lock.unlock()
        onMain {
            self.role = .none; self.phase = .idle; self.hosts = []; self.peerName = ""; self.info = ""; self.peerReady = false
        }
    }

    /// 메인 스레드면 바로, 아니면 메인으로 넘겨서 실행 (reset 직후에 role 등을 바로 설정하는 호출과 순서가 꼬이지 않게)
    private func onMain(_ f: @escaping () -> Void) {
        if Thread.isMainThread { f() } else { DispatchQueue.main.async(execute: f) }
    }

    private func currentPeer() -> MCPeerID? { lock.lock(); defer { lock.unlock() }; return peer }

    private func send(_ kind: Kind, _ body: Data) {
        guard let s = session, let p = currentPeer() else { return }
        var d = Data(capacity: body.count + 1); d.append(kind.rawValue); d.append(body)
        try? s.send(d, toPeers: [p], with: .reliable)
    }

    /// 에뮬레이터 스레드에서 매 프레임 불림 (작은 패킷)
    fileprivate func sendGame(_ p: UnsafePointer<UInt8>, _ n: Int) {
        guard let s = session, let peer = currentPeer() else { return }
        var d = Data(capacity: n + 1); d.append(Kind.game.rawValue); d.append(p, count: n)
        try? s.send(d, toPeers: [peer], with: .reliable)
    }

    private func feedEngine(_ packet: Data) {
        packet.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            if let base = raw.bindMemory(to: UInt8.self).baseAddress { rbo_net_receive(base, Int32(packet.count)) }
        }
    }

    private func setInfo(_ s: String) { DispatchQueue.main.async { self.info = s } }

    // MARK: 받은 메시지 처리

    private func handle(_ data: Data) {
        guard let k = data.first, let kind = Kind(rawValue: k) else { return }
        let body = data.dropFirst()
        switch kind {
        case .game:
            let pkt = Data(body)
            lock.lock()
            if engineArmed { lock.unlock(); feedEngine(pkt) } else { earlyPackets.append(pkt); lock.unlock() }
        case .hello:            // 방장이 받음: 버전 확인 후 저장 데이터 보내기
            let v = (try? JSONSerialization.jsonObject(with: Data(body)) as? [String: Any])?["v"] as? Int ?? 0
            guard v == Self.protocolVersion else {
                send(.reject, Data(tr("두 기기의 앱 버전이 달라요").utf8)); setInfo(tr("상대 기기의 앱 버전이 달라요")); return
            }
            sendSaveData()
        case .file:             // 참가자가 받음: [이름 길이][이름][내용]
            let b = Data(body)
            guard let first = b.first, case let n = Int(first), b.count >= 1 + n, let name = String(data: b.subdata(in: 1..<(1 + n)), encoding: .utf8) else { return }
            lock.lock(); received.append((name, b.subdata(in: (1 + n)..<b.count))); lock.unlock()
        case .syncDone:         // 참가자가 받음: 받은 파일을 적용하고 준비 완료를 알림
            let large = (try? JSONSerialization.jsonObject(with: Data(body)) as? [String: Int]) ?? [:]
            lock.lock(); let files = received; received = []; lock.unlock()
            guard let root = gameRoot else { return }
            NetSaveSync.apply(root: root, files: files)
            let diff = NetSaveSync.mismatchedLarge(root: root, remote: large)
            DispatchQueue.main.async {
                self.phase = .ready
                self.info = diff.isEmpty ? tr("준비 완료! 방장이 시작하기를 기다려요")
                                         : trf("준비 완료. 단, %@ 파일이 방장과 달라서 해당 모드(아레나/기록)는 쓰지 마세요", diff.joined(separator: ", "))
            }
            send(.ready, Data())
        case .ready:            // 방장이 받음
            DispatchQueue.main.async { self.peerReady = true; self.phase = .ready; self.info = trf("%@ 준비 완료!", self.peerName) }
        case .start:            // 참가자가 받음
            let delay = Int(body.first ?? 5)
            let l = NetLaunch(slot: 1, delay: delay)
            lock.lock(); launch = l; lock.unlock()
            DispatchQueue.main.async { self.phase = .started; self.onStart?(l) }
        case .reject:
            setInfo(String(data: Data(body), encoding: .utf8) ?? tr("연결이 거절되었어요"))
        case .armed:
            lock.lock(); peerArmed = true; let cb = engineArmed ? armedCallback : nil; armedCallback = nil; lock.unlock()
            if let cb = cb { DispatchQueue.main.async { cb() } }
        }
    }

    private func sendSaveData() {
        guard let root = gameRoot else { return }
        let (small, large) = NetSaveSync.collect(root: root)
        for (name, data) in small {
            var b = Data(); let nb = Array(name.utf8); b.append(UInt8(nb.count)); b.append(contentsOf: nb); b.append(data)
            send(.file, b)
        }
        let json = (try? JSONSerialization.data(withJSONObject: large)) ?? Data()
        send(.syncDone, json)
    }
}

// MARK: - MCSession / 검색 / 초대

extension NetSession: MCSessionDelegate {
    func session(_ session: MCSession, peer peerID: MCPeerID, didChange state: MCSessionState) {
        switch state {
        case .connected:
            lock.lock(); peer = peerID; let started = (launch != nil); lock.unlock()
            if started { return }
            advertiser?.stopAdvertisingPeer(); browser?.stopBrowsingForPeers()
            DispatchQueue.main.async {
                self.peerName = peerID.displayName; self.phase = .syncing
                self.info = self.role == .host ? trf("%@ 연결됨 · 저장 데이터를 보내는 중…", peerID.displayName) : tr("연결됨 · 저장 데이터를 받는 중…")
            }
            if role == .guest {
                let hello = try? JSONSerialization.data(withJSONObject: ["v": Self.protocolVersion])
                send(.hello, hello ?? Data())
            }
        case .notConnected:
            lock.lock(); let inGame = (launch != nil); lock.unlock()
            if inGame { rbo_net_disconnect() }              // 게임 중: 상대가 사라졌음을 엔진에 알림
            else if currentPeer() == peerID { setInfo(tr("연결이 끊겼어요")); DispatchQueue.main.async { self.peerReady = false; self.phase = .searching } }
        default: break
        }
    }
    func session(_ session: MCSession, didReceive data: Data, fromPeer peerID: MCPeerID) { handle(data) }
    func session(_ session: MCSession, didReceive stream: InputStream, withName streamName: String, fromPeer peerID: MCPeerID) {}
    func session(_ session: MCSession, didStartReceivingResourceWithName resourceName: String, fromPeer peerID: MCPeerID, with progress: Progress) {}
    func session(_ session: MCSession, didFinishReceivingResourceWithName resourceName: String, fromPeer peerID: MCPeerID, at localURL: URL?, withError error: Error?) {}
}

extension NetSession: MCNearbyServiceAdvertiserDelegate {
    func advertiser(_ advertiser: MCNearbyServiceAdvertiser, didReceiveInvitationFromPeer peerID: MCPeerID,
                    withContext context: Data?, invitationHandler: @escaping (Bool, MCSession?) -> Void) {
        invitationHandler(currentPeer() == nil, session)       // 방은 상대 1명만 받음
    }
    func advertiser(_ advertiser: MCNearbyServiceAdvertiser, didNotStartAdvertisingPeer error: Error) {
        setInfo(trf("방을 열지 못했어요: %@", error.localizedDescription))
    }
}

extension NetSession: MCNearbyServiceBrowserDelegate {
    func browser(_ browser: MCNearbyServiceBrowser, foundPeer peerID: MCPeerID, withDiscoveryInfo info: [String: String]?) {
        DispatchQueue.main.async { if !self.hosts.contains(peerID) { self.hosts.append(peerID) }; if self.phase == .searching { self.info = tr("방을 골라 주세요") } }
    }
    func browser(_ browser: MCNearbyServiceBrowser, lostPeer peerID: MCPeerID) {
        DispatchQueue.main.async { self.hosts.removeAll { $0 == peerID } }
    }
    func browser(_ browser: MCNearbyServiceBrowser, didNotStartBrowsingForPeers error: Error) {
        setInfo(trf("방을 찾지 못했어요: %@", error.localizedDescription))
    }
}

// MARK: - 저장 데이터 동기화

/// 두 기기의 게임이 같은 상태로 시작하려면 캐릭터 등 저장 데이터가 같아야 한다: 방장의 DATA/SaveData 파일(1MB 이하)을 참가자에게 복사한다.
/// 참가자 자신의 파일은 SaveData/_solo_backup 에 한 번 백업해 두고, 다음 혼자 하기 시작 때 자동으로 되돌린다.
/// KeyConfig* 는 복사하지 않음 (양쪽이 각자 같은 2인용 키 설정을 쓴다). 1MB 넘는 기록 파일(아레나/타임어택)은 크기만 비교해서 알려 준다.
enum NetSaveSync {
    static let maxSyncBytes = 1_000_000
    static let backupDirName = "_solo_backup"

    private static func saveDir(_ root: URL) -> URL { root.appendingPathComponent("DATA/SaveData") }
    private static func isSynced(_ name: String) -> Bool {
        !name.hasPrefix("KeyConfig") && !name.hasSuffix(".bak") && !name.hasPrefix("_") && !name.hasPrefix(".")
    }
    private static func regularFiles(_ dir: URL) -> [String] {
        let fm = FileManager.default
        guard let names = try? fm.contentsOfDirectory(atPath: dir.path) else { return [] }
        return names.sorted().filter { n in
            var isDir: ObjCBool = false
            return fm.fileExists(atPath: dir.appendingPathComponent(n).path, isDirectory: &isDir) && !isDir.boolValue
        }
    }
    private static func fileSize(_ url: URL) -> Int {
        ((try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? NSNumber)?.intValue ?? 0
    }

    /// 방장: 보낼 작은 파일들과, 큰 파일의 (이름: 크기)
    static func collect(root: URL) -> (small: [(String, Data)], large: [String: Int]) {
        let dir = saveDir(root); var small: [(String, Data)] = []; var large: [String: Int] = [:]
        for n in regularFiles(dir) where isSynced(n) {
            let url = dir.appendingPathComponent(n), size = fileSize(url)
            if size <= maxSyncBytes, let d = try? Data(contentsOf: url) { small.append((n, d)) } else { large[n] = size }
        }
        return (small, large)
    }

    /// 참가자: 자기 파일 백업(최초 1회) → 방장 파일로 교체 (방장에 없는 작은 파일은 지움)
    static func apply(root: URL, files: [(String, Data)]) {
        let fm = FileManager.default, dir = saveDir(root), backup = dir.appendingPathComponent(backupDirName)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        if !fm.fileExists(atPath: backup.path) {
            try? fm.createDirectory(at: backup, withIntermediateDirectories: true)
            for n in regularFiles(dir) where isSynced(n) && fileSize(dir.appendingPathComponent(n)) <= maxSyncBytes {
                try? fm.copyItem(at: dir.appendingPathComponent(n), to: backup.appendingPathComponent(n))
            }
        }
        let keep = Set(files.map { $0.0 })
        for n in regularFiles(dir) where isSynced(n) && !keep.contains(n) && fileSize(dir.appendingPathComponent(n)) <= maxSyncBytes {
            try? fm.removeItem(at: dir.appendingPathComponent(n))
        }
        for (n, d) in files { try? d.write(to: dir.appendingPathComponent(n), options: .atomic) }
    }

    /// 혼자 하기를 시작할 때: 2인 플레이 전에 백업해 둔 자기 파일이 있으면 되돌린다.
    static func restoreSolo(root: URL) {
        let fm = FileManager.default, dir = saveDir(root), backup = dir.appendingPathComponent(backupDirName)
        guard fm.fileExists(atPath: backup.path) else { return }
        for n in regularFiles(dir) where isSynced(n) && fileSize(dir.appendingPathComponent(n)) <= maxSyncBytes {
            try? fm.removeItem(at: dir.appendingPathComponent(n))
        }
        for n in regularFiles(backup) { try? fm.copyItem(at: backup.appendingPathComponent(n), to: dir.appendingPathComponent(n)) }
        try? fm.removeItem(at: backup)
    }

    /// 참가자: 큰 기록 파일 중 방장과 크기가 다른 것
    static func mismatchedLarge(root: URL, remote: [String: Int]) -> [String] {
        let dir = saveDir(root)
        return remote.keys.sorted().filter { fileSize(dir.appendingPathComponent($0)) != remote[$0] }
    }
}
