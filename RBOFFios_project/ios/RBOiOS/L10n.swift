import SwiftUI

/// App UI language: Korean or English. The device language is NOT used: until the person taps the launcher's 한국어 | English switch,
/// the app uses `defaultLang`; the tapped choice is remembered for the next launches.
/// (The game's own text comes from the original Korean game files and is not affected.)
enum AppLang: String, CaseIterable, Identifiable {
    case ko, en
    var id: String { rawValue }
    var label: String { self == .ko ? "한국어" : "English" }
    static let key = "rboLang"
    static let defaultLang: AppLang = .ko    // 처음 설치했을 때의 언어 (기기 언어와 상관없음). 영어로 시작하려면 .en
    static var current: AppLang { AppLang(rawValue: UserDefaults.standard.string(forKey: key) ?? "") ?? defaultLang }
}

/// tr("한국어 문구") -> the text in the current language. The Korean text is the key; English lives in L10n.en.
/// For texts with a value, use tr("폴더: %@") with String(format:) or trf().
func tr(_ ko: String) -> String { AppLang.current == .ko ? ko : (L10n.en[ko] ?? ko) }
func trf(_ ko: String, _ args: CVarArg...) -> String { String(format: tr(ko), arguments: args) }

enum L10n {
    static let en: [String: String] = [
        // quick save slots
        "슬롯 %d": "Slot %d",
        "날짜": "Date",
        "시간": "Time",
        "레벨": "Level",
        "저장할 슬롯": "Save to slot",
        "불러올 슬롯": "Load from slot",
        "이 슬롯에 덮어쓸까요?": "Overwrite this slot?",
        "덮어쓰기": "Overwrite",
        "슬롯 %d에 저장된 내용은 사라져요.": "What is saved in slot %d will be lost.",
        "슬롯 %d: %@에 저장한 상태예요.\n지금 진행 중인 내용은 사라져요.": "Slot %d: saved on %@.\nYour current progress will be lost.",
        "노비스": "Novice", "슈퍼노비스": "Super Novice", "소드맨": "Swordman", "나이트": "Knight", "크루세이더": "Crusader", "아처": "Archer", "헌터": "Hunter",
        "바드": "Bard", "댄서": "Dancer", "매지션": "Magician", "위자드": "Wizard", "세이지": "Sage", "머천트": "Merchant", "블랙스미스": "Blacksmith",
        "알케미스트": "Alchemist", "어콜라이트": "Acolyte", "프리스트": "Priest", "몽크": "Monk", "씨프": "Thief", "어쌔신": "Assassin", "로그": "Rogue",
        // launcher
        "확장팩 3": "Expansion 3",
        "%@ 시작하기": "Start %@",
        "화면 크기": "Screen size",
        "가상 PSP": "Virtual PSP",
        "게임 폴더 선택…": "Select game folder…",
        "게임 폴더가 선택되지 않았어요 (RBO_Ex3.exe와 DATA 폴더가 있는 곳)": "No game folder selected (the one that contains RBO_Ex3.exe and the DATA folder)",
        "폴더: %@": "Folder: %@",
        "폴더 접근 권한을 얻지 못했어요.": "Couldn't get access to the folder.",
        "먼저 게임 폴더를 선택해 주세요.": "Please select the game folder first.",
        "%@ 파일을 찾지 못했어요.": "Couldn't find %@.",
        // control settings
        "컨트롤 설정": "Control settings",
        "플레이어 1 컨트롤": "Player 1 controls",
        "기본값으로": "Reset defaults",
        "완료": "Done",
        "왼쪽 스틱은 십자키를 따라가요. 이미 쓰고 있는 키나 버튼을 고르면 두 동작이 서로 바뀌어요.": "The left stick follows the D-pad. Selecting a binding already in use swaps the two.",
        "동작": "Action",
        "게임 키": "Game key",
        "컨트롤러": "Controller",
        "컨트롤러 버튼 누르기…": "Press a controller button…",
        "컨트롤러의 버튼을 누르거나 십자키·왼쪽 스틱을 움직여 주세요.": "Press a controller button or move the D-pad or left stick.",
        "기본 키와 컨트롤러 버튼으로 되돌릴까요?": "Restore the default game keys and controller buttons?",
        "되돌리기": "Reset",
        "위로 이동": "Move up",
        "아래로 이동": "Move down",
        "왼쪽으로 이동": "Move left",
        "오른쪽으로 이동": "Move right",
        "일시정지": "Pause",
        "위": "Up",
        "아래": "Down",
        "왼쪽": "Left",
        "오른쪽": "Right",
        "십자키 위": "D-pad up",
        "십자키 아래": "D-pad down",
        "십자키 왼쪽": "D-pad left",
        "십자키 오른쪽": "D-pad right",
        // game ended screen
        "게임이 종료되었어요": "The game has ended",
        "다시 시작하려면 앱을 다시 실행해 주세요 (엔진 상태가 전역이라 한 번만 시작할 수 있어요).": "To play again, please relaunch the app (the engine can only be started once per launch).",
        "앱 종료": "Quit app",
        // quick save / load
        "저장한 게임을 불러올까요?": "Load the saved game?",
        "취소": "Cancel",
        "불러오기": "Load",
        "저장 중…": "Saving…",
        "불러오는 중…": "Loading…",
        "잠시 후 다시 시도해 주세요": "Please try again in a moment",
        "저장된 게임이 없어요": "No saved game",
        "%@에 저장한 상태예요.\n지금 진행 중인 내용은 사라져요.": "Saved on %@.\nProgress made since then will be lost.",
        "저장했어요": "Saved",
        "불러왔어요": "Loaded",
        "지금은 저장할 수 없어요": "Can't save right now",
        "영상 재생 중에는 저장할 수 없어요": "Can't save while a video is playing",
        "파일을 만들 수 없어요": "Couldn't create the file",
        "저장 중 오류 (저장 공간이 부족할 수 있어요)": "Error while saving (storage may be full)",
        "저장 파일을 바꿀 수 없어요": "Couldn't replace the save file",
        "지금은 불러올 수 없어요": "Can't load right now",
        "저장 파일 형식이 맞지 않아요": "Unsupported save file format",
        "저장 파일이 손상되었어요": "The save file is damaged",
        "다른 실행 파일의 저장이에요": "This save belongs to a different executable",
        "이 버전과 호환되지 않는 저장이에요": "This save isn't compatible with this version",
        "파일을 열 수 없어요": "Couldn't open the file",
        "불러오기 실패 (게임을 다시 시작해 주세요)": "Load failed (please restart the game)",
        // cheat panel
        "치트": "Cheats",
        "스킬 P": "Skill P",
        "스탯 P": "Stat P",
        "화살": "Arrows",
        "돈": "Money",
        "채우기": "Set",
        "더하기": "Add",
        "0 ~ 9999 · 입력 후 옆의 적용 버튼을 누르면 실행돼요": "0 – 9999 · After entering, tap Apply next to it to run",
        "확인": "OK",
        "적용": "Apply",
        "고정": "Lock",
        // touch pad
        "특수": "Special",
        "방어": "Guard",
        "강 공격": "Strong\nAttack",   // 버튼 안에서 두 줄로 표시
        "약 공격": "Weak\nAttack",
        // two-player (nearby device)
        "2인 플레이 (근처 기기)": "Two-player (nearby device)",
        "2인 플레이 (근처 기기 연결)": "Two-player (nearby device)",
        "방 만들기 (1P)": "Create room (P1)",
        "참가하기 (2P)": "Join room (P2)",
        "이 기기가 방장이 되어 저장 데이터를 보내요": "This device hosts and sends its save data",
        "근처의 방에 들어가요": "Join a room nearby",
        "입력 지연": "Input delay",
        "짧게": "Short",
        "보통": "Normal",
        "안정적": "Stable",
        "끊기거나 느리면 '안정적'으로 올려 보세요. 값이 클수록 버튼 반응이 조금 늦지만 끊김이 줄어요.": "If it stutters, try 'Stable'. A larger delay makes buttons respond slightly later but reduces stalls.",
        "게임 시작 ▶": "Start game ▶",
        "두 기기 모두 같은 앱 버전과 같은 게임 폴더가 필요해요. 2P 기기는 방장의 저장 데이터를 받아서 쓰고, 혼자 하기를 다시 시작하면 원래 데이터로 자동으로 돌아가요. 2인 플레이 중에는 SAVE/LOAD, 치트, 일시정지를 쓸 수 없어요.": "Both devices need the same app version and the same game folder. The P2 device uses the host's save data and gets its own data back automatically when you next start solo play. SAVE/LOAD, cheats and pause are unavailable during two-player play.",
        "닫기": "Close",
        "다른 기기를 기다리는 중…": "Waiting for another device…",
        "근처의 방을 찾는 중…": "Looking for rooms nearby…",
        "방을 골라 주세요": "Pick a room",
        "%@ 에 연결하는 중…": "Connecting to %@…",
        "%@ 연결됨 · 저장 데이터를 보내는 중…": "%@ connected · sending save data…",
        "연결됨 · 저장 데이터를 받는 중…": "Connected · receiving save data…",
        "%@ 준비 완료!": "%@ is ready!",
        "준비 완료! 방장이 시작하기를 기다려요": "Ready! Waiting for the host to start",
        "준비 완료. 단, %@ 파일이 방장과 달라서 해당 모드(아레나/기록)는 쓰지 마세요": "Ready. But %@ differs from the host's, so don't use that mode (arena/records)",
        "연결이 끊겼어요": "Disconnected",
        "연결이 거절되었어요": "Connection refused",
        "두 기기의 앱 버전이 달라요": "The two devices run different app versions",
        "상대 기기의 앱 버전이 달라요": "The other device runs a different app version",
        "2인 플레이를 시작하지 못했어요": "Couldn't start two-player mode",
        "방을 열지 못했어요: %@": "Couldn't open the room: %@",
        "방을 찾지 못했어요: %@": "Couldn't search for rooms: %@",
        "상대 기기를 기다리는 중…": "Waiting for the other device…",
        "상대 기기와 연결이 끊겼어요 (상대 캐릭터는 가만히 서 있어요)": "Lost the other device (their character stands still)",
        "두 기기의 게임이 달라졌어요 (프레임 %d) — 게임을 다시 시작해 주세요": "The two games went out of sync (frame %d) — please restart the game",
    ]
}
