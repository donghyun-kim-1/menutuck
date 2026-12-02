# MenuTuck

메뉴 막대 항목을 **표시 / 숨김 / 항상 숨김** 세 영역으로 나눠 정리하는 macOS 메뉴 막대 관리자입니다.
Swift Package로 빌드합니다.

> **처음부터 새로 작성한 독립 구현**입니다. 다른 메뉴 막대 관리자의 코드·리소스·UI 문구는 사용하지
> 않았습니다. 대부분 공개 macOS API를 쓰고, macOS 27의 앱 숨기기에만 비공개 `MenuBarClientCore`의
> assessment mode를 씁니다. 이 인터페이스는 Apple 프레임워크를 직접 조사해 확인했고, 없으면 공개 API
> 방식으로 자동 전환합니다.

## 기능

| 기능 | 방식 |
| --- | --- |
| 항목 숨기기/보이기 (macOS 27+) | 비공개 `MenuBarClientCore` assessment mode에 "남길 앱·시스템 항목" 목록을 넘겨 시스템이 나머지 앱을 숨김. **앱 단위** |
| 항목 숨기기/보이기 (macOS 14–26) | 구분자 상태 항목(`|`)의 폭을 넓혀 그 왼쪽 항목을 화면 밖으로 밀어냄 |
| 빈 메뉴 막대 클릭 | 메뉴 막대 빈 곳을 클릭하면 보기/숨기기 (AX 히트 테스트로 빈 곳만 판정, 0.6초 디바운스) |
| 항상 숨김 영역 | 두 번째 구분자(`‖`). ⌥클릭 또는 메뉴의 "모두 보기"로만 펼침 |
| 자동 다시 숨기기 | 지정 시간 후 접음. 메뉴가 열려 있거나 포인터가 메뉴 막대에 있으면 미룸 |
| 플로팅 바 | 숨긴 항목을 메뉴 막대 아래 패널에 보여 주고, 클릭하면 해당 항목을 펼쳐서 누름. 이름 검색(초성 포함)과 키보드(↑↓ ⇥ ↵ Esc)로 모든 항목 열기 |
| 항목 목록 | 손쉬운 사용(AX) API로 모든 앱의 상태 항목과 위치·이름을 읽음 |
| 항목 이미지 | ScreenCaptureKit으로 디스플레이별 메뉴 막대 띠를 한 번 찍고 AX 좌표로 잘라냄. 디스크에 캐시 |
| 항목 이동(실험) | 사용자가 하는 ⌘+드래그를 CGEvent로 재현해 구분자 너머로 옮김 |
| 전역 단축키 | Carbon `RegisterEventHotKey` (기본 ⌃⌥⌘M 토글, ⌃⌥⌘B 플로팅 바) |
| 로그인 시 실행 | `SMAppService.mainApp` |
| 진단 | `--diagnose`로 JSON 보고서 출력 후 종료 |

## 빌드와 실행

```sh
swift test                          # 핵심 로직 단위 테스트
INSTALL=1 Scripts/build-app.sh      # 빌드·서명 후 /Applications/MenuTuck.app 으로 설치
open /Applications/MenuTuck.app
```

macOS 27에서는 반드시 `/Applications`에서 실행하세요(아래 "한계" 참고).

- 요구 사항: macOS 14 이상, Xcode 16 이상(Swift 6 툴체인). macOS 27.2 / Xcode 27.2에서 개발·확인했습니다.
- `UNIVERSAL=1 Scripts/build-app.sh`: arm64 + x86_64 유니버설 빌드.
- `SIGN_IDENTITY="Developer ID Application: …" Scripts/build-app.sh`: 실제 인증서로 서명.
  ad-hoc 서명은 빌드할 때마다 바뀌어서 macOS가 손쉬운 사용·화면 기록 권한을 다시 요구할 수 있습니다.
- `Scripts/make-dmg.sh`: 유니버설 빌드를 끌어다 놓아 설치하는 `build/MenuTuck-<버전>.dmg`로 만듭니다.
  `NOTARY_PROFILE`과 Developer ID 인증서를 주면 공증까지 합니다. 공증하지 않은 이미지는 다른 Mac에서
  처음 열 때 오른쪽 클릭 › 열기가 필요합니다.
- `Scripts/make-icon.sh`: `Packaging/AppIcon.svg`에서 `Packaging/AppIcon.icns`를 다시 만듭니다(Google Chrome 필요).

### 권한

| 권한 | 필요 여부 | 용도 |
| --- | --- | --- |
| 손쉬운 사용 | 필수 | 항목 위치·이름 읽기, 항목 클릭, 이동 |
| 화면 기록 | 선택 | 항목 이미지. 없으면 앱 아이콘으로 대체 |

처음 실행하면 권한 탭이 열립니다. 설정 › 개인정보 보호 및 보안에서 허용하세요.

### 사용법

1. 메뉴 막대에 `‖  |  ‹` 세 항목이 생깁니다(오른쪽이 토글).
2. ⌘를 누른 채 숨길 항목을 `|` 왼쪽으로 끌어 놓습니다. `‖` 왼쪽은 항상 숨김입니다.
3. `‹` 클릭: 숨긴 항목 보기/숨기기 · ⌥클릭: 모두 보기 · 우클릭: 메뉴.

토글이 `|`보다 왼쪽에 놓이면 접었을 때 토글까지 사라지므로, MenuTuck은 이 배치를 감지하면 접지 않고 경고를 띄웁니다.

## 구조

```
Sources/
  MenuTuckCore/              순수 로직 — AppKit·AX·윈도 서버에 손대지 않음, 전부 단위 테스트
    Sections.swift           영역/상태, 구분자 폭, 배치 검증, 영역 판정, 자기 항목 식별
    ItemIdentity.swift       항목 고유 키, 라벨 정규화, 애플 항목 이름·SF Symbol
    Visibility.swift         macOS 27 숨김 계획(허용 앱·시스템 항목, 나뉜 앱, 숨길 수 없는 항목)
    ScanPolicy.swift         스캔 범위(전체/항목 있던 앱), 느린 앱 휴식, 이미지 갱신 주기
    Policies.swift           자동 숨김, 메뉴 열림 감지, 빈 곳 판정, ⌘드래그 경로, 캡처 좌표, 디바운스
    KeyCombo.swift           단축키 모델, Carbon/NSEvent 수정 키 변환
    Settings.swift           설정(이전·이후 버전과 호환되는 디코딩), 저장소
  MenuTuckPrivate/           비공개 MenuBarClientCore assessment mode 런타임 브리지(Objective-C)
  MenuTuck/
    main.swift               진입점, 단일 인스턴스, 실행 모드 선택
    App/                     AppModel, AppController(수명 주기·상태) + Scanning / Actions / Menu 확장
    Scanning/                AX 스캐너(앱별 병렬, 항목당 요청 1회), ScreenCaptureKit 캡처·이미지 캐시
    Hiding/                  숨기기 방식(구분자 폭 / assessment mode), 토글·구분자 상태 항목
    Interaction/             AXPress·클릭·⌘드래그, 자동 숨김, 전역 단축키, 빈 메뉴 막대 클릭
    UI/                      플로팅 바, 설정 창
    System/                  권한, 로그인 항목, 좌표 변환, 서명·설치 위치, 진단 보고서
    Testing/                 실기기 검증 모드(--diagnose, --self-test, --click-test, --flicker-test,
                             --drag-collapse-test, --assessment-probe, --soak-test)
Tests/MenuTuckCoreTests/     Swift Testing 단위 테스트
Packaging/Info.plist         LSUIElement 앱 번들 설정
Scripts/                     build-app.sh(.app 조립·서명·INSTALL=1 설치), create-local-signing-identity.sh
```

좌표계: AppKit은 왼쪽 아래 원점, AX·CGEvent·ScreenCaptureKit은 주 디스플레이 왼쪽 위 원점입니다.
MenuTuck 내부의 항목 좌표는 모두 왼쪽 위 원점이며, 변환은 `ScreenGeometry`에만 있습니다.

## 성능·안정성 (macOS 27.2 실측)

| 항목 | 이전 | 지금 | 방법 |
| --- | --- | --- | --- |
| 전체 스캔 | 1,283 ms | 257 ms(처음) / 78 ms | 앱별 병렬 조회, 항목당 속성 일괄 조회(`AXUIElementCopyMultipleAttributeValues`), 백그라운드 전용 앱 제외 |
| 항목 있던 앱만 스캔 | 280~560 ms | 35~74 ms | 펼치기·접기·드래그 뒤에는 이 스캔만 사용 |
| 펼칠 때마다 | 전체 스캔 + 모든 디스플레이 캡처 | 빠른 스캔, 캡처는 그림이 없거나 10분 지난 항목만 | `ImageRefreshPolicy` |
| 느리거나 멈춘 앱 | 매 스캔마다 대기 | 0.5초 넘으면 30초 휴식, 그동안 마지막 결과 사용 | `SlowOwnerCooldown` |
| 메모리 | — | 90초 반복(접기·펼치기 105회, 전체 스캔 13회) 동안 26~27.5 MB, 증가 +0.1 MB, `leaks` 0건 | `--soak-test` |
| 대기 CPU | — | 6초 샘플링 중 MenuTuck 코드 0회 | `sample` |

플로팅 바·자동 숨김·반응 속도 (사용자 피드백 반영):
- 캡처한 아이콘의 메뉴 막대 배경을 제거(가장자리로 배경 추정 → 차이로 투명도 → 배경 성분을 빼서 원래 색 복원,
  `IconBackground`). 흑백 아이콘은 템플릿으로 그려 밝은/어두운 패널 모두에서 보임. 패널은 메뉴와 같은 블러 재질
  · 둥근 모서리 · 마우스 올림 강조. `--floating-bar-snapshot`으로 확인
- 접힌 상태에서 시스템이 숨긴 앱은 AX 스캔에서 빠지므로, 마지막으로 측정한 숨김 항목을 보관해 플로팅 바와 항목
  목록에 계속 표시(이전엔 접힌 상태에서 플로팅 바가 빌 수 있었음)
- 자동 숨김: 포인터가 메뉴 막대 어디에 있든 미루던 것을 "펼쳐진 항목·토글 구간 위"로 좁히고, 설정 창이 열려
  있어도 미루지 않음. `--autohide-test`로 10.1초 뒤 접힘 확인
- 토글은 누르는 순간 반응(메뉴 막대 관례, ⌘누름은 위치 이동으로 보고 무시). 시스템 요청 간격 제한 0.45 → 0.2초.
  펼침 지연 중 MenuTuck 몫은 요청~적용 확인 30~50 ms이고, 나머지 0.3~0.6초는 MenuBarAgent가 다시 그리는 시간

플로팅 바 클릭:
- 일반 메뉴를 여는 앱은 메뉴가 닫힐 때까지 AXPress에 답하지 않아 시간 초과 오류가 나지만 메뉴는 열려 있음.
  이를 실패로 보고 합성 클릭을 더하던 탓에 커서가 메뉴 막대로 이동하고, 열린 메뉴가 다시 닫혀 여러 번 눌러야 했음.
  이제 AXPress는 기다리지 않고 보내고, 메뉴·팝오버·앱의 새 창이 0.6초 안에 열리는지로 판단. "지원 안 함/실패"일
  때만 합성 클릭하고 커서를 즉시 원위치(`--click-methods-test`로 방식별 결과 확인)
- 비활성 패널이 첫 클릭을 창 활성화에만 쓰던 문제 → `acceptsFirstMouse`
- 팝오버·패널도 열린 메뉴로 보고 자동 숨김을 미룸
- 메뉴는 항목의 메뉴 막대 자리에서 열림(다른 앱의 메뉴 위치는 정할 수 없음)
- `--floating-bar-click-test`: 실제 클릭 1회로 열림·커서 유지 확인

플로팅 바 마우스 오버:
- SwiftUI `.onHover`는 키 창에서만 동작하고, 토글 메뉴의 "플로팅 바 열기"로 열면 메뉴가 마우스를 추적하는 중에
  패널이 생겨 한 번 클릭하기 전까지 마우스 이동·진입 이벤트 자체가 패널에 오지 않음(`.activeAlways`
  NSTrackingArea로도 해결 안 됨)
- → 이벤트에 의존하지 않고, 패널이 열려 있는 동안 포인터 위치를 초당 60회 각 버튼 영역(`bounds`)과 비교
  (`PointerHover`, `.common` 런루프 모드). 열리는 방식과 무관하게 바로 동작하고, 열릴 때 이미 아이콘 위에 있던
  포인터도 감지. 패널이 닫히면 타이머 정지
- 버튼 영역에 `visibleRect`를 쓰면 안 됨(SwiftUI가 하위 뷰를 자르지 않아 모든 버튼이 패널 전체 크기가 됨)
- `--floating-bar-hover-test [--via-menu]`: 다른 앱이 앞에 있는 상태에서 단축키(기본) 또는 토글 메뉴(`--via-menu`,
  실제 우클릭·키 입력)로 열고, 클릭 없이 포인터만 옮겨 첫 아이콘·옆 아이콘·바깥에서 강조가 맞는지 확인.
  `~/Library/Logs/MenuTuck/floating-bar-hovered.png`로 캡처

시작할 때 숨김 배치 복구:
- 실행 직후 첫 스캔에서는 MenuTuck 자신의 구분자 위치가 아직 잡히지 않음(실측: 매번 "구분자 없음"). 예전에는 첫
  스캔 직후 바로 접어서, 모든 항목이 "표시"로 분류되어 아무것도 숨기지 않는 경우가 있었음(테스트에서 "숨김 항목
  0개"로 중단되던 원인)
- 이제 펼친 상태로 두고 다시 스캔하며(0.4 → 0.8 → 1.2 → 2 → 3초 간격), 토글·구분자를 모두 찾았고 앱별 영역이 두 번
  연속 같을 때 접음(`StartupReadiness`). 20초 안에 안정되지 않으면 구분자를 찾은 경우에만 아는 만큼 접고, 못 찾으면
  펼친 채 안내. 손쉬운 사용 권한이 없으면 허용될 때까지 기다림. 사용자가 그사이 직접 펼치거나 접으면 시작 절차는 중단
- 앱별 영역을 UserDefaults(`MenuTuck.appSections.v1`)에 저장해, 다음 실행 때 스캔에서 빠진 앱(아직 시작 중이거나
  시스템이 숨겨 AX에 안 보이는 앱)도 숨김. 바뀔 때만 기록, 최대 300개. "위치 초기화" 시 함께 삭제
- 실측: 시작 후 접힐 때까지 약 2초(스캔 3회)
- `--startup-test [--simulate-late-items=N] [--simulate-missing-app=<번들 ID>|auto]`: 시작 직후 숨긴 앱이 이후 전체
  스캔 기준과 같은지 확인. 앞 스캔 N회에서 앱 절반 누락, 또는 숨김 앱 하나가 시작 중 스캔에 계속 안 보이는 상황을 모의
- 테스트 모드는 고정 3초 대기 대신 시작 절차가 끝날 때까지 기다림(`waitForStartup`)

플로팅 바 검색·키보드·표시 위치:
- 위쪽 검색창에 입력하면 표시 영역을 포함한 모든 항목을 이름 → 앱 이름 → 번들 ID 순으로 찾음(일치·앞부분·단어
  시작·포함 순 정렬, 대소문자·공백·유니코드 조합 무시). 한글 초성만 입력하면 초성으로도 찾음(ㅋㅋㅇㅌ → 카카오톡).
  결과는 최대 8개를 아이콘·이름·앱 이름·영역과 함께 목록으로 표시(`ItemSearch`)
- ↑↓ 또는 ⇥로 선택(검색어가 없을 때는 ←→도), ↵로 열기, Esc는 검색어를 먼저 지우고 다음에 닫음. 한글 입력기가
  조합 중일 때의 키는 입력기에 넘김
- 검색창은 AppKit 텍스트 필드로, 패널이 열리면 바로 입력을 받음(SwiftUI 포커스는 백그라운드 앱의 비활성 패널에서
  적용되지 않아 입력이 들어가지 않았음)
- 단축키로 열면 포인터가 있는 디스플레이에 표시(그 화면에 토글이 있으면 토글 아래, 없으면 오른쪽 위). 토글이나
  메뉴로 열면 토글 아래(`FloatingBarPlacement`)
- 아이콘이 많거나 화면이 좁으면 화면 너비(양쪽 여백, 최대 720pt)에 맞춰 여러 줄로 배치(`FlowRows`). 패널은 내용에
  맞춰 위쪽 가장자리를 고정한 채 크기가 바뀜
- `--floating-bar-search-test`: 다른 앱이 앞에 있는 상태에서 단축키 경로로 열고 키보드만으로 입력·Esc·검색·↑↓·↵를
  확인(포인터는 움직이지 않음). `~/Library/Logs/MenuTuck/floating-bar-search.png`로 캡처

그 밖의 안정성 수정: 스캔이 겹칠 때 "검색 중" 표시가 남던 문제, 디스플레이가 없을 때 플로팅 바 강제 종료 가능성,
로그인 항목 상태를 스캔마다 묻던 IPC 제거.

### 화면 기록 없이 쓰기

화면 기록은 선택 권한입니다. 없으면 항목 그림 대신 앱 아이콘을 쓰고, Apple 시스템 항목(Wi-Fi·배터리·시계·
제어 센터 등)은 식별자로 알아낸 SF Symbol로 보여 줍니다. `MenuBarClientCore`의 `MBMenuBarItemManager`/`MBMenuBarItemImage`는 앱이 자기 항목을 MenuBarAgent에
등록하는 쪽 API라 다른 앱의 그림을 읽는 데 쓸 수 없습니다(인터페이스 조사로 확인).

## 실험에서 설계로

macOS 27.2에서 직접 실험한 결과가 설계에 이렇게 반영됐습니다.

| 관찰 | MenuTuck의 선택 |
| --- | --- |
| macOS 27은 메뉴 막대 앱 숨기기를 비공개 `MenuBarClientCore`의 `MBAssessmentModeConfiguration`/`Assertion`으로 제공 | Apple 프레임워크를 런타임으로 조사: `initWithAllowedSystemItems:([NSNumber]) allowedBundleIdentifiers:([String])`, `activateWithConfiguration:completionHandler:`, `invalidate`. `MBSystemItemIdentifier` 값(0 battery … 8 제어 센터)은 프레임워크 함수를 직접 호출해 확인. `MenuTuckPrivate`(Objective-C)에서 런타임 조회로만 호출해, 없으면 자동으로 구분자 폭 방식으로 전환 |
| assessment mode는 허용 목록에 없는 **앱**을 숨김(항목 단위 불가) | 숨김 영역에 항목이 있는 앱만 숨기고, 표시·숨김에 나뉜 앱은 표시하며 화면에 알림. 손쉬운 사용으로 못 찾은 앱이 사라지지 않게 실행 중인 앱은 기본 허용 |
| 숨김이 켜져 있는 동안 **`/Applications` 밖에서 실행한 앱**의 항목은 허용 목록에 있어도 숨겨짐. build 폴더에서 실행한 MenuTuck은 토글까지 사라졌고, 같은 서명의 같은 빌드를 `/Applications`에서 실행하니 토글이 남음(캡처로 확인). | `/Applications`에서 실행하는 것을 전제로 함(`INSTALL=1 Scripts/build-app.sh`). 밖에서 실행되면 설정 화면에 경고하고, 접었을 때만 숨기는 단순 동작으로 자동 전환 |
| 숨겨진 항목의 AX 좌표는 갱신되지 않음 | 접은 동안에는 좌표 대신 마지막으로 펼쳤을 때 측정한 영역을 사용 |
| 다른 앱의 항목 순서를 바꾸는 공개 API가 없음 | 시스템 파일 수정 없이 ⌘드래그 재현만 사용(실기기에서 동작 확인) |
| macOS 27에서 메뉴 막대는 `MenuBarAgent`가 디스플레이별 창 하나로 그림(실험으로 확인) | 항목별 창 캡처 대신 메뉴 막대 띠를 한 번 찍어 AX 좌표로 잘라냄 |
| 셸에서 바로 실행하면 앱 쪽 상태 항목 창의 x좌표가 0으로 나옴(앱 번들로 실행하면 정상) | 자기 항목 위치도 AX에서 읽고, AX 식별자 → 왼쪽 끝 순서로 역할 판별 |
| **macOS 27.2에서는 MenuBarAgent가 상태 항목 폭(`length`)과 넓은 내용물을 모두 무시함** (자가 테스트 캡처로 확인: 접으면 구분자만 사라지고 숨김 영역 항목은 그대로 보임) | 구분자 폭 방식의 숨기기는 macOS 26 이하에서만 유효. macOS 27 대응은 아래 "한계" 참고 |
| AX는 넓어진 구분자를 왼쪽 끝 고정·오른쪽으로 늘어난 것처럼 보고함 | 영역 판정·배치 검증을 구분자 왼쪽 끝(minX) 기준으로 변경 |
| 별도 헬퍼 프로세스나 외부 연결 지점은 권한·공격 면을 넓힘 | 헬퍼 없이 앱 안의 전용 큐에서 스캔하고, 네트워크 리스너를 두지 않음 |

## 한계와 알려진 위험

- **macOS 27.2 실기기 결과** (`--self-test`, `--assessment-probe`, 단계별 메뉴 막대 캡처로 확인):
  - 동작함: 항목 인식, 영역 판정, ⌘드래그 이동, 클릭, 원래 배치 복원, assessment mode로 숨김 영역 앱 숨기기/되돌리기, 빈 곳 히트 테스트
  - 제약: 앱 단위 숨김. **`/Applications`에서 실행해야 함** — 밖에서 실행하면 접은 동안 토글도
    사라지고(빈 곳 클릭·단축키로 펼침), 펼치면 "항상 숨김" 항목도 함께 보이는 단순 동작으로 전환됨
  - 실험 중 잘못 세웠던 가설(“숨김을 요청한 앱 자신의 항목은 숨겨진다”, “팀 ID가 필요하다”)은
    모두 실행 위치 문제였음. 팀 ID 유무는 `/Applications`에서 다시 확인하지 않았음
  - 클릭 안정성: `--click-test`(빈 곳·토글을 번갈아 8회 실제 클릭, 상태 변화 원인 기록 + 캡처)에서
    매 클릭 정확히 1회 상태 변화. 상태 변경 직후 0.6초 내 빈 곳 클릭은 무시(디바운스)
  - 깜빡임: 요청이 여러 개 켜져 있으면 시스템은 허용 목록의 **합집합**을 적용함(실험으로 확인). 그래서 숨김
    상태를 바꿀 때 새 요청이 "적용됨"을 알린 뒤에 이전 요청을 해제해 빈틈이 없게 함(이전엔 먼저 해제해서
    숨김 아이콘이 잠깐 다시 나타났음). 시스템 요청은 0.45초 간격으로 묶어 보냄.
    `--flicker-test`(약 0.1초 간격 캡처로 아이콘 양 추적) 결과 0.8초 간격 전환에서는 깜빡임 없음.
  - 남은 현상: MenuBarAgent가 요청 후 약 0.3~0.6초 늦게 다시 그리므로, 그보다 빠르게 펼쳤다 접으면
    직전 상태가 잠깐 보였다 사라질 수 있음(시스템 동작이라 앱에서 줄일 수 없음)
  - 직접 ⌘드래그한 배치 반영: 펼친 상태에서 메뉴 막대 위 드래그(누른 곳과 뗀 곳이 4pt 이상 차이)를
    감지해 다시 스캔하고, 드래그 직후 바로 접으면 접기 전에 빠른 스캔(항목이 있던 앱만)을 한 번 함.
    `--drag-collapse-test`로 확인(`--legacy-collapse`를 붙이면 수정 전 동작을 재현)
  - 숨겨진 항목의 영역은 앱 단위로도 기억함. 시스템이 숨긴 앱은 AX가 낡은 좌표를 주거나 이름 정보를
    다르게 주거나 스캔에서 아예 빠질 수 있어서, 펼친 상태의 "항상 숨김" 앱과 스캔에서 빠진 숨김 앱은
    기억된 영역을 그대로 씀(이것이 없으면 해당 앱이 잠깐 드러났음)
  - 구분자 폭(`length`)·넓은 투명 이미지(`--hiding-strategy=wideImage`) 방식은 macOS 27에서 무시됨
  - **비공개 API라 macOS 업데이트로 깨질 수 있습니다.** 사용할 수 없게 되면 MenuTuck은 구분자 폭 방식으로 돌아가며, 그 방식은 macOS 27에서 숨기지 못합니다.
- macOS 26 이하에서 구분자 폭 방식은 이 저장소에서 실기기로 확인하지 않았습니다.
- 강제 선택: `--hiding-backend=length|assessment` (테스트용)
- 확인 도구: `--diagnose`(읽기 전용 JSON 보고서), `--self-test`(가장 왼쪽 비애플 항목을 숨김 영역으로 옮겼다가 되돌리며 단계별로 확인,
  `~/Library/Logs/MenuTuck/self-test-*/`에 결과와 캡처 저장, 실행 중 3~4초간 포인터가 자동으로 움직임). 두 모드 모두 MenuTuck이 실행 중이면 거부됩니다.
- 권한 유지: 서명 인증서가 다시 빌드해도 같으면 권한이 유지됩니다. `build-app.sh`는
  Apple Development(Xcode › 설정 › 계정의 무료 개인 팀) → `MenuTuck Local Signing`
  (`Scripts/create-local-signing-identity.sh`) → ad-hoc 순으로 고릅니다.
  Apple Development로 서명이 `errSecInternalComponent`로 실패하면, 발급 중간 인증서(WWDR G3)가
  키체인에 없는 것입니다. apple.com/certificateauthority에서 받아 Apple Root CA로 검증한 뒤 추가하세요.
- 다른 메뉴 막대 관리자와 같이 쓰면 서로의 구분자를 밀어낼 수 있습니다. 하나만 쓰세요.
- 숨겨진(화면 밖) 항목은 찍을 수 없어서, 마지막으로 보였을 때의 이미지를 씁니다. 한 번도 보인 적 없으면 앱 아이콘입니다.
- "이동"은 ⌘드래그 재현이라 macOS 버전이나 앱에 따라 실패할 수 있습니다. 실패하면 직접 ⌘드래그하세요.
- 노치가 있는 화면에서 공간이 부족하면 macOS가 항목을 노치 뒤로 숨깁니다. 이때는 플로팅 바를 쓰세요.
- 위치 초기화는 AppKit이 저장하는 `NSStatusItem Preferred Position …` 값을 지우고 재시작합니다.
  macOS 27에서 시스템이 위치를 다른 곳에 보관한다면 초기화가 완전하지 않을 수 있습니다.

## 데이터 저장 위치

- 설정: `UserDefaults`(`dev.menutuck.MenuTuck`)의 `MenuTuck.settings.v1`
- 항목 이미지 캐시: `~/Library/Application Support/MenuTuck/ItemImages/`
- 진단 보고서: `~/Library/Logs/MenuTuck/`
- 로그: `log stream --predicate 'subsystem == "dev.menutuck.MenuTuck"'`

## 라이선스

[MIT](LICENSE)
