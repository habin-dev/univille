<img src="docs/images/icon.png" width="112" alt="안전모를 쓰고 벽돌을 쌓는 너구리, univille 앱 아이콘">

# univille

[![CI](https://github.com/habin-dev/univille/actions/workflows/ci.yml/badge.svg)](https://github.com/habin-dev/univille/actions/workflows/ci.yml)

**글을 쓰고 답변을 달면 벽돌이 쌓여, 우리 학교 건물이 3D로 지어지는 대학 커뮤니티.**

![공사 중인 캠퍼스를 걸어 다니다 벽돌을 쌓아 도서관을 완공하는 모습](docs/images/demo.gif)

**[▶ 브라우저에서 해보기](https://habin-dev.github.io/univille/)** · [완공된 캠퍼스 보기](https://habin-dev.github.io/univille/complete/) · [영상 (30초)](docs/images/demo.mp4) · [한 장으로 보기](docs/images/overview.jpg) · [개발 케이스 스터디](docs/17-case-study.md)

> 동작하는 프로토타입입니다. 화면의 글·시간표·숫자는 예시 데이터이고, 성결대학교 공식 서비스가 아닙니다.

## 무엇을 만들었나

- **3D 캠퍼스**: 학과 동물 캐릭터로 걸어 다니며 건물을 짓는다. 휴대폰에서 손가락 하나로 조작한다.
- **2D 화면**: 매일 쓰는 게시판, 시간표, 학식, 제보는 "한눈에"에서 바로 연다.
- **서버**: 학교 메일 인증, 익명 게시판, 벽돌 지급 규칙을 PostgreSQL 함수로 구현했다.
- **안드로이드 앱**: 같은 웹 코드를 오프라인에서도 열리는 앱으로 빌드한다.

## 풀었던 문제

| 문제 | 해결 | 확인 |
|---|---|---|
| 익명 글의 작성자가 API로 새는 것 | 테이블을 숨기고, 컬럼을 직접 고르는 함수만 공개 | 결과에 작성자 id가 있으면 테스트 실패 |
| 동시에 요청하면 하루 상한이 뚫리는 것 | 사용자 단위 잠금 | 동시 40건: 잠금 없음 **40건** → 있음 **10건** (상한 10) |
| 학교 메일 유출 시 익명이 깨지는 것 | 우리 테이블에는 HMAC 값만 저장 | 1메일 1계정, 다른 도메인 거절 테스트 |
| 터치에서 회전과 누르기가 충돌하는 것 | 이동 거리로 구분, 48px 조준 보정 | 직접 써 보며 세 번 수정 |

과정과 버린 선택지는 [케이스 스터디](docs/17-case-study.md)에 있다.

## 구조

```mermaid
flowchart LR
  subgraph client[클라이언트 · 웹 코드 하나]
    web[웹 데모]
    app[안드로이드 앱<br/>Capacitor]
  end
  subgraph supabase[Supabase]
    auth[Auth<br/>메일 코드 로그인]
    edge[Edge Function<br/>verify-school]
    rpc[public 스키마<br/>RPC 함수만 공개]
    db[(app 스키마<br/>테이블 비공개)]
    cron[pg_cron<br/>1분마다 건물 집계]
  end
  app --> auth
  auth -- 가입 훅: 학교 메일만 --> db
  app --> edge --> rpc
  app --> rpc --> db
  cron --> db
```

웹 데모는 서버 없이 예시 데이터로 돈다. 앱은 지금 로그인까지 연결되어 있고, 게시판과 시간표 연결은 남은 일이다.

**기술**: Three.js · JavaScript · Capacitor · PostgreSQL · Supabase · Deno · Playwright · GitHub Actions

## 실행

```bash
cd android-app && npm install
npm run build:site                                   # 웹 데모 → ../_site
npx serve ../_site
```

```bash
CONTROL=1 bash supabase/tests/run.sh                 # DB 테스트 (PostgreSQL 16)
```

안드로이드 빌드는 [android-app](android-app/README.md), 로그인 서버를 로컬에서 띄우는 방법은 [16번 문서](docs/16-backend.md#23-구현-상태-로그인)에 있다.

| 폴더 | 내용 |
|---|---|
| [`prototype`](prototype) | 3D 캠퍼스와 2D 화면 원본 (`island-3d-legacy.html`은 이전 섬 컨셉) |
| [`android-app`](android-app/README.md) | 앱 빌드, 로그인 화면, 로그인 테스트 |
| [`supabase`](supabase) | DB 스키마, 인증 함수, 보안·동시성 테스트 |
| [`tools/timetable`](tools/timetable/README.md) | 강의시간표 PDF → 과목 데이터 변환기 |
| [`docs`](docs) | 기획·설계 문서 |

## 기획

<details>
<summary>서비스 기획 한 장 요약</summary>

| | |
|---|---|
| **목적** | 전국 대학생이 지금 쓰는 대학 커뮤니티 **대신** 쓰는 플랫폼 |
| **원칙** | 캠퍼스는 이유가 아니라 결과. 기본 기능은 절대 잠그지 않는다 |
| **컨셉** | 실제 캠퍼스 부지·건물을 함께 짓는다. 첫날엔 정문 앞 **임시 천막**에서 모든 기능을 쓰고, 건물이 완공되면 기능이 건물로 이사 |
| **건물 = 기능** | 도서관 = 강의평, 강의동 = 시간표, 학생식당 = 학식, 학생회관 = 게시판… |
| **기능** | 5개 층: ① 매일 열 이유 ② 머무를 이유 ③ 사람 연결 ④ 다시 올 이유 ⑤ 나를 표현 |
| **기여** | 다른 학생에게 도움이 된 행동 = 🧱 벽돌. 행동 종류에 맞는 건물로 감 (강의평 → 도서관) |
| **보상** | 학교: 건물 완공, 랜드마크 완공 축제. 개인: 등급·장비·편의 혜택, 건물 명판 |
| **경쟁** | 주간 학과 건축팀 (학과 하우스), 시즌 학교 대항 (이번 시즌 건축량) |
| **파일럿** | **성결대학교**, 랜드마크 재림관 |
| **성공 기준** | 오픈 8주: 재학생 15% 가입, 시간표 등록 60%, D7 35%, 강의평 500개 |

### 5개 층

| 층 | 역할 | 기능 |
|---|---|---|
| 1 | 매일 열 이유 | 시간표 + 오늘 수업 카드, 강의평, 학식, 공지 요약, D-day |
| 2 | 머무를 이유 | 게시판, 질문 & 답변, **지금 캠퍼스** (실시간 제보), 학과 라운지 |
| 3 | 사람 연결 | 장터, 스터디·팀플 매칭, 같이 밥·택시, 분실물 |
| 4 | 다시 올 이유 | 벽돌, 건물 완공, 등급, 학과 건축팀, 학교 대항, 오늘의 목표 |
| 5 | 나를 표현 | 학과 동물 캐릭터, 건축 장비, 칭호, 건물 명판 |

</details>

<details>
<summary>기획·설계 문서 전체 목록</summary>

| 문서 | 내용 |
|---|---|
| [01. 비전과 원칙](docs/01-vision.md) | 목적, 문제, 설계 원칙, 타깃, 목표, 이름 |
| [02. 캠퍼스 세계 & 캐릭터](docs/02-campus-world.md) | 부지, 건물 = 기능, 임시 천막, 공사 단계, 끝나지 않게, 홈 화면 (3D + "한눈에"), 학과 동물 |
| [03. 기능 구성](docs/03-features.md) | 5개 층 상세, 강의 데이터 확보, 하루 사용 흐름 |
| [04. 기여도 설계](docs/04-contribution.md) | 행동별 벽돌, 쌓이는 건물, 완공 조건, 시즌 건축량, 어뷰징 방지 |
| [05. 보상 & 혜택](docs/05-rewards.md) | 개인 등급, 완공 보상, 오늘의 목표, 재화, 알림 |
| [06. 경쟁 구조](docs/06-competition.md) | 학과 건축팀, 학교 대항, 협력 이벤트, 과열 방지 |
| [07. 커뮤니티 정책](docs/07-community-policy.md) | 익명성, 게시판별 성격, 운영, 법적 체크리스트 |
| [08. 성장 전략](docs/08-growth.md) | 콜드 스타트, 단계별 확산, 바이럴, 지표 |
| [09. MVP & 검증](docs/09-mvp-and-validation.md) | 가설, 개발 전 검증, MVP 범위, 성공 기준, 이벤트 |
| [10. 기술 구조](docs/10-tech.md) | 스택, 캠퍼스 생성 파이프라인, 성능 등급, 데이터 모델 |
| [11. 로드맵](docs/11-roadmap.md) | 단계별 일정 |
| [12. 리스크 & 결정](docs/12-risks-and-decisions.md) | 위험 요소, 결정 완료·대기 |
| [13. 파일럿: 성결대학교](docs/13-pilot-sungkyul.md) | 색상, 학과 → 동물, 건물 → 역할, 확인할 것 |
| [14. 성결대학교 데이터 조사](docs/14-sungkyul-data.md) | 강의시간표·학식·학사일정·셔틀 출처, 건물별 실제 쓰임, 모르는 것 목록 |
| [15. 숨은 공간: 학생회관 오락실](docs/15-arcade.md) | 학생회관 완공 시 열리는 오락실 (행운 뽑기, 보너스 벽돌, 쌓기 게임, 퀴즈), 도박 구조를 넣지 않는 이유 |
| [16. 백엔드 설계](docs/16-backend.md) | Supabase 구조, 로그인·학교 인증, 실제 DB 스키마와 보안 규칙(테스트 포함), 벽돌 처리, 대규모 대응, 보안 위협 |
| [17. 개발 케이스 스터디](docs/17-case-study.md) | 풀었던 기술 문제, 버린 선택지, 검증 방법 |

</details>
