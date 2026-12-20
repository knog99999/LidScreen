<p align="center">
  <img src="./docs/ui-design/readme/lidscreen.webp" width="100%" alt="LidScreen · 리드스크린">
</p>

<h1 align="center">덮개를 닫은 맥북에 원격 접속</h1>

<p align="center">
  LidScreen은 외장 모니터나 더미 플러그 없이 Parsec에서 쓸 수 있는 가상 화면을 만듭니다.
</p>

<p align="center">
  <img src="./docs/ui-design/readme/platform.svg" alt="macOS 15 이상, Objective-C">
  <img src="./docs/ui-design/readme/display.svg" alt="1080p HiDPI, 60 Hz">
  <img src="./docs/ui-design/readme/connection.svg" alt="USB-C, Parsec">
</p>

<p align="center">
  <a href="#빠른-시작"><strong>빠른 시작</strong></a> ·
  <a href="#전원-연동"><strong>전원 연동</strong></a> ·
  <a href="#메뉴-막대"><strong>메뉴 막대</strong></a> ·
  <a href="#문제-해결"><strong>문제 해결</strong></a> ·
  <a href="#제거"><strong>제거</strong></a>
</p>

## 가상 화면 연결하기

메뉴 막대에서 **LidScreen 열기**를 선택하고 **HiDPI (2×)** 모드로 시작하세요.
Parsec의 **Settings → Host → Display**에서 **LidScreen**을 선택한 뒤 맥북 덮개를 닫으면 됩니다.

![LidScreen의 HiDPI 설정, 메뉴 막대의 자동 시작 옵션, 가상 화면에 표시되는 연결 안내창](./docs/ui-design/readme/display-journey.webp)

<details>
<summary>화면 예시 크게 보기</summary>

[화면 설정](./docs/ui-design/readme/settings.webp) ·
[자동 시작 메뉴](./docs/ui-design/readme/menu.webp) ·
[가상 화면](./docs/ui-design/readme/virtual-display.webp) ·
[사용 중 상태](./docs/ui-design/readme/active.webp)

설정 창과 연결 안내창은 1.3 소스로 렌더링했습니다. 메뉴와 가상 데스크톱은 설명용 예시입니다.
연결 안내창은 앱 창에서 직접 시작할 때 나타납니다. 자동 시작 시에는 이 창이 뜨지 않습니다.

</details>

## 빠른 시작

macOS 15 이상에서 Xcode Command Line Tools와 [Parsec](https://support.parsec.app/hc/en-us/articles/32381394408596-Parsec-App-for-macOS)을 준비하세요. Apple Silicon 맥북에서 테스트했습니다.

1. 저장소 루트에서 `./build.sh`를 실행합니다.
2. 생성된 `LidScreen.app`을 **응용 프로그램** 폴더로 옮깁니다. 전원 서비스가 `/Applications/LidScreen.app` 경로를 확인합니다.
3. 터미널에서 아래 명령을 실행해 로그인 항목과 전원 서비스를 등록합니다.

   ```sh
   /Applications/LidScreen.app/Contents/MacOS/LidScreen --setup
   ```

4. macOS가 승인을 요청하면 **시스템 설정 → 일반 → 로그인 항목 및 확장 프로그램**에서 LidScreen의 백그라운드 실행을 허용합니다.
5. 충전기를 연결하고 LidScreen을 실행합니다. 메뉴 막대에 **LidScreen 사용 중**이 표시되면 Parsec에서 가상 화면을 선택합니다.

같은 설치본에서는 전원을 다시 연결할 때마다 관리자 인증을 할 필요가 없습니다. 앱을 다시 빌드하거나 교체하면 승인이 필요할 수 있습니다.

## 전원 연동

덮개를 닫은 상태에서 **덮개를 닫아도 잠자기 방지**와 **전원 연결 시 자동 시작**을 켜 두면 충전기 연결 상태에 맞춰 동작합니다.

![충전기를 빼면 가상 화면을 끄고 잠자기를 요청합니다. 다시 꽂아 맥이 깨어나면 가상 화면을 복구합니다.](./docs/ui-design/readme/power-cycle.webp)

- **이동할 때** 덮개를 닫고 충전기를 빼세요. 배터리로 전환되면 LidScreen이 잠자기를 요청합니다. 덮개가 열려 있으면 가상 화면과 잠자기 방지만 해제합니다.
- **다시 접속할 때** 충전기를 꽂으세요. 맥이 깨어나면 LidScreen이 화면을 복구합니다. Parsec이 꺼져 있으면 백그라운드로 실행합니다. 잠금 화면이 나타나면 직접 로그인하세요.

> 충전기를 꽂았을 때 macOS가 깨어나야 화면을 복구할 수 있습니다. 반응이 없으면 덮개를 열어 주세요. 재부팅 뒤에는 먼저 맥에서 사용자 로그인을 마쳐야 합니다.

<details>
<summary>테스트 환경과 결과</summary>

macOS 27.3이 설치된 Apple Silicon 맥북에서 외장 모니터 없이 덮개를 닫고 테스트했습니다.

| 측정 항목 | 결과 |
| --- | --- |
| 전원 분리 감지부터 잠자기 요청까지 | 약 0.85초 |
| 실제 잠자기 진입 | 분리 후 약 5초 |
| 전원 연결 감지부터 가상 화면 생성까지 | 약 0.84초 |
| 화면 복구 후 Parsec | 기존 호스트를 재시작하지 않고 재접속 및 로그인 확인 |

약 25초간 잠든 뒤 전원을 다시 연결한 한 번의 측정입니다. 장시간 잠자기 후의 복귀는 확인하지 않았습니다. 가상 화면을 생성하는 시간과 Parsec 접속을 완료하는 시간은 다릅니다.

</details>

## 메뉴 막대

겹친 모니터 아이콘에서 설정을 변경합니다. 창을 닫거나 ⌘Q를 눌러도 가상 화면은 유지됩니다.

| 항목 | 동작 |
| --- | --- |
| 로그인 시 자동 실행 | macOS 로그인 시 앱을 실행합니다. 전원이 연결돼 있으면 가상 화면도 시작합니다. |
| 전원 연결 시 자동 시작 | 배터리에서 외부 전원으로 바뀌면 가상 화면을 시작합니다. |
| 전원 재연결 시 Parsec도 실행 | 가상 화면을 자동 복구한 뒤 Parsec이 꺼져 있을 때만 실행합니다. |
| 일시 중지 | 가상 화면을 끄고 직접 **다시 시작**할 때까지 자동 시작을 보류합니다. |
| LidScreen 완전히 종료 | 가상 화면과 앱이 설정한 잠자기 방지를 해제하고 종료합니다. |

## 문제 해결

<details>
<summary>Parsec에서 4K로 표시될 때</summary>

기본 모드는 1920 × 1080 HiDPI, 60 Hz입니다. 실제 렌더링 해상도는 3840 × 2160입니다. 전송 부하를 줄이려면 덮개를 연 뒤 **일시 중지**를 누르고 **표준 (1×)** 모드로 다시 시작하세요. 가상 화면의 주사율과 실제 전송 프레임은 다를 수 있습니다.

</details>

<details>
<summary>다시 연결했는데 화면이 나오지 않을 때</summary>

가상 화면이 준비되지 않으면 최대 32초 동안 복구를 시도합니다. 이후에도 접속할 수 없다면 덮개를 열고 메뉴에서 상태를 확인하세요. 필요하면 **가상 화면 시작**을 누르고 Parsec의 캡처 대상이 **LidScreen**인지 확인합니다.

</details>

<details>
<summary>전원 서비스와 잠자기 설정 확인하기</summary>

```sh
/Applications/LidScreen.app/Contents/MacOS/LidScreen --probe
ioreg -r -n IOPMrootDomain -d 1 | grep SleepDisabled
```

전원 서비스는 [SMAppService](https://developer.apple.com/documentation/servicemanagement/smappservice)로 등록됩니다. 앱과 서비스는 서로의 코드 서명을 확인합니다. 덮개 모드에서는 전원 서비스가 충전 중에 `pmset disablesleep` 설정을 관리합니다. 원래 잠자기를 꺼 둔 경우에는 그 설정을 유지합니다.

사용 전에 잠자기를 허용했는데 앱을 완전히 종료한 뒤에도 `SleepDisabled`가 `Yes`로 남아 있으면 `sudo pmset disablesleep 0`으로 복구할 수 있습니다.

</details>

## 개발과 테스트

`./test.sh`로 전원 재연결, 수동 일시 중지, 잠자기 취소 조건과 화면 복구 순서를 테스트합니다. 이 테스트는 실제 맥을 잠재지 않습니다.

[화면 생성](./Screen.m) · [전원 정책](./Automation.h) · [전원 관리](./Power.m) · [전원 서비스](./Helper.m)

가상 화면은 macOS 비공개 API인 `CGVirtualDisplay`를 사용하므로 운영체제 업데이트에 따라 호환성이 달라질 수 있습니다.

## 제거

덮개를 열고 메뉴에서 **LidScreen 완전히 종료**를 선택한 뒤 터미널에서 등록을 해제합니다.

```sh
/Applications/LidScreen.app/Contents/MacOS/LidScreen --unregister
```

등록 해제가 끝나면 응용 프로그램 폴더에서 LidScreen을 삭제합니다. 다른 빌드로 교체할 때도 이전 버전의 등록을 먼저 해제하세요.
