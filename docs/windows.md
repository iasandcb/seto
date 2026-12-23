# Windows용 세토 (1단계)

하드웨어 키보드 입력기입니다. 한글 자판은 세벌식 390(기본)·두벌식·세벌식 최종이고, 조합·한/영 자동 전환은 macOS·Android와 같은 Rust `Session`(`core-rs/seto-core`)을 직접 호출합니다. UniFFI는 쓰지 않습니다. 이 단계는 **Windows 11 x64**만 대상으로 하고, DLL은 **서명하지 않습니다**. 32비트와 ARM64는 만들지 않습니다.

## 빌드

Windows에서 Rust stable과 MSVC 빌드 도구가 필요합니다.

```powershell
rustup target add x86_64-pc-windows-msvc
cd core-rs
cargo test --workspace
cargo build -p seto-tsf --release --target x86_64-pc-windows-msvc
```

결과 DLL은 `core-rs\target\x86_64-pc-windows-msvc\release\seto_tsf.dll`입니다. 키 판정과 세션 드라이버 단위 테스트는 macOS·Linux의 `cargo test -p seto-tsf`에서도 돌아갑니다. COM 서버만 Windows 타깃에서 컴파일됩니다.

## 설치

관리자 권한이 필요한 부분은 `regsvr32`입니다. 스크립트는 DLL을 `%LOCALAPPDATA%\Seto\seto_tsf-<시각>.dll`에 두고, 사전은 그 옆의 `seto_tsf-<시각>\Resources`에 파일마다 복사한 뒤 그 DLL만 등록합니다. 실행 중인 프로세스가 `korean-valid.txt`를 메모리에 매핑하고 있어도 새 폴더라 복사가 막히지 않습니다. 같은 내용의 파일은 건너뛰고, 잠긴 파일은 경고만 남긴 채 등록을 계속합니다.

### 다른 Windows 11 x64 PC

저장소, git, GitHub CLI 로그인은 필요 없습니다. PowerShell에 아래 한 줄을 붙여 넣습니다. 공개 릴리스 zip을 받아 풀고, 그 폴더의 `install.ps1`을 실행합니다. `regsvr32` 승인 창이 뜹니다.

```powershell
$dest = Join-Path $env:TEMP 'seto-windows-x64'; New-Item -ItemType Directory -Force -Path $dest | Out-Null; Invoke-WebRequest -Uri 'https://github.com/iasandcb/seto/releases/download/windows-v0.1.0/seto-windows-x64.zip' -OutFile (Join-Path $dest 'seto-windows-x64.zip') -UseBasicParsing; Expand-Archive -Path (Join-Path $dest 'seto-windows-x64.zip') -DestinationPath $dest -Force; $ps = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'; if (-not [Environment]::Is64BitProcess) { $nativePs = Join-Path $env:SystemRoot 'Sysnative\WindowsPowerShell\v1.0\powershell.exe'; if (Test-Path -LiteralPath $nativePs) { $ps = $nativePs } }; & $ps -NoProfile -ExecutionPolicy Bypass -File (Join-Path $dest 'install.ps1')
```

zip을 풀면 `seto_tsf.dll`, `Resources\`, `install.ps1`, `uninstall.ps1`, `seto-register.ps1`이 한 폴더에 있습니다. DLL과 사전은 스크립트 옆에 있습니다. DLL은 VC++ 런타임을 정적으로 포함하므로 `VCRUNTIME140.dll` 재배포 패키지가 필요 없습니다. 32비트 PowerShell에서 실행하면 스크립트가 64비트 PowerShell로 다시 실행합니다. 등록이 끝나면 `regsvr32` 종료 코드와 `HKLM\SOFTWARE\Classes\CLSID\{8F3C1E90-390B-4A6E-B7D2-5E70A11E0001}\InprocServer32`, TIP 프로필 키를 출력합니다. 성공은 그 키가 방금 복사한 DLL을 가리키고 종료 코드가 0인 것입니다. 종료 코드 3은 DLL을 읽지 못한 경우입니다. 같은 폴더에서 제거하려면 64비트 PowerShell로 `.\uninstall.ps1`을 실행합니다. 위 명령으로 받은 폴더에서는 다음입니다.

```powershell
$ps = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'; if (-not [Environment]::Is64BitProcess) { $nativePs = Join-Path $env:SystemRoot 'Sysnative\WindowsPowerShell\v1.0\powershell.exe'; if (Test-Path -LiteralPath $nativePs) { $ps = $nativePs } }; & $ps -NoProfile -ExecutionPolicy Bypass -File (Join-Path $env:TEMP 'seto-windows-x64' 'uninstall.ps1')
```

`windows-v0.1.0`은 prerelease입니다. 정식 릴리스 주소는 `https://github.com/iasandcb/seto/releases/latest/download/seto-windows-x64.zip` 입니다. 이 주소는 prerelease를 제외한 최신 릴리스만 가리키므로, 정식 태그가 생기기 전에는 위의 태그 주소를 사용합니다. 태그를 적지 않고 미리보기를 포함한 가장 최근 zip을 받으려면 저장소에서 다음을 실행합니다.

```powershell
powershell -ExecutionPolicy Bypass -File scripts\windows\install-release.ps1
```

`-Tag windows-v0.1.0` 은 그 태그로 고정합니다. `-Stable` 은 `releases/latest/download/seto-windows-x64.zip` 만 받습니다. 이 스크립트는 이미 등록된 `seto_tsf*.dll`을 먼저 해제한 뒤 새 DLL을 등록하므로, 승인 창이 두 번 뜰 수 있습니다.

미리보기를 포함한 최근 zip을 저장소 없이 고르려면:

```powershell
$headers = @{ 'User-Agent' = 'seto-windows-install'; 'Accept' = 'application/vnd.github+json' }
$releases = @(Invoke-RestMethod -Headers $headers -Uri 'https://api.github.com/repos/iasandcb/seto/releases?per_page=20')
$url = $null
foreach ($rel in $releases) {
    $asset = @($rel.assets) | Where-Object { $_ -and $_.name -eq 'seto-windows-x64.zip' } | Select-Object -First 1
    if ($asset) { $url = $asset.browser_download_url; break }
}
if (-not $url) { throw 'seto-windows-x64.zip 이 있는 릴리스가 없습니다.' }
$dest = Join-Path $env:TEMP 'seto-windows-x64'
New-Item -ItemType Directory -Force -Path $dest | Out-Null
Invoke-WebRequest -Uri $url -OutFile (Join-Path $dest 'seto-windows-x64.zip') -UseBasicParsing
Expand-Archive -Path (Join-Path $dest 'seto-windows-x64.zip') -DestinationPath $dest -Force
$ps = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
if (-not [Environment]::Is64BitProcess) {
    $nativePs = Join-Path $env:SystemRoot 'Sysnative\WindowsPowerShell\v1.0\powershell.exe'
    if (Test-Path -LiteralPath $nativePs) { $ps = $nativePs }
}
& $ps -NoProfile -ExecutionPolicy Bypass -File (Join-Path $dest 'install.ps1')
```

### 이 PC에서 빌드한 경우

```powershell
powershell -ExecutionPolicy Bypass -File scripts\windows\install.ps1
```

GitHub Actions 산출물(`seto-windows-x64`)을 푼 경우에도 `seto_tsf.dll`과 `Resources\`가 스크립트 옆에 있습니다. 그 폴더에서 `install.ps1`을 실행합니다. 다른 경로의 DLL은 `-DllPath`, 사전 폴더는 `-Resources`로 지정합니다.

사전(`english-words.txt`, `english-extra.txt`, `korean-words.txt`, `korean-valid.txt`)이 있으면 자동 한/영 전환이 macOS와 같은 사전을 씁니다. 없어도 세벌식 조합 자체는 동작합니다.

등록 후:

1. 한국어 언어 팩이 없으면 설정 → 시간 및 언어 → 언어 및 지역에서 한국어를 추가합니다.
2. 한국어 옵션 → 키보드에서 **세토**를 추가합니다. 목록에 없으면 한 번 로그아웃했다가 다시 로그인합니다.
3. 작업 표시줄 입력 표시기에서 세토를 고릅니다. 프로필 언어는 ko-KR(`0x0412`)입니다.

## 최신 빌드로 바꾸기

공개 릴리스로 바꾸는 명령은 위의 한 줄, 또는 `install-release.ps1`과 같습니다. 새 DLL과 사전은 항상 새 `seto_tsf-<시각>` 이름에 들어가므로, 이미 켜 둔 앱이 예전 사전을 잡고 있어도 로그아웃할 필요가 없습니다. 사전 복사가 실패해도 DLL 등록은 진행됩니다. 시험하는 앱만 다시 열면 됩니다.

`gh`로 특정 브랜치의 Actions 산출물을 받으려면 로그인이 필요합니다.

```powershell
powershell -ExecutionPolicy Bypass -File scripts\windows\update.ps1 -Branch main
```

`-Branch`를 생략하면 `gh pr view`가 가리키는 PR 브랜치, 그것도 없으면 현재 git 브랜치를 씁니다.

## 릴리스

`windows-v*` 태그를 푸시하면 `.github/workflows/windows-release.yml`이 `windows-latest`에서 DLL을 빌드하고 `seto-windows-x64.zip`을 그 태그의 GitHub Release에 올립니다. 이 워크플로 파일이 main에 있어야 태그 푸시가 실행됩니다. 버전 뒤에 하이픈이 있으면(`windows-v0.2.0-rc.1`) prerelease입니다. 하이픈이 없으면 정식 릴리스이고, 정식 릴리스 주소가 그 zip을 가리킵니다. Actions에서 수동으로 실행할 때는 태그, 빌드할 커밋, prerelease 여부를 지정할 수 있습니다.

## 제거

```powershell
powershell -ExecutionPolicy Bypass -File scripts\windows\uninstall.ps1
```

`%LOCALAPPDATA%\Seto` 아래의 `seto_tsf*.dll` 등록을 지우고, 지울 수 있는 DLL과 `seto_tsf-<시각>` 사전 폴더를 삭제합니다. 사용 중인 파일은 경고만 남기고 넘어갑니다. 로그아웃한 뒤 같은 경로를 지우면 됩니다.

## 동작

- 물리 글쇠는 스캔 코드(ANSI QWERTY 위치)로 읽고, 스캔 코드가 없으면 가상 키로 읽습니다. 그 문자를 선택한 자판의 `Session`에 넘깁니다. 기본은 세벌식 390입니다.
- 자판은 **설정 → 시간 및 언어 → 언어 및 지역 → 한국어 → 키보드 → 세토 → 옵션**에서 고릅니다. **세벌식 390**·**두벌식**·**세벌식 최종** 중 하나를 고르고 확인을 누르면 조합 중인 단어를 확정하고 다음 글부터 그 자판으로 읽습니다. 선택은 `HKCU\Software\Seto`의 문자열 값 `keyboardLayout`(`sebeol390`, `dubeol`, `sebeolFinal`)에 저장되고, 이미 켜져 있는 세토가 그 값을 바로 읽습니다. 다시 로그인하지 않아도 됩니다. 값이 없거나 알 수 없으면 세벌식 390입니다. 대화 상자의 단추는 Windows가 주 단추로 누르므로, 마우스 단추를 바꿔 쓴 경우에도 같습니다. 풍선 도움말은 `세토 한글 (세벌식 390)`처럼 현재 자판을 보여 줍니다.
- Windows 11 작업 표시줄 입력 표시기는 `GUID_LBI_INPUTMODE`의 `InitMenu`를 호출하지 않습니다. 보조 클릭이 `OnClick(TF_LBI_CLK_RIGHT)`로 전달되면 같은 세 자판이 팝업으로 열리고, 주 클릭은 한/영 전환입니다. 팝업이 보이지 않으면 위의 옵션 경로를 씁니다.
- 조합 중 한글은 밑줄(`TF_ATTR_INPUT`, 실선)로 표시합니다.
- 공백·문장 부호·단어 경계는 코어가 확정합니다. Enter·Tab·Esc·방향키·포커스를 잃으면 조합을 확정한 뒤 그 키는 앱으로 넘깁니다.
- Backspace는 코어를 거칩니다. 조합이 없으면 앱이 지웁니다.
- **Ctrl+Shift+Backspace**는 조합 중인 글자를 확정하지 않고 버리고, 되돌리기·Shift+Space 추적을 비웁니다. 현재 한/영은 유지하며 키는 앱으로 넘기지 않습니다. Ctrl만 누른 Backspace는 이전처럼 조합을 확정한 뒤 앱 단축키로 전달합니다.
- 한/영은 `VK_HANGUL`(한/영 키)과 **오른쪽 Alt** 탭입니다. Shift+Space도 전환입니다. Shift를 누른 뒤 다른 글쇠를 치고 Space를 누르면 일반 공백입니다(macOS `ShiftSpaceToggleTracker`와 같음).
- 작업 표시줄 입력 표시기는 한글일 때 **가**, 영문일 때 **A**입니다. Microsoft 한글 IME와 같이 `GUID_LBI_INPUTMODE` 버튼과 변환 모드 구획(`TF_CONVERSIONMODE_NATIVE`가 한글)을 같이 갱신합니다. 한/영 키, 오른쪽 Alt, Shift+Space, 모드가 바뀌는 자동 전환, 포커스가 바뀔 때 바뀝니다. 표시기를 누르면 한/영이 전환됩니다. 글자는 굵고 배경은 투명입니다. 작업 표시줄이 밝으면(`SystemUsesLightTheme`) 검은 글자, 어두우면 흰 글자이며, 테마가 바뀌면 다시 그립니다. 16·20·24·32px를 갖춰 DPI에 맞는 크기를 씁니다.
- 오른쪽 Alt를 누른 채 다른 키를 치면 전환하지 않고, 그 키는 Alt 단축키로 넘깁니다. 왼쪽 Alt·Ctrl·Win 단축키는 조합만 확정하고 앱에 그대로 전달합니다.
- 암호 칸과 TSF 보안 모드에서는 조합하지 않고 키를 넘깁니다.

## 알려진 한계

- 서명되지 않은 DLL입니다. 조직 정책이 미서명 텍스트 서비스를 막으면 목록에 나타나지 않습니다. 활성화, 키, 편집 세션, 패닉은 `%LOCALAPPDATA%\Seto\seto-tsf.log`에 남습니다. 앱이 죽으면 그 파일을 보내 주세요.
- 편집은 비동기 TSF 편집 세션으로 넣습니다. Windows 11 메모장 같은 몰입형 앱은 동기 세션에서 프로세스가 죽을 수 있어 그렇게 했습니다. 키가 매우 빨리 이어져도 세션은 순서대로 적용됩니다. 앱이 그 사이에 커서를 옮기면 조합이 어긋날 수 있고, 포커스를 잃으면 세션을 비웁니다.
- 후보 창, 소프트 키보드, Caps Lock 한/영 전환은 없습니다. Caps Lock은 대문자 고정을 만들지 않도록 먹습니다.
- 오른쪽 Alt는 한/영 키로 쓰므로 AltGr이 아닙니다. 단축키는 왼쪽 Alt를 씁니다.
- 숫자 패드와 F키는 조합하지 않고 앱으로 넘깁니다.
- 오타 기록 파일, 터미널·주소창 전용 모드는 이 단계에 없습니다. 터미널도 일반 한글 모드로 시작합니다.
- x64 전용입니다.

## 손으로 확인할 목록

각 앱에서 세토를 고른 뒤 확인합니다.

| 앱 | 확인할 것 |
| --- | --- |
| 메모장 | `kf`가 밑줄 그은 `가`로 보이다가 Space로 `가 `가 확정되는지. Backspace가 음절을 되돌리는지. Enter가 줄을 바꾸며 조합을 끝는지. 한/영 키, 오른쪽 Alt 탭, Shift+Space가 다음 글의 한/영을 바꾸는지. 작업 표시줄 입력 표시기가 그에 맞춰 가와 A로 바뀌고, 표시기를 누르면 모드가 바뀌는지. Ctrl+C가 글자를 집어넣지 않는지. |
| 설정 | 설정 → 시간 및 언어 → 언어 및 지역 → 한국어 → 키보드의 세토 → 옵션에서 두벌식을 고르면, 켜 둔 메모장을 끝내지 않아도 다음 글부터 두벌식인지. 세토를 다시 골라도 그 자판이 유지되는지. |
| Chrome | 웹 페이지 입력칸과 주소창에서 조합 밑줄과 확정이 같은지. Ctrl+T 같은 단축키가 페이지로 가는지. 암호 칸은 쿼티 그대로인지. |
| VS Code | 편집기에서 `했어`(글쇠 `mr2jt`)가 조합되다 Space나 Enter로 확정되는지. 확정된 영문이 자동 전환으로 바뀌는지(사전을 설치했을 때). |
| Windows Terminal | Enter가 조합을 확정하고 셸에 줄을 넘기는지. Ctrl+C가 셸 단축키로 동작하는지. 방향키가 커서를 옮기는지. |

자동 전환을 보려면 `%LOCALAPPDATA%\Seto\seto_tsf-<시각>\Resources`에 사전이 있는지 확인합니다. 사전이 없으면 한글 조합만 기대하면 됩니다.
