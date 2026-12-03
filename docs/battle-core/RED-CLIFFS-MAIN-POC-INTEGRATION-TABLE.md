# 적벽대전 3D 포팅 체크리스트

아래 표는 적벽대전 3D의 기존 포팅 적용과 검증 기록이다. 세부 구현 기록과 항목별 캡처는 [포팅 체크리스트](RED-CLIFFS-3D-MAP-PORTING-CHECKLIST.md)에 있다.

[비격자 정책 검토](RED-CLIFFS-NON-GRID-POLICY-REVIEW.md)에 후속 워크트리의 구현 및 검증 결과를 기록했다. 후속 구현은 공격 24·탐지 48/72와 연속 정박 반경 12를 두 시점에 적용한다. 아래 완료 표시는 당시의 포팅 검증에 해당한다.

| 상태 | 요청 | 최종 반영 내용 | 확인 근거 |
| --- | --- | --- | --- |
| [x] | 홈에서 **적벽대전 3D**로 진입 | 새 메뉴로 성계 전투에 진입하며 기존 적벽대전 시작은 유지한다. | Godot 진입·재진입 검증 |
| [x] | **2D 함대 교전 · 1대1** 메뉴와 화면 제거 | 포팅 브랜치의 홈에는 1대1로 들어가는 항목이나 연결된 전용 화면이 없다. | 홈 메뉴 및 진입 코드 확인 |
| [x] | POC의 2D·3D 성계 맵 포팅 | 성계 배경, 확대·축소, 함대 선택·그룹 조작, 이동·방향·공격 지정과 교전 연출을 적용했다. | [3D 조작·교전 영상](evidence/red-cliffs-3d-map-port/continuous-hex-motion/02-3d-gameplay-controls-and-engagement.mp4) |
| [x] | `main`의 전투 구성과 맵 밖 UI 유지 | 시나리오, 함대 편성, 사령관과 기본 교전 규칙을 유지한다. 맵 선택과 명령이 아래쪽 함대·지휘 패널에 연결된다. | Godot 편성·패널·명령 회귀 검증 |
| [x] | 3D 진형 5개와 헥사 제한 | 장사진·봉시진·어린진·방원진·학익진을 사용한다. 헥사 표시는 2D에서 제공한다. | 진형 목록·2D/3D 전환 검증 |
| [x] | 함재기 1회 공격과 연출 | 수동 목표 지정으로 1회 출격하며 반복 공격 모드는 제공하지 않는다. | [3D 교전 영상](evidence/red-cliffs-3d-map-port/continuous-hex-motion/02-3d-gameplay-controls-and-engagement.mp4) |
| [x] | POC와 함대 축척·표시·교전 수치 비교 | 3D 선체 표시를 POC 축척에 맞추고 현재 척수대로 렌더링한다. 2D는 줌에 따라 대표 선체를 3개부터 최대 11개까지 표시한다. | [수치 비교표](RED-CLIFFS-3D-MAP-SCALE-COMPARISON.md) · [2D 함선 수 영상](evidence/red-cliffs-3d-map-port/hex-marker-roster/2d-hex-zoom-hull-count.mp4) |
| [x] | 십자 항로 초기 배치와 최대 축소 | 초기 함대를 소행성·가스가 적은 십자 통로에 배치했다. 최대 축소에서 성계 배경이 뷰포트를 채운다. | [전체 지도](evidence/red-cliffs-3d-map-port/density-navigation/01-dense-regions.png) |
| [x] | 화면 녹화 | 전투 화면에서 MP4 녹화를 시작·중지하고 저장 폴더를 열 수 있다. | [녹화 버튼 검증](evidence/red-cliffs-3d-map-port/scale-lanes-recording/05-recording-button.mp4) |
| [x] | 2D 확대 시 배경이 캡처 이미지처럼 보이는 문제 | 현재 줌에 맞춰 성계 배경과 소행성, 성계 상세를 그린다. POC의 3D 배경 업데이트도 반영했다. | [2D 배경 비교](evidence/red-cliffs-3d-map-port/hex-live-background/02-2d-zoom-comparison.jpg) |
| [x] | 2D 격자 점선 및 표시 체크박스 | 가는 점선과 **헥사 선 표시** 체크박스를 제공한다. 체크박스는 격자 선의 표시만 바꾼다. | [격자 켬](evidence/red-cliffs-3d-map-port/hex-line-display/01-dotted-grid.png) · [격자 끔](evidence/red-cliffs-3d-map-port/hex-line-display/02-grid-hidden.png) |
| [x] | 고정 사거리·탐지와 3D 기존 규칙 | 2D 헥사에서 1칸은 전장 좌표 24이며 모든 무기 사거리는 1칸이다. 일반 탐지 2칸, 탐지 지원 함선 또는 활성 탐지 스킬 적용 시 3칸이다. | [2D 사거리](evidence/red-cliffs-3d-map-port/one-hex-weapons/01-selected-ranges.png) · [3D 사거리](evidence/red-cliffs-3d-map-port/fixed-hex-ranges/03-3d.png) |
| [x] | 무기 역할 조정 | 2D 헥사에서 레일건은 저비용 주력, 레이저는 에너지 소모가 큰 고화력, 미사일은 고명중, 전투기는 상호 출격 제압과 고화력을 맡는다. | [2D 교전 검증](RED-CLIFFS-3D-MAP-PORTING-CHECKLIST.md#32-모든-무기의-1칸-교전과-역할-조정) |
| [x] | 정지 함대를 같은 헥사에 표시하고 줌 비율 고정 | 정지한 함대는 같은 칸에 머무른다. 선택 테두리의 폭은 헥사 폭의 60%이며, 대표 함선 수는 줌에 따라 달라진다. | [확대·축소 및 표시 척수 영상](evidence/red-cliffs-3d-map-port/hex-marker-roster/2d-hex-zoom-hull-count.mp4) · 아스트라 검토 |
| [x] | 자연스러운 직선 이동과 칸 중심 목적지 | 이동 중 함대 표시는 연속 보간된다. 2D 헥사 모드에서 클릭한 칸 중심을 처음부터 목표로 지정하고 헥사 경유점 없이 이동한다. 다중 선택의 대형 간격을 유지한다. | [칸 중심 이동 화면](evidence/red-cliffs-3d-map-port/hex-center-move/2d-hex-center-move.png) |
| [x] | 통행 불가 영역을 2D 배경과 일치 | 소행성·가스 밀집 구역의 실제 차단 부분을 붉게 채웠다. 장애물 경계가 헥사를 가로지르는 곳은 막힌 부분만 채운다. | [밀집 금지 구역](evidence/red-cliffs-3d-map-port/density-navigation/01-dense-regions.png) |
| [x] | 녹화에서 목적지에 도달하지 않던 문제 분석 | 명령은 수신됐으나 이전 장애물이 목적지를 막고 있었다. 밀도 기준으로 지형을 맞춘 뒤 세 경로가 열렸고, 마초 함대의 실제 도착을 재현했다. | [영상 속 직선 항로 재현](evidence/red-cliffs-3d-map-port/density-navigation/02-clear-recorded-route.png) |
| [x] | 좌측 하단 HUD 미니맵에 배경과 함대 표시 | 성운·소행성·성계 위치 위에 함대와 현재 화면 범위를 그린다. 확인된 적은 함대 기호, 추정 접촉은 빈 원으로 표시하고 놓친 접촉은 숨긴다. | [미니맵 화면](evidence/red-cliffs-3d-map-port/sector-minimap/sector-minimap.png) |
| [x] | 선택한 함대의 탐지·무기 범위 표시 | 선택한 함대의 탐지·레일건·미사일·전투기·레이저 범위를 화면의 24단위 헥사 경계에 맞춰 표시한다. 같은 사거리는 한 경계에 이름을 묶어 표시한다. | [선택](evidence/red-cliffs-3d-map-port/range-grid-alignment/01-selected-ranges.png) · [선택 해제](evidence/red-cliffs-3d-map-port/range-grid-alignment/02-no-selection.png) |
| [x] | 2D 다중 선택과 그룹의 탐지·공격 범위 통합 | 범위별로 겹친 헥사를 합치고 경계와 라벨을 표시한다. 실제 탐지·공격 판정은 유지한다. | [단일 선택](evidence/red-cliffs-3d-map-port/group-range-union/01-single.png) · [그룹 선택](evidence/red-cliffs-3d-map-port/group-range-union/02-group.png) |
| [x] | 조조군 격파 목표 표시 | 공개 접촉 상태와 전투 결산으로 진행과 완료를 표시한다. | [전투 시작](evidence/red-cliffs-3d-map-port/gameplay-review-fixes/review-01-enemy-unconfirmed.png) |
| [x] | 아군 손실 경보와 이동 완료 알림 | 동시에 도착한 함대를 한 줄로 표시하고 교신 칸이 차면 아군 궤멸·항복 경보를 우선 보존한다. | [항복 경보](evidence/red-cliffs-3d-map-port/gameplay-review-fixes/review-02-surrender-log.png) |
| [x] | 우측 HUD 아래 함대 선택 표식 | 2D 성계에서 가려진 함대의 보조 표식을 가까운 빈 곳에 배치한다. | [밀집 함대 선택](evidence/red-cliffs-3d-map-port/gameplay-review-fixes/review-03-hud-fleet-label.png) · 아스트라 재검토 |
| [x] | 2D·3D 함대 정박 한도 | 같은 칸에 아군과 적군을 합쳐 최대 두 함대가 정박한다. 이동 중인 함대는 찬 칸을 통과하고, 목적지가 만석이면 자리가 날 때까지 대기한다. | [2D](evidence/red-cliffs-3d-map-port/hex-transit-dwell/01-transit-through-occupied-hex.png) · [3D](evidence/red-cliffs-3d-map-port/hex-transit-dwell/02-3d-occupied-hex-transit.png) |
| [x] | 통행 제한 구역 60% | 2D·3D가 공유하는 통행 제한 다각형은 전장 면적의 60.05%다. 십자 항행 통로와 시작 배치를 확보한다. | [통행 제한 지도](evidence/red-cliffs-3d-map-port/hex-transit-dwell/00-density-overview.png) |
| [x] | 2D 탐지·교전 규칙 고정 | 일반 탐지 2칸, 탐지 지원 3칸, 모든 무기 1칸을 항상 적용한다. 체크박스는 헥사 선만 제어한다. | [포팅 체크리스트](RED-CLIFFS-3D-MAP-PORTING-CHECKLIST.md#36-2d-성계-탐지와-교전-거리-고정) |
| [x] | 원격 브랜치 `codex/main_poc_integration` 생성 | 적벽대전 3D 포팅, 미니맵과 선택 범위 표시를 묶어 게시한다. | [원격 브랜치](https://github.com/namkunkim/SpaceBattleOfThreeKingdoms/tree/codex/main_poc_integration) |

아스트라의 영상 검토 결과는 해당 녹화의 테스트 범위에 해당한다. 초기 검증 영상 중 헥사 경유 이동과 고정 3개 선체 표시는 이후 요청으로 바뀌었으며, 표는 현재 기준을 사용한다.

작업 방식 요청에는 항목별 이미지·영상, 아스트라 최종 리뷰, Sol의 완료 항목 대조와 10분 단위 진행 점검이 있었다. 이 표의 확인 근거는 기록이 남아 있는 구현과 검증을 기준으로 작성했다.
