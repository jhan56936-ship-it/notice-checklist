# 안내문 정리

학교·아파트·병원 안내문을 찍으면 **날짜, 준비물, 제출 기한**만 뽑아 체크리스트로 만들어 주는 iOS 앱입니다. UIKit으로 만들었고 iOS 17 이상에서 동작합니다.

## 할 수 있는 일

- **들여오기**: 문서 스캔, 사진, PDF, 글 붙여넣기, 다른 앱에서 파일로 열기
- **정리**: 날짜·준비물·제출 기한을 나누고, 날짜와 요일이 안 맞거나 기존 일정과 겹치면 표시
- **캘린더 연동**: iPhone에 추가된 iCloud·Google 등의 일정을 함께 보고, 안내문 날짜를 캘린더에 추가. 캘린더 앱에서 시간을 바꾸면 체크리스트도 바뀜
- **미리 알림 연동**: 준비물과 기한을 미리 알림에 추가하고 완료 표시를 서로 맞춤
- **알림**: 마감 전날 저녁 8시, 당일 아침 8시, 아침 8시 하루 요약
- **AI 비서(OpenRouter)**: "이번 주에 뭐 챙겨야 해?"처럼 물으면 실제 캘린더와 체크리스트를 조회해 답함. 일정 추가와 완료 처리는 매번 확인을 받음
- **Siri·단축어**: 오늘 챙길 일 확인, 일정 묻기

## 실행

### iPhone

Xcode 26에서 `NoticeChecklist.xcodeproj`를 열고 Signing & Capabilities에서 팀을 고른 뒤 실행합니다. 번들 ID가 겹치면 `com.noticechecklist.app`을 바꾸고, `Config/Info.plist`와 `ScheduleMonitor.taskID`의 작업 ID는 서로 같게 유지하세요.

### Xcode 없이 Mac에서

명령줄 도구만 있으면 됩니다. Mac에는 문서 스캔 카메라가 없어 사진·파일·붙여넣기를 씁니다.

```bash
./scripts/build-mac.sh && open "build/안내문 정리.app"
```

서명하지 않은 Mac 빌드는 키체인을 쓸 수 없어, API 키를 앱이 켜져 있는 동안만 기억합니다.

## AI 켜기

1. [openrouter.ai/keys](https://openrouter.ai/keys)에서 키를 만듭니다. 사용량만큼 요금이 나가므로 키에 한도를 정해 두는 편이 안전합니다.
2. 앱의 **설정 → AI로 정리하고 묻기**를 켜고 키를 붙여넣습니다.
3. **모델**에서 원하는 모델을 고릅니다. 기본값은 `~anthropic/claude-sonnet-latest`입니다.

키는 기기의 키체인에만 저장하고 코드나 저장소에는 넣지 않습니다.

## 개인정보

- AI를 끄면 글자 인식과 정리를 모두 기기 안에서 합니다.
- AI를 켜면 안내문 글자, 질문, 답에 필요한 캘린더 일정이 OpenRouter와 선택한 AI 회사로 전송됩니다. 사진은 보내지 않습니다.
- 입력을 수집하는 제공사는 제외하도록 요청합니다(`data_collection: deny`).

## 구조

| 위치 | 내용 |
| --- | --- |
| `Packages/NoticeCore` | 글자 인식, 날짜·준비물 추출, OpenRouter 호출, 알림 계획 |
| `NoticeChecklist/Services` | 캘린더·미리 알림·알림·저장소·키체인 |
| `NoticeChecklist/UI` | UIKit 화면 |
| `NoticeChecklist/Intents` | Siri·단축어 |

주로 쓰는 Apple 기술: `VNDocumentCameraViewController`, `VNRecognizeTextRequest`, `NSDataDetector`, `UICalendarView`, EventKit·EventKitUI, BackgroundTasks, App Intents.

## 테스트

```bash
./scripts/test-core.sh
```

## 알아둘 점

- 백그라운드 확인 시점은 iOS가 정합니다. 정해진 시각에 울려야 하는 알림은 미리 예약해 둡니다.
- 인식과 AI는 틀릴 수 있습니다. 중요한 날짜는 앱의 **원문 보기**로 확인하세요.
