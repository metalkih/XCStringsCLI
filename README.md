# XCStrings CLI

`Localizable.xcstrings`를 직접 편집하기 위한 Swift CLI다.

기본 출력은 LLM 후속 작업에 적합한 구조화 텍스트다. 필요하면 `--format json` 또는 `--format plain`을 사용할 수 있다.

패키지 루트에서 직접 실행:

```bash
swift run xcstrings --file /absolute/path/to/Localizable.xcstrings list
swift run xcstrings --file /absolute/path/to/Localizable.xcstrings list --state translated --locale ko
swift run xcstrings --file /absolute/path/to/Localizable.xcstrings list --extraction-state stale
swift run xcstrings --file /absolute/path/to/Localizable.xcstrings --format json get Camera_Front
swift run xcstrings --file /absolute/path/to/Localizable.xcstrings get Camera_Front
swift run xcstrings --file /absolute/path/to/Localizable.xcstrings set Camera_Front ko 전면
swift run xcstrings --file /absolute/path/to/Localizable.xcstrings add Common_Hello \
  --translation en=Hello \
  --translation ko=안녕하세요 \
  --translation ja=こんにちは \
  --comment "Greeting"
swift run xcstrings --file /absolute/path/to/Localizable.xcstrings rename Old_Key New_Key --dry-run
swift run xcstrings --file /absolute/path/to/Localizable.xcstrings sort --dry-run
swift run xcstrings --file /absolute/path/to/Localizable.xcstrings delete-stale
swift run xcstrings --file /absolute/path/to/Localizable.xcstrings promote-manual --dry-run
swift run xcstrings --file /absolute/path/to/Localizable.xcstrings promote-manual Camera_Front
swift run xcstrings --file /absolute/path/to/Localizable.xcstrings promote-manual --prefix Camera_ --include-stale
swift run xcstrings --file /absolute/path/to/Localizable.xcstrings missing fr
swift run xcstrings --file /absolute/path/to/Localizable.xcstrings missing ko --include-non-translatable
swift run xcstrings --file /absolute/path/to/Localizable.xcstrings usages CONNECT_SERVER_FILL_MOCK_SERVER
swift run xcstrings --file /absolute/path/to/Localizable.xcstrings unused
swift run xcstrings --file /absolute/path/to/Localizable.xcstrings unused --extraction-state manual --source-root /repo --build-root /DerivedData/App
swift run xcstrings --file /absolute/path/to/Localizable.xcstrings delete-unused --source-root /repo --build-root /DerivedData/App --dry-run
swift run xcstrings --file /absolute/path/to/Localizable.xcstrings delete-unused --extraction-state all --source-root /repo --dry-run
```

다른 프로젝트 루트에서 패키지 경로를 지정해 실행:

```bash
swift run --package-path ../XCStringsCLI xcstrings --file /absolute/path/to/Localizable.xcstrings list --prefix Camera_
```

도움말:

```bash
swift run xcstrings --help
swift run xcstrings get --help
```

지원 명령:

- `list`: 키 목록 출력. `--locale`를 주면 `key<TAB>value`, `--state`로 locale별 `stringUnit.state`, `--extraction-state`로 entry-level `extractionState` 필터 가능
- `locales`: catalog에 존재하는 locale 목록 출력
- `get`: 특정 키 조회. `--locale` 없으면 모든 locale 출력
- `set`: 단일 locale 값 업데이트. 키가 없으면 새 entry 생성(기존 키가 정렬되어 있으면 Xcode 기준 알파벳 위치에 삽입)
- `add`: 새 키 추가. `--translation locale=value`를 반복 전달(기존 키가 정렬되어 있으면 Xcode 기준 알파벳 위치에 삽입)
- `rename`: 기존 키 이름 변경(`rename OLD_KEY NEW_KEY`). entry 내부 포맷/필드를 보존하며, 기존 키가 정렬되어 있으면 알파벳 위치로 재배치(`--dry-run` 지원)
- `sort`: 최상위 `strings` 키를 Xcode와 동일한 리터럴 알파벳 순서로 정렬하면서 각 entry 본문 포맷은 그대로 유지(`--dry-run` 지원)
- `delete`: 키 삭제
- `delete-stale`: entry-level `extractionState: stale`인 키 삭제. 선택적으로 `--prefix` 사용
- `delete-unused`: 미사용 키 삭제. 기본 대상은 `--extraction-state manual`로 제한해 자동 추출 보간 키(`"%@ %@"`) 오삭제를 방지하며, `--extraction-state all`, `--prefix`, `--source-root`, `--build-root`, `--dry-run` 지원
- `promote-manual`: `extractionState`가 없거나(`automatic`), `extracted_with_value` / `migrated`인 키를 in-place로 `"extractionState": "manual"`로 전환하고 `"generatesSymbol": false`가 있으면 제거. 단일 키, `--prefix`, 전체 대상 지원. `--include-stale`로 `stale` 포함, `"%@ %@"`/`"0"` 등 Swift 심볼 생성 불가 키는 기본 스킵 및 리포트(`--include-non-symbol`로 강제 포함), `--dry-run`으로 전환 대상과 예상 심볼명 미리보기 지원
- `missing`: 특정 locale이 비어 있거나 없는 키 출력. 기본적으로 `shouldTranslate: false` 항목은 제외
- `usages`: 키가 generated symbol(`static var` 및 포맷 문자열용 `static func`) 또는 raw key 문자열로 실제 코드에서 참조되는지 확인. `--build-root`의 `GeneratedStringSymbols_<Table>.swift`에서 실제 생성 심볼을 우선 매핑
- `unused`: generated symbol usage와 raw key usage가 모두 없는 키 목록 출력. `--prefix`, `--extraction-state`, `--source-root`, `--build-root` 지원

주의:

- `set`, `add`, `rename`, `delete`, `delete-stale`, `delete-unused`, `promote-manual`은 전체 파일을 재정렬하지 않고 대상 entry만 in-place로 갱신한다. 기존 키들이 이미 정렬되어 있는 경우 `add`/`set`(새 키 생성)/`rename`은 Xcode와 동일한 리터럴 알파벳 위치에 삽입한다.
- 독립 프로젝트로 사용할 때는 `--file /absolute/path/to/Localizable.xcstrings` 전달을 권장한다.
- `--file` 없이 실행하면 현재 작업 디렉터리 기준으로 일부 일반적인 위치를 자동 탐색한다.
- 자동 탐색이 실패하면 `--file /abs/path/to/Localizable.xcstrings`를 넘기면 된다.
- 출력 형식:
  - `llm-text` 기본값. 안정적인 field name과 next step 힌트를 포함
  - `json` 기계 처리용
  - `plain` 짧은 터미널 출력용
