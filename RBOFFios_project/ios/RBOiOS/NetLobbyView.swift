import SwiftUI

/// 근거리 2인 플레이 로비: 한 기기가 "방 만들기"(1P), 다른 기기가 "참가하기"(2P).
struct NetLobbyView: View {
    @ObservedObject private var net = NetSession.shared
    let root: URL
    let close: () -> Void
    let onStart: (NetLaunch) -> Void
    @State private var delay = 5

    private let delays = [3, 5, 8]
    private func delayLabel(_ f: Int) -> String { f <= 3 ? tr("짧게") : (f <= 5 ? tr("보통") : tr("안정적")) }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text(tr("2인 플레이 (근처 기기 연결)")).font(.system(size: 22, weight: .bold)).foregroundColor(.white)

                    switch net.role {
                    case .none:
                        Button(action: { ClickSound.play(); net.beginHost() }) { roleLabel(tr("방 만들기 (1P)"), tr("이 기기가 방장이 되어 저장 데이터를 보내요")) }
                        Button(action: { ClickSound.play(); net.beginGuest() }) { roleLabel(tr("참가하기 (2P)"), tr("근처의 방에 들어가요")) }
                    case .host:
                        statusLine
                        if net.phase == .ready {
                            HStack {
                                Text(tr("입력 지연")).foregroundColor(.white)
                                Picker(tr("입력 지연"), selection: $delay) {
                                    ForEach(delays, id: \.self) { f in Text(delayLabel(f)).tag(f) }
                                }.pickerStyle(.segmented).frame(maxWidth: 260)
                            }
                            Text(tr("끊기거나 느리면 '안정적'으로 올려 보세요. 값이 클수록 버튼 반응이 조금 늦지만 끊김이 줄어요."))
                                .font(.footnote).foregroundColor(.gray)
                            Button(action: { ClickSound.play(); net.hostStart(delay: delay) }) {
                                Text(tr("게임 시작 ▶")).font(.system(size: 22, weight: .bold)).foregroundColor(net.peerReady ? .white : .gray)
                            }.disabled(!net.peerReady)
                        }
                    case .guest:
                        statusLine
                        if net.phase == .searching || net.phase == .connecting {
                            ForEach(net.hosts, id: \.self) { h in
                                Button(action: { ClickSound.play(); net.join(h) }) {
                                    Text("📱 \(h.displayName)").font(.system(size: 18)).foregroundColor(.cyan)
                                }
                            }
                        }
                    }

                    Text(tr("두 기기 모두 같은 앱 버전과 같은 게임 폴더가 필요해요. 2P 기기는 방장의 저장 데이터를 받아서 쓰고, 혼자 하기를 다시 시작하면 원래 데이터로 자동으로 돌아가요. 2인 플레이 중에는 SAVE/LOAD, 치트, 일시정지를 쓸 수 없어요."))
                        .font(.footnote).foregroundColor(.gray).fixedSize(horizontal: false, vertical: true)

                    Button(tr("닫기")) { ClickSound.play(); net.stop(); close() }.foregroundColor(.cyan)
                }
                .padding(28).frame(maxWidth: 560, alignment: .leading)
            }
        }
        .onAppear {
            net.gameRoot = root
            net.onStart = { launch in onStart(launch) }
        }
        .onDisappear { net.stop() }
    }

    private var statusLine: some View {
        Text(net.info).font(.system(size: 16)).foregroundColor(.orange).fixedSize(horizontal: false, vertical: true)
    }

    private func roleLabel(_ title: String, _ sub: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.system(size: 20, weight: .bold)).foregroundColor(.white)
            Text(sub).font(.footnote).foregroundColor(.gray)
        }
    }
}
