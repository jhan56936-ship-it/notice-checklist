#!/bin/zsh
# 핵심 로직 테스트. Xcode 없이 명령줄 도구만 있어도 돌아간다.
set -euo pipefail
cd "${0:A:h}/../Packages/NoticeCore"
flags=()
if [[ "$(xcode-select -p)" == *CommandLineTools* ]]; then
  # 명령줄 도구의 Testing.framework는 기본 검색 경로에 없다.
  dir="$(xcode-select -p)/Library/Developer"
  flags=(-Xswiftc -F -Xswiftc "$dir/Frameworks" -Xlinker -F -Xlinker "$dir/Frameworks"
         -Xlinker -rpath -Xlinker "$dir/Frameworks" -Xlinker -rpath -Xlinker "$dir/usr/lib")
fi
swift test --scratch-path "${TMPDIR:-/tmp}/notice-core-build" "${flags[@]}" "$@"
