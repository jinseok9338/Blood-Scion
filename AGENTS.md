# Blood-Scion 작업 규칙

코드는 정수만 남긴다. 필요가 증명되지 않은 줄은 지우고, 증명은 작성자가 한다. Blood 공식 가이드(`blood guide style`, `naming`, `language`, `effects`)가 먼저고, 이 목록은 거기에 없는 것만 적는다.

## 코드

- `//` 주석 금지. 예외는 `// shortcut: <한계>, <언제 고칠지>` 와 공식 가이드의 튜닝 커널 세 줄(`// Kernel:`, `// Reference:`, `// Test:`). 설명은 이름, 테스트 이름, `///` 문서 주석, PR 본문에 쓴다.
- `///` 는 그 항목이 무엇을 보장하는지만 적는다. 코드를 따라 읽어 주는 문장은 쓰지 않는다.
- 밖에서 온 값(HTTP, 디스크의 JSON, 클라이언트가 보낸 경로·id)은 경계에서 한 번 검증한다(`Changeset.check`, `is_id`, `is_safe_path`).
- 디스크·네트워크는 `needs` 로 드러낸다. `index.blood` 처럼 판정 로직은 `needs` 없는 순수 함수로 둔다.
- 측정 없는 최적화(캐시, 배치, 풀) 금지. 새 의존성은 PR 본문의 `근거:` 줄 없이 넣지 않는다.
- 모듈 수준 가변 상태 금지.
- Mononoke 는 GPL 이다. 설계 문서만 참고하고 코드는 옮기지 않는다.

## 테스트

- 실제 동작(저장된 내용, main 위치, 거절 사유)을 assert 한다. 빈 테스트·건너뛰는 테스트 금지.
- 테스트 이름은 동작과 기대 결과를 적은 문장이다.
- 반복되는 테스트는 표(배열 + `for`)로 만든다.
- 디스크는 `std.sys.MemFs`, 전원 차단은 `std.sim.SimDisk` + `std.sys.SimFs` 로 시험한다.

## 문서

- 저장소에 새 문서를 만들지 않는다. 이 파일과 README 만 둔다.
- 계획·할 일·설계 논의는 GitHub issue 에 쓴다.

## 커밋 전

```sh
blood test
blood lint
./scripts/check-comments.sh
```

셋 다 통과해야 한다. `blood-lint.json` 의 `unwired_export` 허용은 서버 `main` 이 생기면 지운다.

## PR

- 한 PR 은 추가 400줄 이하. 넘으면 stacked PR 로 나눈다.
