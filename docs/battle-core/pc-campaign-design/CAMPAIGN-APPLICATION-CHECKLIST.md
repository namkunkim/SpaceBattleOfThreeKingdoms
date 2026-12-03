# 캠페인 적용 통합 체크리스트

2026-11-21 기준. 캠페인 적용의 현재 상태와 남은 작업은 이 문서에서만 조회·갱신한다. 기존 캠페인 적용 체크리스트와 이관서는 검증 근거로 보관한다.

- [ ] **P05·P06·P07 확장.** 일반 선체·진형과 추가 작전 규칙을 검증하고 후속 작전 승계 및 A05 리플레이·A06 저장/복원 종합 검증을 마친다. 제한 FX-G 리플레이의 결산 데이터 누락도 확인한다.
  - **P06 A05/A06 공개 경로 종합 인수.** 제한 FX-G의 내부 영수증 재생과 Windows 릴리스의 열린 도약로 호위 단계 593틱 복원은 기존 검증을 재사용한다. 3D 정지 복원 수정은 F: 최종 후보에서 8/8·종료 0 및 독립 검토를 통과했다. 공개 불러오기로 593틱과 상태 지문을 2.012초 동안 유지하고, 계속 버튼 신호 후 첫 진행이 594틱임을 확인했다. 원본과 격리 저장은 그대로다. 한 파일 수정은 [main 3f913ee0](https://github.com/namkunkim/SpaceBattleOfThreeKingdoms/commit/3f913ee0245e2df74103d8b3901fb1b8e1c476ff)에 반영했다. 수정된 Windows 릴리스의 패키지 지문과 공개 메뉴의 593틱 정지·계속 경계 인수가 남았다. 추가 작전은 승인 시 그 작전의 공개 호스트·리플레이와 저장 전후 상태·후속 명령만 인수한다. [정지 복원 검증 결과](F:/WorkSpace/Campaign-Orchestration/A06-OpenJump-pause-d8c9b76b-20261122/RESULTS.md)
  - **적벽 방어전 별도 작전.** 상급 직접 플레이와 아스트라 독립 영상 검토의 인수 근거는 [10회 플레이 결과](../red-cliffs-defense/TEN-ROUND-PLAYTEST.md)에 기록한다. 표준 난이도는 현재 제품 메뉴에서 선택할 수 없어 시나리오의 표준 난이도 검증이 남아 있다. 후속 행성 점령과 2D·3D 내장 녹화 검증은 [행성 점령 플레이테스트](../red-cliffs-defense/PLANET-OCCUPATION-PLAYTEST.md)에 기록한다. 요새·소형 중계 기지의 재배치 및 접근 검증은 [시설 재배치 검증](../red-cliffs-defense/SCENARIO.md#시설-재배치-검증)에 기록한다. 공통 LIFE 점령·함대 보급 확장과 전용 모델 연결의 다음 시나리오 검토는 [이관서](../red-cliffs-defense/FACILITY-PLANET-LOGISTICS-HANDOFF.md)를 참조한다. 대상별 컨트롤 메뉴는 [메뉴 트리와 검증](../red-cliffs-defense/CONTROL-MENU-TREE.md)에 기록했다. Windows의 2D·3D 렌더링 입력 검사 122건을 통과했다. 비격자 전투를 동기화한 뒤 통행 제한 면적 59.99%, 2D·3D 지도 경로 226건, 메뉴 122건, 작전·행성·위성 규칙 83건, 전체 방어전 경로 142건을 확인했다. 상급 방어는 600초 유지로 승리했고, 별도 위군 경로는 SYS 05 점령으로 결산했다. [비격자 규칙 검토](../RED-CLIFFS-NON-GRID-POLICY-REVIEW.md) · [동기화 후 실행 근거](../red-cliffs-defense/evidence/non-grid-sync/rcpub-product-final.log)
  - **적벽대전 3D 캠페인 지도 병참.** 연속 좌표 전장에서 시설·행성 점령과 함대 보급을 연결했다. Windows Godot 실기 내장 녹화에서 요새 물자 지급과 재고 차감, 2D·3D 표시를 Astra가 재심했다. [적용과 검증 결과](../red-cliffs-defense/CAMPAIGN-LOGISTICS-RESULT.md)
- [ ] **P09 실제 장치 청취.** Windows 공개 적벽 v1을 지정 출력 장치에서 실행해 종료 직전 배경음과 종료 후 3초를 확인하고 기록한다.
- [ ] **P08·P09·O07 종합 인수.** Windows 1600×900 대표 플레이·성능을 종합 판정하고, 설정·지도 효과음과 배경음악의 전경 종료 및 전체 TRACE를 검증한다. 운영 전환과 외부 지급을 인수한다. 독립 Windows 호스트 두 대 전환과 실기기 전원 차단 시험은 이번 마감 범위에서 제외한다.

범위와 판정 근거는 [원격 main 기준 문서](https://github.com/namkunkim/SpaceBattleOfThreeKingdoms/blob/c5af94ba400e145d11bfabb394212f8b19049a4d/docs/battle-core/pc-campaign-design/SESSION-REQUIREMENTS-CHECKLIST-20261031.md)를 참조한다.

제품 반영과 검증 근거는 [〈적벽 · 열린 도약로〉 반영 커밋](https://github.com/namkunkim/SpaceBattleOfThreeKingdoms/commit/48c6383a66c8591a38ffaf75d6ccb072caba809c)과 [통합 검증 결과](F:/WorkSpace/Campaign-Orchestration/OpenJump-main-9551e385-20261121/RESULT.md)에 기록했다.
