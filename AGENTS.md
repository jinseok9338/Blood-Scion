# Blood-Scion 작업 규칙

코드는 정수만 남긴다. 필요가 증명되지 않은 줄은 지우고, 증명은 작성자가 한다. Blood 공식 가이드(`blood guide style`, `naming`, `language`, `effects`)가 먼저고, 이 목록은 거기에 없는 것만 적는다.

## 코드

- `//` 주석 금지. 예외는 `// shortcut: <한계>, <언제 고칠지>` 와 공식 가이드의 튜닝 커널 세 줄(`// Kernel:`, `// Reference:`, `// Test:`). 설명은 이름, 테스트 이름, `///` 문서 주석, PR 본문에 쓴다.
- `///` 는 그 항목이 무엇을 보장하는지만 적는다. 코드를 따라 읽어 주는 문장은 쓰지 않는다.
- 밖에서 온 값(HTTP, 디스크의 JSON, 클라이언트가 보낸 경로·id)은 경계에서 한 번 검증한다(`Changeset.check`, `is_id`, `is_safe_path`).
- id 는 SHA-256 이다(ASVS 11 의 승인 해시). `scion.changeset.v2` 인코딩 태그가 해시 종류까지 뜻한다. 해시를 바꾸면 태그를 올린다(모든 id 가 바뀐다). Blood 의 SHA-256 은 감사 전이라, FIPS 180-2 테스트 벡터 테스트(`model_tests.blood`)가 구현이 바뀌는 것을 잡는다. 로그 레코드의 BLAKE3 는 끊긴 쓰기를 찾는 체크섬일 뿐 id 가 아니다.
- 디스크·네트워크는 `needs` 로 드러낸다. `index.blood` 처럼 판정 로직은 `needs` 없는 순수 함수로 둔다.
- 뜨거운 경로(`put_blob`, `land`, `list_page`)의 할당 수는 `budget_tests.blood` 의 `@budget(max_heap_allocs: ..)` 가 지킨다. 측정값의 약 1.25배로 두고, 의도해서 늘리면 PR 본문에 새 측정값과 이유를 쓰고 예산을 고친다.
- 측정 없는 최적화(캐시, 배치, 풀) 금지. 새 의존성은 PR 본문의 `근거:` 줄 없이 넣지 않는다.
- 모듈 수준 가변 상태 금지.
- Mononoke 는 GPL 이다. 설계 문서만 참고하고 코드는 옮기지 않는다.

## Blood 언어 기능

타입과 effect 로 실패와 의존을 드러내서, 빠뜨린 처리는 컴파일러가 막게 한다.

- 실패는 종류마다 타입 하나다(`pkg/bloodline/failure.blood`, 여는 순간의 실패 `AlreadyOpen`·`Unsupported` 는 증명과 함께 `pkg/bloodline/held/format.blood`): `Invalid` 400, `Missing` 404, `Conflict` 409, `Damaged` 500(저장된 사본이 망가짐), `Broken` 503, `AlreadyOpen` 시작 실패. 새 실패도 이 중 하나거나 새 타입이다. 문자열로 실패 종류를 가르지 않는다(`why == "..."` 금지).
- `fails { .. }` 에는 그 함수가 실제로 낼 수 있는 것만 적는다. 읽기 함수가 `Conflict` 를 적지 않듯, 시그니처가 곧 실패 문서다.
- 실패 타입은 `struct` + `kind: X.Kind` enum 이다. Blood 0.0.26 의 `catch` 는 enum 값을 통째로 받지 못하지만 struct 는 `X { kind, paths } => ..` 로 받아 다시 만들 수 있다.
- `catch` 는 타입을 이름으로 받고, 나머지는 `_ => ?` 로 넘긴다. 실패를 삼키는 `_ => 기본값` 은 테스트 밖에서 쓰지 않는다.
- HTTP 경계(`Api.Live`)에서 실패마다 응답을 한 번 만든다. 연산의 `fails` 를 `http.Answered` 로 좁혀 두어, 변환을 빠뜨리면 컴파일이 안 된다.
- `IoError` 는 디스크·네트워크 오류일 때만 쓴다. "없음"·"망가짐"·"엔트로피 없음" 같은 경우를 `IoError { path: "설명 문장" }` 으로 만들지 않는다. 받은 실패 타입(`std.os.Errno` 등)을 그대로 넘기거나 새 타입을 만든다.
- `?? ()`·`let _ = try` 로 실패를 버리는 것은 `defer`·`errdefer` 정리에서만 한다. 실패를 값으로 바꾸는 `?? <값>`·`try <식>` 은 왼쪽이 실패할 수 없을 때(컴파일러가 아는 그 이름의 함수가 모두 `fails` 없음)나 `scripts/defaults.txt` 에 그 자리와 이유가 적혀 있을 때만 쓴다. 일어날 수 없는 실패는 `ensures` 로 그렇다고 적는다(`serve.blood` `set_fixed`, `pack.blood` `finish`).
- 디스크·네트워크·시계·환경은 `needs` 로 드러낸다. 판정 로직(`index.blood`)은 `needs` 없는 순수 함수로 둔다. 구현이 하나면 service 를 새로 만들지 않는다.
- 테스트는 `provide` 로 갈아 끼운다: `std.sys.MemFs`, 전원 차단은 `std.sim.SimDisk` + `std.sys.SimFs`, HTTP 는 `http.Call.Loopback`.
- 여닫는 자원은 `linear`(`Repo`), 정리는 `defer`·`errdefer`.
- 순서가 중요한 일은 증명 값을 받게 한다. 저장소 디렉터리의 파일을 지우거나 바꾸는 일(`spool/`·`uploads/` 비우기, 잘린 꼬리 자르기, pack 교체)은 `bloodline.held.Writable` 을 받는 함수만 한다. `Writable` 은 자기 패키지 `bloodline.held`(`pkg/bloodline/held/`) 밖에서 만들 수 없고, 락을 잡고(`Locked.take`) 포맷을 확인해야(`check_format`) 나온다. 그래서 락보다 먼저 정리하는 코드는 컴파일되지 않는다(#119). Blood 는 struct 를 파일이 아니라 패키지와 namespace 단위로 봉인한다(blood #8547). 같은 패키지의 다른 파일은 `fn bloodline.held.forge` 로 증명을 만들 수 있으므로, 증명 타입은 따로 패키지에 두고 그 패키지에는 파일을 더하지 않는다. 증명이 쓰는 `AlreadyOpen`·`Unsupported`·포맷 함수도 같은 패키지(`format.blood`, namespace `bloodline`)에 있다. CI 의 `scripts/check-proofs.sh` 는 다른 패키지에서 위조한 세 형태를 `blood check` 가 거부하는지, 다른 파일이 `bloodline.held` 에 선언하지 않는지, 그 패키지에 새 파일이 없는지 본다. `scripts/check-callers.sh` 는 호출 자리를 grep 이 아니라 컴파일러로 찾는다(`blood show <fn> --callers`, service 연산은 `blood rewrite` 의 `.Replace` 미리보기): `Fs.remove_tree`·`Fs.rename`·`Fs.truncate` 는 `held/`·`hosts/`(와 클라이언트 작업 사본의 `apps/bl/`) 밖에서, 증명을 만드는 함수는 규칙 표에 적힌 파일 밖에서 부르면 실패한다. 띄어쓰기·줄바꿈·함수 값으로 숨긴 호출(`scripts/fixtures/callers/`)이 잡히는지도 매번 본다. 부를 수 있는 파일을 늘릴 때는 규칙 표를 고치고 PR 본문에 이유를 쓴다. 저장 순서 증명(`bloodline.saved`, `pkg/bloodline/saved/`)과 착지 계획 증명(`bloodline.order`, `pkg/bloodline/order/`), 인증 증명(`bloodline.permit`, `pkg/bloodline/permit/`: 게이트가 허락한 요청만 가진다), 읽기 증명(`bloodline.durable.Synced`, `pkg/bloodline/durable/`: 읽기는 디스크에 있는 로그까지만 본다)도 같은 이유로 각자 패키지에 있고, `scripts/check-proofs.sh` 가 같은 세 가지를 본다. `bloodline.permit` 을 만드는 함수(`operator`, `any`, `grant`)는 인증 층(`server/auth.blood`, `server/permit.blood`)만, `bloodline.order.planned` 는 착지 계획(`land.blood`)만 부르는지는 `check-callers.sh` 가 본다. 증명 패키지는 `bloodline` 에 의존하지 않는다: `Planned<T>` 처럼 내용은 타입 인자로 받거나, `durable.Shown` 처럼 그 패키지에 둔다. `Writable`·`Hosting` 은 복사되는 값이라 "락을 잡은 적이 있다"를 증명할 뿐, 지금 잡고 있다는 증명은 아니다(Blood 0.0.26 에서 락을 빌린 `view` 는 여러 스레드가 부르는 layer 에 둘 수 없다). 그래서 복사하는 `Writable.again` 과 `RootLock.hosting` 을 부르는 파일도 `check-callers.sh` 가 정해 둔다.
- 상태가 둘 이상이면 `bool` 여럿 대신 enum 으로 가능한 상태만 만든다.
- 버그일 때만 깨지는 내부 조건은 `requires`·`ensures` 로 적는다. 깨지면 서버가 멈추므로 요청 검증에는 쓰지 않는다.
- 요청에서 온 값(경로·쿼리·헤더·본문, git 요청 줄)은 어떤 `requires` 에 닿기 전에 검증한다. 검증하는 호출(`RepoName.of`, `is_part`, `is_id`)은 그 `requires` 가 붙은 함수를 부르는 같은 함수나 그 호출자에 둔다.
- `fails` 는 트랩을 적지 않는다. `requires`·`ensures` 위반, 범위 밖 인덱스, 정수 오버플로, UTF-8 중간 자르기는 실패가 아니라 프로세스 종료(exit 101)다: 요청 하나가 서버 전체와 그 서버의 모든 저장소를 멈춘다.
- 그래서 경계마다 seed 시험이 트랩이 없는지 본다. HTTP 는 `pkg/bloodline/server/boundary_tests.blood` 가 서버가 답하는 모든 경로에 망가뜨린 경로 조각·쿼리·JSON 본문·`Authorization` 을 보내고, 답이 오는지(500 도 아닌지) 본다. `bl import` 가 읽는 git 커밋·트리는 `apps/bl/import_fuzz_tests.blood`, git 프로토콜 요청은 `pkg/bloodline/wire/` 의 시험이 본다. `@derive(http.Api)` 경로는 저절로 표에 들어간다. 새 JSON 본문 타입은 `bodies()` 에, 손으로 `b.add` 한 경로는 `hand_routes()` 에 더한다. 빠뜨리면 같은 파일의 시험이 실패한다: 표의 경로가 라우터의 경로 하나씩에 맞고 수가 같아야 하고, 본문 타입마다 틀이 있어야 한다.
- 믿어도 되는 것은 시그니처다: `needs`(무엇을 쓰는지), `fails`(어떻게 실패하는지), `requires`(입력의 전제), `ensures`(돌려준 값의 보장). 앞의 둘은 컴파일러가, 계약은 호출할 때마다 런타임이 지킨다. 주석은 금지라 믿을 대상이 아니다. 함수가 무엇을 보장하는지 적고 싶으면 주석 대신 계약으로 쓴다.
- 계약은 정적 증명이 아니다. 깨질 수 있는 코드도 컴파일되고, 깨지는 순간 잡힌다(`fail` 로 끝나면 `ensures` 는 검사하지 않는다). 그래서 계약이 붙은 함수는 테스트, 특히 무작위 시험이 많이 불러야 의미가 있다.
- 계약은 일반 함수와 `T.f` 메서드에만 붙고 service·layer 연산에는 못 붙는다. 그래서 layer 는 얇게 둔다: 일은 계약이 붙는 함수(`Repo`, `Index`)가 하고, layer 연산(`bloodline.server.Live`)은 실패를 응답으로 바꾸기만 한다. 그 변환은 `fails` 가 컴파일 시점에, 경계 전체는 API 테스트가 지킨다.
- 여러 단계에 걸친 불변식은 `pkg/verify` 모델로 지킨다. land·commit·재시작의 명세는 `core_model_tests.blood` 의 `CoreModel` 이다: 인덱스는 `conform` 으로 모든 상태와 간선을, 디스크의 `Repo` 는 모든 상태에 이르는 경로와 긴 무작위 실행을 모델과 맞춰 본다(`core_repo_tests.blood`). land 규칙을 바꾸는 PR 은 모델을 먼저 고친다.

### Entry values in ensures (until Blood has old())

- Blood 0.0.26 의 `ensures` 에는 `old(e)` 가 없다(Blood 에 기능 요청 예정, 올리면 링크를 단다). 그래서 "뒤로 가지 않는다"·"정확히 n 만큼 는다" 는 들어올 때의 값을 인자 `start` 로 받는 `priv` 일꾼 `<이름>_from` 에 적는다. `requires start == <필드>` 가 그 값이 들어올 때의 값임을, `ensures` 가 나갈 때의 값을 지킨다. 공개 함수는 시그니처를 그대로 두고 값을 읽어 일꾼을 부르기만 한다.

  ```blood
  pub fn Log.append(mut l: Log, n: u64) { let start = l.end; l.append_from(n, start) }
  priv fn Log.append_from(mut l: Log, n: u64, start: u64) requires start == l.end ensures { _ => l.end == start + n } { l.end = l.end + n }
  ```

- 새 단조 갱신(끝·위치·개수가 늘기만 하는 필드)은 이 모양으로 쓴다. 이미 `priv` 인 함수는 일꾼 없이 `start` 인자와 `ensures` 만 더한다. 일꾼의 몸통에서 갱신을 바꾼 변이(`+= 0`, `push` 지우기)가 그 계약으로 잡히는 것을 PR 본문에 보인다.
- 지금 있는 것(`feat/entry-value-contracts`): `repo.blood` `append_from`(로그 끝·레코드 수), `index.blood` `Index.apply_from`(main 위치), `derived.blood` `Derived.push_root_from`(루트 수), `pack.blood` `Repo.note_written`(pack 끝), `unsynced.blood` `note_packed`(이름 붙은 pack 끝). Blood 가 `old()` 를 내면 일꾼을 공개 함수로 다시 합치고 `start` 를 `old(..)` 로 바꾼다.

## 파일과 폴더

- `.blood` 파일 하나는 300줄 이하(`scripts/check-size.sh`, CI 가 검사). 넘기 전에 코드가 이미 나뉘는 자리에서 자른다. 예: 판정(`land.blood`)과 인덱스 유지(`index.blood`). `priv` 메서드(`priv fn T.f`)는 파일 밖에서 못 부르므로, 그것을 쓰는 함수와 같이 옮긴다. `priv fn f` 같은 함수는 다르다: 같은 package·namespace 의 다른 파일에서도 이름만으로 불린다(Blood 0.0.26 `blood guide` language). 그래서 `priv` 함수는 파일 밖에 숨지 않는다. 파일 밖에서 부르면 안 되는 것은 `scripts/check-callers.sh` 에 적는다.
- 같은 접두어 파일이 셋 이상이면 `x/` 폴더로 묶는다(공식 가이드). `x.blood` 와 `x_tests.blood` 는 둘로 센다.
- workspace 다(`workspace.blood`). `pkg/bloodline` 은 서버와 클라이언트가 같이 쓰는 코어(모델·실패·인덱스·land·저장소·`Api` 정의), `pkg/bloodline/server`(`bloodline.server`) 는 서버 라이브러리(`Live` layer·`serve`·`/llms.txt`·버전), `apps/bloodline-server` 는 서버 실행 파일(`main` 만), `apps/bl` 은 CLI(`bl serve` 로 서버도 띄운다). 권한(`caps`)이 다른 실행 파일은 앱을 따로 둔다.
- 앱 package 는 다른 package 의 `deps` 에 넣을 수 없다(앱의 `main` 만 `std.sys.Host` 를 줄 수 있다). 두 앱이 같이 쓸 코드는 `pkg/` 라이브러리로 둔다.
- 앱 폴더와 package 이름은 kebab-case, namespace 는 snake_case(`bloodline-server` → `bloodline_server`). 다른 package 의 이름은 `bloodline.Repo` 처럼 전체 경로로 쓴다.
- 의존 package 의 `Dep` 에는 그 package 가 쓰는 권한을 모두 적는다. 하위 의존의 `Grant` 는 `workspace.blood` 에 둔다.

## 테스트

- 실제 동작(저장된 내용, main 위치, 거절 사유)을 assert 한다. 빈 테스트·건너뛰는 테스트 금지.
- 테스트 이름은 동작과 기대 결과를 적은 문장이다.
- 반복되는 테스트는 표(배열 + `for`)로 만든다.
- 디스크는 `std.sys.MemFs`, 전원 차단은 `std.sim.SimDisk` + `std.sys.SimFs` 로 시험한다.
- 저장소는 `BlobStore.Mem`·`LogStore.Mem` 으로, S3·Postgres layer 는 실제 서버(`scripts/test-services.sh`)로 시험한다.
- 무작위 시험은 `test "..." (seed: u64, mut t: std.Tape)` 로 쓴다. CI 는 8개 seed, 로컬에서 깊게 볼 때는 `blood test -k '<이름>' --seeds 500`. 실패하면 나오는 `--replay` 토큰으로 그대로 재현한다.

## 문서

- 저장소에 새 문서를 만들지 않는다. 이 파일과 README, 그리고 GitHub 가 정한 자리의 보안 신고 안내(`SECURITY.md`)만 둔다.
- 계획·할 일·설계 논의는 GitHub issue 에 쓴다.
- 사용자·LLM 용 설명은 서버의 `GET /llms.txt` 하나다. 개념은 `pkg/bloodline/server/llms.blood` 에 손으로 쓰고, 엔드포인트 목록은 `Api` 의 `///` 와 경로에서 만들어진다. 개념이 바뀌는 PR 은 이 파일도 고친다.

## 버전

- main 에 push 될 때마다 CI 가 커밋 접두어로 다음 버전을 정해 `vX.Y.Z` 태그와 GitHub Release(리눅스 바이너리)를 만든다(`scripts/next-version.sh`).
- `feat` → minor, `fix` → patch, `!` 또는 `BREAKING CHANGE:` → major(1.0 전에는 minor). 그 밖의 접두어만 있으면 릴리스하지 않는다.
- `pkg/bloodline/server/version.blood` 는 `0.0.0-dev` 로 둔다. 릴리스 빌드만 덮어쓴다.

## 커밋 전

```sh
blood check
./scripts/test-services.sh
blood test
./scripts/check-contracts.sh
./scripts/check-comments.sh
./scripts/check-size.sh
```

다섯 다 통과해야 한다. CI 는 여기에 `./scripts/check-resources.sh` 를 더 돌린다: 정해진 이력 1,000 커밋을 `scn` 으로 land 하고, pack·log·파생 트리(`derived.pack`·`derived.roots`) 크기(2%), 그동안 서버 최대 메모리(`peak_kb`, 20%), 재시작한 서버가 빈 저장소보다 더 쓰는 메모리(`index_kb`, 15%)가 `scripts/resources.txt` 보다 그 이상 늘면 실패한다. 메모리는 리눅스(`/proc`)에서만 잰다. 메모리 값은 기계마다 다르다(같은 커밋이 x86 에뮬레이션 컨테이너에서 34% 더 높게 나왔다). 그래서 기준은 CI 러너가 찍은 값으로 쓴다. 늘어나는 것이 의도한 변경이면 PR 본문에 이유를 쓰고, 그 PR 의 CI 로그에 찍힌 값으로 `scripts/resources.txt` 를 고친다. 줄었으면 같은 방법으로 기준을 낮춘다. `./scripts/check-perf.sh` 는 release 서버의 뜨거운 경로(사용자 10,000명에서 운영자·사용자 토큰의 디렉터리 읽기, 4 KiB·256 KiB 업로드, land, `/head`, 포인터 이동)의 p50·p90 을 `scripts/perf.py` 로 재고, `scripts/perf-baselines.txt`(CI 러너에서 잰 값)보다 margin% + floor ms 넘게 느린 것이 새 서버로 한 번 더 재도 느리면 실패한다. 업로드는 세 번 재서 가장 빠른 것을 본다. 업로드 p90 은 디스크 sync 의 꼬리라서, 업로드 앞뒤에 잰 러너의 4 KiB fsync p99 가 모든 실행에서 `disk` 보다 느리면 보지 않는다(#441). 기준을 바꾸는 PR 은 본문에 `perf: <metric> <old> -> <new>, <reason>` 줄을 쓴다(`scripts/check-perf-baselines.sh`). `./scripts/check-restore.sh` 도 돌린다: 서버가 land 하는 동안 README 의 백업 순서(`format`, `log`, `blobs.pack`)로 저장소를 복사해 두 번째 서버로 띄우고, 같은 main 과 파일이 나오지 않으면 실패한다. 반대 순서로 복사한 것을 잡아내지 못해도 실패한다. `check-contracts.sh` 는 `blood lint` 를 돌리고 advice(`unused_fails` 등)도 실패로 친 뒤, 위 규칙 중 글로 잡히는 것(`?? ()`, 버려진 `try`, 값으로 삼키는 `catch { _ => .. }`, `IoError.path` 의 문장, 토큰 이름 비교, `scripts/defaults.txt` 에 없는 `?? <값>`·`try <식>`)을 막는다. `??` 로 시작하는 줄과 `catch {` 다음 줄은 앞 줄에 붙여 읽고, 예외는 `defer`·`errdefer` 문 안뿐이다. 빠져나갔던 예(`scripts/fixtures/contracts/`)가 모두 잡히는지도 매번 본다. 글로 못 잡는 것은 리뷰와 테스트가 지킨다. `test-services.sh` 는 `blood test` 의 저장소 시험이 쓰는 SeaweedFS(`127.0.0.1:19000`)와 PostgreSQL(`127.0.0.1:15432`)을 Docker 로 띄운다. `blood test` 는 테스트가 닿지 않는 코드(예: `main`)를 건너뛸 수 있어서 `blood check` 가 따로 필요하다.

## PR

- 검증은 계약(`requires`·`ensures`)과 그것을 부르는 테스트가 맡는다. 계약에 쓰는 판정 함수(`is_page`, `stacked`, `Id.spells`)는 거짓인 경우도 테스트한다(`contract_tests.blood`): 판정이 약해지면 계약이 아무것도 막지 못한다.
- 계약은 줄지 않는다. CI 의 `ratchet` 작업(`scripts/check-ratchet.sh`)이 테스트 밖 함수의 `requires`·`ensures` 를 컴파일러(`blood show --sig`)에서 읽어 최상위 `&&` 절로 나누고(`true` 는 0), 절 수와 함께 두 커밋에 다 있는 함수가 잃은 절을 base 커밋과 비교한다. 주석의 낱말은 세지 않는다. `linear`, 그리고 `verify.`·`@budget`·`std.perf.heap_*` 는 주석 줄을 빼고 센다. 줄거나 잃으면 실패한다. 스크립트는 매번 `scripts/fixtures/ratchet/weaken.sh` 로 HEAD 사본의 계약 셋을 약하게 만들어 잡히는지도 본다. 줄이는 것이 맞으면 PR 본문에 `contract-ratchet: <이유>` 줄을 쓴다.
- `pkg/verify` 모델은 탐색한 상태 수와 간선 수를 정확히 단언한다(`space.states_len() == N && space.generated_edges() == M`). 하한(`> N`)은 가지를 하나 잃은 모델도 통과시키므로 쓰지 않는다. 모델을 바꿔 수가 달라지면 새 값을 재서 고치고, PR 본문에 `model-states: <이전> -> <새 값>, <이유>` 줄을 쓴다. CI 의 `scripts/check-model-counts.sh` 가 하한을 막고, 수가 바뀌었는데 그 줄이 없으면 실패한다.
- 한 PR 은 추가 400줄 이하. 넘으면 stacked PR 로 나눈다.
- PR 본문은 `.github/pull_request_template.md` 의 네 절(Order, State/concurrency, Invariants, Resources)을 모두 채운다. 해당 없으면 `n/a: <이유>` 를 쓴다. CI 의 `pr-body` 작업이 검사한다(`docs:` PR 은 빼고).
- PR 제목은 `feat:`·`fix:`·`ci:`·`docs:`·`chore:`·`refactor:`·`test:`·`perf:` 로 시작한다(CI 가 검사). squash merge 하면 제목이 그대로 버전을 정한다.
