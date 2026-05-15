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
swift run xcstrings --file /absolute/path/to/Localizable.xcstrings delete-stale
swift run xcstrings --file /absolute/path/to/Localizable.xcstrings missing fr
swift run xcstrings --file /absolute/path/to/Localizable.xcstrings missing ko --include-non-translatable
swift run xcstrings --file /absolute/path/to/Localizable.xcstrings usages CONNECT_SERVER_FILL_MOCK_SERVER
swift run xcstrings --file /absolute/path/to/Localizable.xcstrings unused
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
- `set`: 단일 locale 값 업데이트. 키가 없으면 새 entry 생성
- `add`: 새 키 추가. `--translation locale=value`를 반복 전달
- `delete`: 키 삭제
- `delete-stale`: entry-level `extractionState: stale`인 키 삭제. 선택적으로 `--prefix` 사용
- `missing`: 특정 locale이 비어 있거나 없는 키 출력. 기본적으로 `shouldTranslate: false` 항목은 제외
- `usages`: 키가 generated symbol 또는 raw key 문자열로 실제 코드에서 참조되는지 확인
- `unused`: generated symbol usage와 raw key usage가 모두 없는 키 목록 출력

주의:

- `set`, `add`, `delete`, `delete-stale`은 전체 파일을 재정렬하지 않고 대상 entry만 in-place로 갱신한다.
- 독립 프로젝트로 사용할 때는 `--file /absolute/path/to/Localizable.xcstrings` 전달을 권장한다.
- `--file` 없이 실행하면 현재 작업 디렉터리 기준으로 일부 일반적인 위치를 자동 탐색한다.
- 자동 탐색이 실패하면 `--file /abs/path/to/Localizable.xcstrings`를 넘기면 된다.
- 출력 형식:
  - `llm-text` 기본값. 안정적인 field name과 next step 힌트를 포함
  - `json` 기계 처리용
  - `plain` 짧은 터미널 출력용
