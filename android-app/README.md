# univille 안드로이드 앱 (v0.1, 프로토타입 빌드)

`prototype/campus-3d.html`(공사 중인 3D 캠퍼스 + 한눈에 + 게시판·시간표·제보)을 [Capacitor 7](https://capacitorjs.com)로 감싼 안드로이드 앱이에요.
화면과 기능은 프로토타입과 같고, 앱용으로 이것만 더했어요.

| 항목 | 내용 |
|---|---|
| 오프라인 | three.js·Jua 폰트·Capacitor를 앱 안에 넣어서 인터넷 없이도 열려요 (CDN 안 씀) |
| 뒤로 버튼 | 시트 → 패널 → 한눈에 순서로 닫고, 3D 홈에서는 두 번 누르면 종료 |
| 화면 | 세로 고정, 상태바·내비게이션 바와 겹치지 않게 여백, 밝은 테마 고정 |
| 터치 | 당겨서 새로고침·튕김 없음, 탭할 때 회색 번쩍임·길게 눌러 선택 없음 (입력칸은 선택 가능) |
| 아이콘·스플래시 | 안전모를 쓰고 벽돌을 쌓는 너구리. 앱의 3D 모델로 렌더링한 `assets/icon-foreground.png`에서 `scripts/make-icons.py`가 모든 크기를 만들어요 |
| 앱 정보 | 이름 `univille`, 패키지 `com.habindev.univille`, minSdk 23 (안드로이드 6) · targetSdk 35 |

## 빌드

필요한 것: Node 18+, JDK 21, Android SDK (platform 35, build-tools 35)

```bash
cd android-app
npm install
npm run apk        # www 생성 → cap sync → ./gradlew assembleDebug
```

결과물: `android/app/build/outputs/apk/debug/app-debug.apk`

- 웹 화면을 고쳤다면 `prototype/campus-3d.html`을 고친 뒤 `npm run apk`만 다시 하면 돼요. `www/`는 빌드할 때마다 새로 만들어져요(커밋 안 함).
- 아이콘을 다시 그리려면 `python3 scripts/make-icons.py` (Pillow 필요).
- SDK 경로는 `android/local.properties`의 `sdk.dir` 또는 `ANDROID_HOME`으로 알려 주세요.

## 로그인 (서버 연결)

학교 메일 → 6자리 코드 → 학과·닉네임 → 입장, 그리고 "나" 탭이 있어요 (`src/auth.js`, `src/auth.css`). 백엔드는 [16번 문서](../docs/16-backend.md#23-구현-상태-로그인).

```bash
SUPABASE_URL=https://<프로젝트>.supabase.co SUPABASE_ANON_KEY=<anon 키> npm run apk
```

- 두 값을 안 주면 **체험 모드**로 빌드돼요. 로그인 화면 없이 바로 들어가고, "나" 탭에 체험 모드 안내가 떠요.
- anon 키만 넣으세요. service_role/secret 키를 넣으면 빌드가 멈춰요.
- 테스트: `tests/api-smoke.mjs` (로그인 API 14개), `tests/login-e2e.cjs` (화면 13개). 실행 방법은 16번 문서 2.3.

## 아직 아닌 것

- 디버그 서명 APK예요. 플레이스토어에 올리려면 릴리스 키로 서명한 AAB(`./gradlew bundleRelease`)가 필요해요.
- 실서버(Supabase 프로젝트)는 아직 없어서 배포된 APK는 체험 모드예요. 게시판·시간표 데이터도 아직 예시예요.
