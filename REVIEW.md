# REVIEW.md — UsageSwitch

이 문서는 코드만 읽어서 알 수 없는 도메인 불변 조건, 과거 장애 패턴(암묵지), 필수 검증 명령을 리뷰 에이전트와 CI에 주입합니다.
규칙을 적용한 리뷰 코멘트는 본문을 `[R-01]` 형식으로 시작합니다.

## 규칙 / Rules

- **R-01** · `US-01` · 공개 저장소이므로 개인 경로, 이메일, 계정·조직 ID, 토큰, 내부 맥락을 절대 커밋하지 않으며 원시 벤더 오류 문구를 저장하지 않는다. · 확인: `swift test`
- **R-02** · `US-02` · 리셋 티켓 사용, 자동 로그아웃, 한도 기반 자동 계정 전환 등 상태를 바꾸는 벤더 동작을 앱이 스스로 수행하지 않는다. · 확인: `swift test`
- **R-03** · `US-03` · 모든 UI 문자열은 en/ko/ja/es/zh-Hans 5개 로케일에 모두 존재해야 하며 git clean -fdx 실행을 금지한다. · 확인: `python3 scripts/check-l10n.py`

## 검사 / Checks

- Build: `swift build`
- Test: `swift test`
- Lint/Check: `python3 scripts/check-l10n.py && plutil -lint Resources/Info.plist`
- Release Gate: `swift build && swift test && python3 scripts/check-l10n.py && plutil -lint Resources/Info.plist`

## 능동 드리프트 및 민감 감시 경로 / Watchlist

- `DW-US-01` (vendor_cli_or_api) · **Claude / Codex / Cursor / Devin / Copilot CLI 및 비공개 할당량 엔드포인트 스키마 드리프트 (VendorDrift)** · 점검 기한 `2026-12-23` — swift run usageswitch-drift 또는 scripts/vendor-drift.sh 실행으로 파서 호환성 확인

## 포스트프로덕션 장애 학습 이력 / Incident History

| ID (일자) | 심각도 | 장애 요약 | 재발 방지 CAPA |
| --- | --- | --- | --- |
| — | — | 등록된 프로덕션 인시던트 이력 없음 | — |

## 리뷰 순서 / Review Order

1. **의도 (Intent)** — 왜 지금 이 변경이 필요한지 PR 요약과 일치하는가?
2. **필요성 (Necessity)** — 문제 해결에 불필요한 기능·과잉 추상화가 섞이지 않았는가?
3. **아키텍처 (Architecture)** — 기존 경계를 무너뜨리는 반창고 패치가 아닌가?
4. **도메인 테스트 (Domain Tests)** — 경계값·실패·롤백 시나리오 검증 명령이 실행되었는가?
5. **인라인 지적 (Inline)** — 구문·사소한 누락은 에이전트끼리 수정·수렴한다.
