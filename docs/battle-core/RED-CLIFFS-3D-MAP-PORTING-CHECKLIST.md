# 적벽대전 3D 성계 맵 포팅 체크리스트

홈 화면의 **적벽대전 3D** 메뉴로 진입하는 전투 화면을 만든다. 맵 영역에는 워크트리의 2D·3D 성계 맵, 마우스 조작, 함대 표시·그룹핑, 교전 연출을 적용한다. 시나리오, 등장 함대와 편성, 사령관, 교전 규칙, 맵 밖 UI와 하위 패널은 `main`을 기준으로 한다. 전투기 공격은 **1회성 공격 모드만** 제공하며, 연출은 검토 후 결정한다.

함대 선택·이동·방향과 그룹 집결은 POC 조작을 따르며, 플레이어의 전투기는 표적을 지정한 1회성 공격으로 출격한다. 적 AI의 전투기 규칙은 기존 시나리오 설정을 따른다.

아래 항목은 포팅과 후속 변경의 검증 이력이다. 초기 자유 좌표 전장 검증은 §11에 있다. 기준 커밋 `f11e93bf`에서 2D 성계는 클릭한 칸의 중심을 목적지로 사용하고, 모든 무기 1칸과 탐지 2·3칸을 적용한다. 3D는 자유 좌표 목적지와 기존 연속 거리 교전을 사용한다. 두 시점은 정박용 내부 헥사를 공유한다. 최종 변경은 §28·§35·§36에 기록했다.

전투 격자를 제거한 후속 워크트리의 구현과 검증은 [비격자 정책 검토](RED-CLIFFS-NON-GRID-POLICY-REVIEW.md)에 있다. 공격 24와 일반·지원 탐지 48·72, 연속 정박과 증원 정책은 후속 워크트리의 회귀 및 실제 플레이로 검증했다. 아래 포팅 검사 이력은 당시의 동작을 기록한다.

## 검증 결과

- 2026-11-29 기준으로 홈의 **적벽대전 3D**에서 브리핑, 전투, 결과 화면, 홈 복귀와 재진입을 확인했다.
- 새 화면의 자동화 검증은 Godot 4.7.2에서 실행했다. 결과 카드 이미지의 정산은 동일 시드와 동일 기함 손실 조건으로 비교했고, 전투기 장면은 접근 가능한 표적을 배치해 재현했다.
- 초기 검증 때 누락된 O07 Windows 확장은 기존 빌드 스크립트로 로컬 빌드했다. 최종 v2 저장·재개와 그래픽 검증은 격리된 프로필에서 실행했다.
- 새 경로 재현 스크립트는 [red_cliffs_sector_route.gd](../../tests/red_cliffs_sector_route.gd)이다. 항목별 링크는 검증 이미지로 연결된다.

## 1. 브랜치와 비교 기준

- [x] 대상 브랜치의 구현 기준은 `main` `2cf09e81`이다. 소스 워크트리의 최초 조사 기준은 `51deecf2`, Sol 리뷰 시의 기준은 `a3d2026b`다. [검증 결과](evidence/red-cliffs-3d-map-port/30-verification-results.png)
- [x] 최초 조사 시 소스의 로컬 지형 수정 상태를 확인했고, 최종 리뷰 때 소스 추적 파일에 로컬 변경이 없음을 확인했다. 별 배경과 성운·소행성, 카메라 주변 가림 완화는 이식했다. 검증용 녹화 메뉴의 결과물은 항목별 화면 캡처로 남겼다. [실제 성계 화면](evidence/red-cliffs-3d-map-port/04-sector-3d.png)
- [x] `main`에서 적벽대전 시나리오의 정상 진입 경로, 전투 화면을 구성하는 씬, 맵과 HUD의 연결 지점을 확인한다. [홈 메뉴](evidence/red-cliffs-3d-map-port/01-home-menu.png) · [브리핑](evidence/red-cliffs-3d-map-port/02-battle-brief.png) · [기존 스토리](evidence/red-cliffs-3d-map-port/22-original-menu.png)
- [x] 기준 시나리오의 초기 함대 목록·ID·진영·편성·사령관과 배치를 기록한다. [브리핑](evidence/red-cliffs-3d-map-port/02-battle-brief.png) · [검증 결과](evidence/red-cliffs-3d-map-port/30-verification-results.png)
- [x] 기준 화면에서 하위 패널의 표시 항목·버튼·단축키와 선택·명령·취소에 따른 반응을 기록한다. [패널 선택](evidence/red-cliffs-3d-map-port/09-panel-selection.png) · [패널 되돌리기](evidence/red-cliffs-3d-map-port/20-panel-undo.png) · [검증 결과](evidence/red-cliffs-3d-map-port/30-verification-results.png)
- [x] 동일한 시나리오와 명령으로 포팅 전후를 비교할 수 있도록 기준 전투의 입력 순서와 전투 결과를 기록한다. [전투 결과](evidence/red-cliffs-3d-map-port/29-battle-result.png) · [검증 결과](evidence/red-cliffs-3d-map-port/30-verification-results.png)
- [x] 소스의 `prototypes/sector-map-2d`에서 맵 씬, 지형·셰이더, 카메라·입력, 함대 모델·마커, 그룹핑, 교전 연출의 의존 리소스를 목록화한다. [2D 전체 맵](evidence/red-cliffs-3d-map-port/03-sector-overview.png) · [3D 선체](evidence/red-cliffs-3d-map-port/11-3d-hulls.png) · [3D 일반 사격](evidence/red-cliffs-3d-map-port/19-sector-3d-salvo.png)

## 2. 홈 메뉴와 화면 전환

- [x] 홈 화면에 **적벽대전 3D** 메뉴를 추가하고 전용 진입 경로에 연결한다. [홈 메뉴](evidence/red-cliffs-3d-map-port/01-home-menu.png)
- [x] 메뉴에서 새 전투 화면으로 진입할 때 `main`의 적벽대전 시나리오를 초기화한다. [브리핑](evidence/red-cliffs-3d-map-port/02-battle-brief.png) · [검증 결과](evidence/red-cliffs-3d-map-port/30-verification-results.png)
- [x] 기존 전투 화면의 맵 영역을 확인하고, 그 영역에 새 맵을 연결한다. [2D 전체 맵](evidence/red-cliffs-3d-map-port/03-sector-overview.png) · [3D 화면](evidence/red-cliffs-3d-map-port/04-sector-3d.png)
- [x] 맵 밖 UI의 레이아웃, 패널 배치, 표시 정보, 버튼과 기존 단축키를 유지한다. [2D 전체 맵](evidence/red-cliffs-3d-map-port/03-sector-overview.png) · [패널 선택](evidence/red-cliffs-3d-map-port/09-panel-selection.png) · [패널 되돌리기](evidence/red-cliffs-3d-map-port/20-panel-undo.png)
- [x] 홈 복귀를 기존 화면 전환 흐름에 연결한다. 재진입 시 이전 전투의 선택·카메라·연출 상태가 새 전투에 남지 않는지 확인한다. [홈 복귀](evidence/red-cliffs-3d-map-port/05-returned-home.png) · [재진입](evidence/red-cliffs-3d-map-port/17-reentry.png)
- [x] 기존 홈 메뉴의 진입·복귀를 검증했다. 기존 적벽대전은 브리핑과 결과, 1대1·공성전은 관전 종료와 메뉴 복귀, 열린 도약로와 v2는 전장 진입·정산·원래 메뉴 복귀, 설정은 열기·닫기를 확인했다. 열린 도약로는 황개 격침 조건의 정산이고, 5개 임무 연속 성공은 검증 범위 밖이다. [기존 브리핑](evidence/red-cliffs-3d-map-port/43-original-brief.png) · [1대1 종료](evidence/red-cliffs-3d-map-port/46-duel-end.png) · [공성전 종료](evidence/red-cliffs-3d-map-port/48-siege-end.png) · [열린 도약로 결과](evidence/red-cliffs-3d-map-port/50-open-jump-result.png) · [v2 결과](evidence/red-cliffs-3d-map-port/52-v2-result.png) · [기존 홈 복귀](evidence/red-cliffs-3d-map-port/54-legacy-home-return.png) · [설정](evidence/red-cliffs-3d-map-port/55-legacy-settings.png)

## 3. 2D·3D 성계 맵과 카메라

- [x] 2D 맵의 지형, 배경, 주요 지점을 이식하고 전투 영역 안에 표시한다. [2D 전체 맵](evidence/red-cliffs-3d-map-port/03-sector-overview.png)
- [x] 3D 성계의 지형, 모델, 셰이더와 필요한 리소스를 연결한다. 씬 로드와 리소스 참조를 확인한다. [3D 화면](evidence/red-cliffs-3d-map-port/04-sector-3d.png) · [3D 선체](evidence/red-cliffs-3d-map-port/11-3d-hulls.png)
- [x] 2D·3D에서 동일한 성계 위치와 함대를 가리키도록 좌표를 연결한다. 표시 위치, 선택 판정, 명령 대상 위치를 함께 비교한다. [커서 기준 전환](evidence/red-cliffs-3d-map-port/18-anchor-zoom.png) · [이동 중 3D 전환](evidence/red-cliffs-3d-map-port/25-group-move-3d.png)
- [x] 2D·3D 보기 전환을 연결한다. 선택된 함대, 그룹, 대상, 진행 중인 명령이 전환 뒤에도 같은 상태를 가리키는지 확인한다. [이동 중 3D 전환](evidence/red-cliffs-3d-map-port/25-group-move-3d.png)
- [x] 워크트리의 마우스 이동·줌·회전과 화면 모드별 입력 동작을 이식한다. [3D 회전](evidence/red-cliffs-3d-map-port/12-3d-orbit.png) · [커서 기준 전환](evidence/red-cliffs-3d-map-port/18-anchor-zoom.png) · [카메라 이동](evidence/red-cliffs-3d-map-port/21-sector-pan.png)
- [x] 전체 지도와 근접 시점에서 카메라 조작, 커서 위치 기준 줌, 보기 전환 후 조작을 각각 검증한다. [3D 선체](evidence/red-cliffs-3d-map-port/11-3d-hulls.png) · [3D 회전](evidence/red-cliffs-3d-map-port/12-3d-orbit.png) · [커서 기준 전환](evidence/red-cliffs-3d-map-port/18-anchor-zoom.png) · [카메라 이동](evidence/red-cliffs-3d-map-port/21-sector-pan.png)
- [x] 커서가 하위 패널이나 메뉴에 있을 때 클릭·드래그·휠 입력이 맵의 조작이나 명령으로 이어지지 않는지 확인한다. 하위 패널에서 클릭 입력으로 기존 선택·되돌리기를 실행하고, 휠 입력이 맵 확대와 명령으로 전달되지 않음을 확인했다. [패널 입력 검증](evidence/red-cliffs-3d-map-port/32-panel-input-boundary.png)

## 4. 함대 표시와 선택

- [x] `main`의 함대 ID를 맵 표시의 기준으로 연결한다. 시나리오의 함대 목록과 실제 표시 목록을 대조한다. [브리핑](evidence/red-cliffs-3d-map-port/02-battle-brief.png) · [맵 선택](evidence/red-cliffs-3d-map-port/06-map-selection.png) · [검증 결과](evidence/red-cliffs-3d-map-port/30-verification-results.png)
- [x] 진영과 편성에 맞는 모델·마커를 연결하고, 각 함대의 이름과 사령관 정보가 기존 UI와 일치하는지 확인한다. [맵 선택](evidence/red-cliffs-3d-map-port/06-map-selection.png) · [3D 선체](evidence/red-cliffs-3d-map-port/11-3d-hulls.png)
- [x] 전체 보기의 마커와 근접 보기의 함대 모델이 같은 함대를 가리키도록 연결한다. [2D 전체 맵](evidence/red-cliffs-3d-map-port/03-sector-overview.png) · [3D 선체](evidence/red-cliffs-3d-map-port/11-3d-hulls.png)
- [x] 이동·교전·격파 등 `main`에서 발생한 전투 상태 변화가 모델과 마커에 반영되는지 확인한다. [3D 일반 사격](evidence/red-cliffs-3d-map-port/19-sector-3d-salvo.png) · [그룹 이동](evidence/red-cliffs-3d-map-port/24-group-move.png) · [전투 결과](evidence/red-cliffs-3d-map-port/29-battle-result.png)
- [x] 단일 선택, 다중 선택, 선택 해제를 연결하고 선택 표시를 검증한다. [맵 선택](evidence/red-cliffs-3d-map-port/06-map-selection.png) · [그룹 생성](evidence/red-cliffs-3d-map-port/07-group-created.png) · [패널 선택](evidence/red-cliffs-3d-map-port/09-panel-selection.png)
- [x] 2D에서 겹친 함대를 클릭하면 후보를 펼치고, 후보를 골라 하위 패널을 갱신한다. 3D에서는 가까운 함대를 고르고 해당 사령관이 패널에 표시된다. [2D 후보 선택](evidence/red-cliffs-3d-map-port/31-overlap-selection.png) · [3D 중첩 함대 선택](evidence/red-cliffs-3d-map-port/35-overlap-selection-3d.png)

## 5. 함대 명령과 그룹핑

- [x] 맵의 이동 입력을 `main`의 이동 명령과 연결하고 좌표·대상 함대를 확인한다. [이동 명령](evidence/red-cliffs-3d-map-port/10-map-move-order.png)
- [x] 방향 지정 입력을 `main`의 방향 명령과 연결하고 최종 방향 표시를 확인한다. [방향 미리보기](evidence/red-cliffs-3d-map-port/26-direction-preview.png) · [방향 명령](evidence/red-cliffs-3d-map-port/27-direction-order.png)
- [x] 일반 공격 지정 후 별도 확정 버튼으로 한 차례 명령을 보내고, 취소 시 명령을 보내지 않는다. 전투기 지정에서는 아군 표적을 거부한다. [일반 공격 확정](evidence/red-cliffs-3d-map-port/40-attack-confirmation.png) · [일반 공격 실행](evidence/red-cliffs-3d-map-port/41-normal-attack.png) · [부적합 표적 거부](evidence/red-cliffs-3d-map-port/28-fighter-target-rejected.png)
- [x] 그룹 생성과 해제를 연결한다. 구성원과 현재 선택이 맵·패널에서 일치하는지 확인한다. [그룹 생성](evidence/red-cliffs-3d-map-port/07-group-created.png) · [그룹 해제](evidence/red-cliffs-3d-map-port/08-group-released.png)
- [x] 한 번의 그룹 진형 선택을 하나의 명령으로 기록하고, 해당 명령으로 편대를 전환하고 그룹 슬롯을 재배치한다. [그룹 진형](evidence/red-cliffs-3d-map-port/23-group-formation.png)
- [x] 그룹 이동·집결에서 진형별 자유 좌표 슬롯을 각 함대의 코어 상태에 전달한다. [그룹 이동](evidence/red-cliffs-3d-map-port/24-group-move.png) · [그룹 집결](evidence/red-cliffs-3d-map-port/39-group-gather.png)
- [x] 이동 중이거나 대상 지정 중에 2D·3D를 전환해도 선택, 그룹, 명령 상태가 유지되는지 검증한다. [이동 중 3D 전환](evidence/red-cliffs-3d-map-port/25-group-move-3d.png) · [3D 공격 패스](evidence/red-cliffs-3d-map-port/15-fighter-pass-3d.png)

## 6. 맵과 하위 패널 연동

- [x] 맵의 단일 선택 시 하위 패널에서 선택 함대, 편성, 사령관과 사용 가능한 명령을 확인한다. [맵 선택](evidence/red-cliffs-3d-map-port/06-map-selection.png)
- [x] 맵의 다중·그룹 선택 및 선택 해제 시 패널 정보와 버튼 상태를 포팅 전 기준과 비교한다. [그룹 생성](evidence/red-cliffs-3d-map-port/07-group-created.png) · [그룹 해제](evidence/red-cliffs-3d-map-port/08-group-released.png) · [패널 선택](evidence/red-cliffs-3d-map-port/09-panel-selection.png)
- [x] 맵에서 내린 이동·방향·공격 명령의 확정, 거부, 취소가 하위 패널에 기준 동작대로 반영되는지 확인한다. [이동 명령](evidence/red-cliffs-3d-map-port/10-map-move-order.png) · [패널 되돌리기](evidence/red-cliffs-3d-map-port/20-panel-undo.png) · [방향 명령](evidence/red-cliffs-3d-map-port/27-direction-order.png) · [아군 표적 거부](evidence/red-cliffs-3d-map-port/28-fighter-target-rejected.png)
- [x] 하위 패널의 선택이나 명령 조작이 맵의 선택 강조, 경로, 방향 또는 대상 표시에 반영되는지 확인한다. [패널 선택](evidence/red-cliffs-3d-map-port/09-panel-selection.png) · [패널 되돌리기](evidence/red-cliffs-3d-map-port/20-panel-undo.png) · [그룹 진형](evidence/red-cliffs-3d-map-port/23-group-formation.png)
- [x] 선택한 함대가 교전으로 상태가 바뀌거나 격파된 경우, 맵과 패널 표시가 동일한 전투 상태를 가리키는지 확인한다. 통제한 전투기 교전의 탄약 변경과 유비 기함 격침의 전투 결과를 확인했다. [3D 공격 패스](evidence/red-cliffs-3d-map-port/15-fighter-pass-3d.png) · [전투 결과](evidence/red-cliffs-3d-map-port/29-battle-result.png)
- [x] 패널과 맵 양쪽에서 명령을 입력해, 입력 한 번당 명령이 한 번만 처리되는지 확인한다. [그룹 진형](evidence/red-cliffs-3d-map-port/23-group-formation.png) · [그룹 이동](evidence/red-cliffs-3d-map-port/24-group-move.png) · [검증 결과](evidence/red-cliffs-3d-map-port/30-verification-results.png)

## 7. 교전 연출과 규칙

- [x] 워크트리 교전 연출에 필요한 리소스를 연결하고, 명령·발사·피격·격파에 대응하는 `main`의 전투 상태 또는 이벤트를 확인한다. [3D 일반 사격](evidence/red-cliffs-3d-map-port/19-sector-3d-salvo.png) · [전투 결과](evidence/red-cliffs-3d-map-port/29-battle-result.png)
- [x] `main`에서 확정한 전투 상태에 맞춰 워크트리 교전 연출을 재생한다. [3D 일반 사격](evidence/red-cliffs-3d-map-port/19-sector-3d-salvo.png)
- [x] 전체·근접 시점에서 교전 중인 함대와 피격 대상을 확인할 수 있는지 2D와 3D에서 각각 검증한다. [2D 공격 패스](evidence/red-cliffs-3d-map-port/14-fighter-pass-2d.png) · [3D 공격 패스](evidence/red-cliffs-3d-map-port/15-fighter-pass-3d.png) · [3D 일반 사격](evidence/red-cliffs-3d-map-port/19-sector-3d-salvo.png)
- [x] 교전 도중 보기 전환이나 카메라 조작을 해도 진행 상태가 이어지고, 이미 처리된 효과가 중복 재생되지 않는지 확인한다. [2D 공격 패스](evidence/red-cliffs-3d-map-port/14-fighter-pass-2d.png) · [3D 공격 패스](evidence/red-cliffs-3d-map-port/15-fighter-pass-3d.png) · [착탄](evidence/red-cliffs-3d-map-port/16-fighter-impact.png)
- [x] 기준 전투를 다시 실행해 대상 판정, 피해, 격파, 승패와 후속 진행을 `main`과 비교한다. 같은 시드와 기함 손실 조건으로 기존·신규 화면의 패배 사유와 정산 데이터를 대조했다. 시드 683210으로 자연 진행을 비교했고 전용 전투 클래스 분리 뒤 같은 결과를 재현했다. 공통 교전 데이터는 일치했다. 기존 헥사 전장은 시간초과 패배, 새 비헥사 전장은 조조 탈출 판정으로 승리했다. [자연 진행 비교](evidence/red-cliffs-3d-map-port/42-natural-battle-comparison.png) [전투 결과](evidence/red-cliffs-3d-map-port/29-battle-result.png) · [검증 결과](evidence/red-cliffs-3d-map-port/30-verification-results.png)

## 8. 전투기 1회성 공격

### 명령

- [x] `main`의 전투기 공격 가능 조건, 대상 판정, 취소 가능 단계, 종료 조건과 기존 UI 반응을 확인한다. [전투기 표적 지정](evidence/red-cliffs-3d-map-port/13-fighter-targeting.png) · [아군 표적 거부](evidence/red-cliffs-3d-map-port/28-fighter-target-rejected.png) · [검증 결과](evidence/red-cliffs-3d-map-port/30-verification-results.png)
- [x] 새 전투 화면에 전투기 **1회성 공격**을 제공하고, 선택·대상 지정·확정을 `main`의 명령 경로에 연결한다. [전투기 표적 지정](evidence/red-cliffs-3d-map-port/13-fighter-targeting.png) · [2D 공격 패스](evidence/red-cliffs-3d-map-port/14-fighter-pass-2d.png)
- [x] 명시한 표적에 전투기 공격을 한 번 실행했다. 이후 자동 출격 주기와 대응 상태를 강제로 열어도 플레이어 함대의 발진과 탄약 소모가 발생하지 않았고 자동 발진 켜기 요청도 거부됐다. [타격](evidence/red-cliffs-3d-map-port/16-fighter-impact.png) · [검증 결과](evidence/red-cliffs-3d-map-port/30-verification-results.png)
- [x] 대상 거부와 지정 취소 시 공격이 실행되지 않고 맵과 패널이 기존 상태로 돌아오는지 확인한다. [전투기 표적 지정](evidence/red-cliffs-3d-map-port/13-fighter-targeting.png) · [아군 표적 거부](evidence/red-cliffs-3d-map-port/28-fighter-target-rejected.png)

### 연출

- [x] 워크트리 POC에 전투기 공격 연출이 없으므로 `main`의 기존 전투기 표시와 발생 이벤트를 조사한다. [2D 공격 패스](evidence/red-cliffs-3d-map-port/14-fighter-pass-2d.png) · [3D 공격 패스](evidence/red-cliffs-3d-map-port/15-fighter-pass-3d.png)
- [x] 2D·3D 각각에서 출격, 공격하는 방향과 대상, 타격, 종료를 어떻게 표현할지 검토한다. 전체 지도와 근접 시점에서 필요한 표시를 확인하고 구현할 방식을 기록한다. 두 보기에서 같은 공격 패스를 이어서 보여 준다. 화면에 투영한 3기의 표식과 항적, 표적 원으로 접근을 나타내고, 명중 이벤트가 발생한 경우에 착탄 섬광을 표시한다. [2D 공격 패스](evidence/red-cliffs-3d-map-port/14-fighter-pass-2d.png) · [3D 공격 패스](evidence/red-cliffs-3d-map-port/15-fighter-pass-3d.png) · [착탄](evidence/red-cliffs-3d-map-port/16-fighter-impact.png)
- [x] 확정한 연출을 실제 명령과 전투 상태에 맞춰 연결한다. [2D 공격 패스](evidence/red-cliffs-3d-map-port/14-fighter-pass-2d.png) · [3D 공격 패스](evidence/red-cliffs-3d-map-port/15-fighter-pass-3d.png) · [착탄](evidence/red-cliffs-3d-map-port/16-fighter-impact.png)
- [x] 실제 전투 이벤트가 맵에 공격 패스 하나를 생성하는지 확인했다. 비행 중 2D에서 3D로 전환해도 같은 연출이 진행됐으며 패스 종료 뒤 효과가 사라졌다. [2D 비행](evidence/red-cliffs-3d-map-port/14-fighter-pass-2d.png) · [3D 비행](evidence/red-cliffs-3d-map-port/15-fighter-pass-3d.png) · [검증 결과](evidence/red-cliffs-3d-map-port/30-verification-results.png)

## 9. 제품 경로 검증과 `main` 반영

- [x] **홈 → 적벽대전 3D → 전투 → 홈 → 재진입**을 실행해 진입·복귀와 초기화 상태를 확인한다. [홈 메뉴](evidence/red-cliffs-3d-map-port/01-home-menu.png) · [브리핑](evidence/red-cliffs-3d-map-port/02-battle-brief.png) · [홈 복귀](evidence/red-cliffs-3d-map-port/05-returned-home.png) · [재진입](evidence/red-cliffs-3d-map-port/17-reentry.png)
- [x] 새 메뉴로 진입한 화면에서 초기 함대·편성·사령관, 2D·3D 전환, 그룹 이동과 교전, 전투기 1회 공격을 이어서 검증한다. [브리핑](evidence/red-cliffs-3d-map-port/02-battle-brief.png) · [3D 선체](evidence/red-cliffs-3d-map-port/11-3d-hulls.png) · [그룹 이동](evidence/red-cliffs-3d-map-port/24-group-move.png) · [이동 중 3D 전환](evidence/red-cliffs-3d-map-port/25-group-move-3d.png) · [3D 일반 사격](evidence/red-cliffs-3d-map-port/19-sector-3d-salvo.png) · [3D 공격 패스](evidence/red-cliffs-3d-map-port/15-fighter-pass-3d.png)
- [x] 기존 선택·그룹·명령·정보 패널·전투 흐름 테스트를 실행한다. 제품 화면에서 확인한 항목의 캡처나 로그를 남긴다. `info_panel`은 통과했다. `mouse_input`, `selection_groups`, `group_formation`, `order_undo`, `battle_flow`는 포팅 전 로컬 `main`과 포팅 후에서 같은 지점에 실패했다. [검증 결과](evidence/red-cliffs-3d-map-port/30-verification-results.png)
- [x] 새 메뉴와 기존 메뉴 양쪽에서 시나리오 진입 및 결과 처리를 확인한다. 기준과 차이가 있으면 재현 조건과 해결 여부를 기록한다. 신규 메뉴와 기존 적벽대전 시작 메뉴에서 각각 실제 전장에 진입해 기함 손실 결과 화면까지 확인했다. 기존 결과 화면의 저장 동작은 실행하지 않았다. [기존 브리핑](evidence/red-cliffs-3d-map-port/43-original-brief.png) · [기존 결과 화면](evidence/red-cliffs-3d-map-port/44-original-result.png) [기존 스토리](evidence/red-cliffs-3d-map-port/22-original-menu.png) · [전투 결과](evidence/red-cliffs-3d-map-port/29-battle-result.png)
- [x] 최종 변경 내용을 신규 진입점, 맵 영역, 명령·패널 연결, 교전 연출 범위와 대조하고 기존 로컬 작업을 보존한 상태로 `main`에 반영한다. `main` 작업 트리에 적용했다. 기존 로컬 변경을 보존했고 포팅 대상 파일의 공백 검사를 통과했다. [검증 결과](evidence/red-cliffs-3d-map-port/30-verification-results.png)

## 10. 적벽대전 3D 전용 진형

- [x] **(NOTIFY) 우주 시대 함대 진형 5개**에서 확정한 장사진 `│`, 봉시진 `△`, 어린진 `▲`, 방원진 `◎`, 학익진 `∪`을 선택 패널과 배치도에 같은 순서로 적용했다. [진형 선택 패널](evidence/red-cliffs-3d-map-port/33-five-formations.png) · [함종별 진형 배치도](evidence/red-cliffs-3d-map-port/34-five-formation-guide.png)
- [x] 적벽대전 3D의 초기 편성과 증원에 같은 진형 범위를 적용했다. 기존 안행진은 어린진, 팔진은 방원진으로 초기화한다. 허용된 진형의 전환 시간·효과는 기존 규칙을 따른다. [진형 선택 패널](evidence/red-cliffs-3d-map-port/33-five-formations.png)
- [x] 성계 심볼과 패널 카드에 같은 도형을 적용했다. 봉시진은 빈 삼각형, 어린진은 채운 삼각형으로 표시한다. [진형 심볼과 카드](evidence/red-cliffs-3d-map-port/33-five-formations.png)
- [x] 전투 시작 시 모든 함대가 확정한 진형을 사용하는지, 안행진·팔진 명령이 전투 규칙에서 거부되는지, 그룹의 진형 변경이 `main` 명령 경로로 전달되는지 확인했다. [그룹 진형 명령](evidence/red-cliffs-3d-map-port/23-group-formation.png)


## 11. 비헥사 POC 조작과 Sol 독립 검토

- [x] 신규 전장의 전투 판정과 입력에서 헥사 모드를 껐다. F8로 진입할 수 없고 우클릭 시 화면에서 지정한 자유 좌표가 이동 명령에 그대로 전달된다. [비헥사 전장](evidence/red-cliffs-3d-map-port/36-free-space-no-hex.png) · [목적지](evidence/red-cliffs-3d-map-port/10-map-move-order.png)
- [x] 그룹으로 저장하지 않은 다중 선택은 마지막에 고른 함대를 목적지에 놓고 나머지 함대의 상대 위치를 유지한다. 저장된 그룹은 멤버 한 곳을 선택하면 전체가 선택되고, 이동·집결에는 POC 진형 슬롯을 사용한다. [다중 선택 이동](evidence/red-cliffs-3d-map-port/37-loose-fleet-move.png) · [집결 지점 지정](evidence/red-cliffs-3d-map-port/38-group-gather-targeting.png)
- [x] 이동 방향 지정, 공격 확정, 진형 변경과 함대 재배치가 사용자 입력에 연결되는지 확인했다. 하위 패널의 되돌리기는 직전 경로를 복원했다. [방향 지정](evidence/red-cliffs-3d-map-port/27-direction-order.png) · [직전 경로 복원](evidence/red-cliffs-3d-map-port/20-panel-undo.png)
- [x] Sol이 완료 항목을 구현·테스트·캡처와 대조했다. 그룹 진형 중복 기록은 명령 하나로 통합했고, 플레이어 자동 출격 방지와 실제 연출 종료를 검증했다. Sol 리뷰 뒤 같은 시드의 자연 진행에서 실제 전투 결과 차이도 확인해 기록했다. [검증 결과](evidence/red-cliffs-3d-map-port/30-verification-results.png)

## 12. 기존 규칙 지문과 그룹 방위 회귀

- [x] 적벽대전 3D의 정책을 `scripts/sector` 전용 전투 클래스로 분리했다. 포팅 전 로컬 `main`과 현행의 기존 저장 규칙 지문이 `bf00f43fb6758780f0117f84fe82d1826509e7e0834c7eb226b8f50a439aad62`로 일치한다. v2 제품 검증은 양쪽 모두 19/20이며, 기존의 v1 고정 지문 검사 한 건이 양쪽에서 실패했다. [회귀·지문 결과](evidence/red-cliffs-3d-map-port/57-legacy-regression-results.png)
- [x] Sol 검토에서 찾은 그룹 방위 유지 문제를 해결했다. **방향** 버튼에서 정한 방위가 다음 그룹 이동과 슬롯 배치에 재사용되는 것을 실제 화면에서 확인했다. [그룹 방향](evidence/red-cliffs-3d-map-port/56-group-facing.png) · [그룹 이동](evidence/red-cliffs-3d-map-port/25-group-move-3d.png)

## 13. POC 화면·조작 일치 후속 구현

기준은 **(DONE) [POC] 성계 맵 : 위 촉 오 함대 교전 검증**의 최종 커밋 `a3d2026b`다. 비교 화면 왼쪽은 POC, 오른쪽은 제품이다. 함대 수·위치·하위 패널은 각 시나리오의 데이터를 쓴다. 전투기 컷의 POC 쪽은 일반 공격 화면이다. 제품의 미사일 연기·착탄과 고배속 피격 컷은 발사 이벤트의 연출 시점을 고정해 촬영했다.

### 13.1 카메라 단축키

- [x] `1`·`2`·`3`·`4`는 전체·중간·선택 함대 상세·최접근, `C`는 시점 초기화, `+`·`−`는 확대·축소에 연결했다. 그룹 조합키 저장과 하위 패널의 그룹 호출·돌격 버튼을 유지한다. [카메라 비교](evidence/red-cliffs-3d-map-port/poc-parity/01-camera.jpg)

### 13.2 2D·3D 전환과 함대 표시

- [x] 전체 지도에 소형 함체 마커, 진영 색, 함대명, 진형 기호와 선택 테두리를 적용했다. 제품의 탐지 상태에 따라 표시할 함대를 결정한다. [전체 지도 비교](evidence/red-cliffs-3d-map-port/poc-parity/02-overview.jpg)
- [x] 확대에 따라 함종 썸네일을 추가하고, 포인터 기준점을 유지하면서 2D 지도와 3D 함체를 전환한다. [확대·전환 비교](evidence/red-cliffs-3d-map-port/poc-parity/03-transition.jpg)
- [x] 선택 함대를 중심으로 한 3D 상세 화면의 선체, 조명, 성운, 소행성을 기본·위쪽·아래쪽 시점에서 대조했다. [3D 시점 비교](evidence/red-cliffs-3d-map-port/poc-parity/04-view.jpg)

### 13.3 선택과 그룹 조작

- [x] 2D 겹침 펼침과 박스 선택, 3D 가까운 함대 선택, 함대 우클릭 메뉴와 하위 사령관 패널을 실제 입력으로 확인했다. [선택·패널 비교](evidence/red-cliffs-3d-map-port/poc-parity/05-selection.jpg)
- [x] 빈 공간 우클릭은 자유 좌표 이동, 함대 우클릭은 메뉴를 연다. 7px에서 대기, 8px에서 방향 미리보기, Esc 입력 후 이동 지속과 하단 되돌리기를 검증했다. [도착 방향 비교](evidence/red-cliffs-3d-map-port/poc-parity/06-direction.jpg)
- [x] 그룹 생성·진형 동기화, 멤버를 통한 그룹 선택, 지정된 5개 진형, 집결, 방위 유지와 그룹 번호 덮어쓰기를 검증했다. [그룹 비교](evidence/red-cliffs-3d-map-port/poc-parity/07-group.jpg)

### 13.4 교전 연출과 결과

- [x] 실제 일반 공격 이벤트에서 함선별 출발점과 이동 표적의 3D 좌표를 검증했다. 레이저와 미사일 연기·착탄을 비교했다. [3D 교전 비교](evidence/red-cliffs-3d-map-port/poc-parity/08-combat-3d.jpg)
- [x] 2D 전체 지도의 궤적·피격 표시, ×8 피격 유지, 하위 패널 저속, 일시정지, 보기 전환 후 같은 표적 추적을 검증했다. [2D 교전 비교](evidence/red-cliffs-3d-map-port/poc-parity/09-combat-2d.jpg)
- [x] main 시나리오·함대·사령관·공통 전투 파라미터와 동일 시드의 기함 손실 결과를 대조했다. 일반 공격 확정·취소, 전투기 1회 출격과 자동 재출격 금지, 하위 패널 명령·되돌리기와 기존 메뉴 복귀를 검증했다. [공격 확정·전투기 비교](evidence/red-cliffs-3d-map-port/poc-parity/10-command.jpg)
- [x] 아스트라 독립 리뷰 1회에서 찾은 그룹 덮어쓰기, 겹친 함대 우클릭 메뉴·3D 대상 판정, 키보드 확대·축소, 저속 교전 연출 문제를 수정하고 재검증했다. [선택·메뉴](evidence/red-cliffs-3d-map-port/poc-parity/05-selection.jpg) · [그룹](evidence/red-cliffs-3d-map-port/poc-parity/07-group.jpg) · [교전 시간](evidence/red-cliffs-3d-map-port/poc-parity/09-combat-2d.jpg)

## 14. 함대 축척·십자 항로·화면 녹화

- [x] 함종별 3D 모델 크기와 카메라 프리셋을 지도 축척으로 환산했다. 아군 모델은 실제 편제 척수를 사용한다. [2D·3D 축척 비교](evidence/red-cliffs-3d-map-port/scale-lanes-recording/01-map-and-hull-scale.jpg)
- [x] 최대 줌 아웃에서 2D 지도 비율을 유지하며 창의 네 변을 채운다. 가장자리 패닝에서도 빈 띠가 생기지 않는 것을 테스트했다. [최대 줌 아웃 비교](evidence/red-cliffs-3d-map-port/scale-lanes-recording/01-map-and-hull-scale.jpg)
- [x] 초기·대기 함대를 가스와 소행성이 옅은 십자 항로에 배치했다. 최초 활성 함대 사이의 최단 거리 343.27과 실제 장전 무기의 사거리 상한을 대조했다. 발사는 제품의 실제 교전 이벤트에 연동된다. [초기 배치와 교전 수치](RED-CLIFFS-3D-MAP-SCALE-COMPARISON.md)
- [x] 화면 녹화 메뉴에서 시작·중지·MP4 저장을 검증했다. 결과 파일은 H.264, 1280×720, 초당 30프레임이며 녹화는 게임 화면을 저장한다. [녹화 샘플](evidence/red-cliffs-3d-map-port/scale-lanes-recording/02-screen-recording.mp4)
- [x] 아스트라와 2D·3D 카메라, 함종별 축척과 척수, 사격 판정과 표시 수치를 비교했다. [상세 비교표](RED-CLIFFS-3D-MAP-SCALE-COMPARISON.md)

## 15. 적벽대전 3D 탐지·교전 거리

- [x] 일반 탐지 67.5, 정찰 탐지 135, 일반 전열 81, 최장 기본 포격 117로 조정했다. 일반 적벽대전은 원래 값을 사용한다.
- [x] AI 유지 거리를 줄이고 탐지·사거리 상한, 자연 접근 후 실제 발사, 함재기 1회 명령을 회귀 검증했다. [조정 전후 수치](RED-CLIFFS-3D-MAP-SCALE-COMPARISON.md)

## 16. 추가 거리·함대 간격 조정

- [x] 기본 탐지와 무기 사거리를 직전 3D 버전보다 20% 더 줄였다. 위임 AI가 좁아진 거리에서 접근하고 사격하는 것을 확인했다. [교전 수치](RED-CLIFFS-3D-MAP-SCALE-COMPARISON.md)
- [x] 다섯 진형에서 함대 내 3D 함선 슬롯의 수평 간격을 20% 줄였다. 실제 척수와 함체·고도 크기를 검증했다. [함대 간격 전후 비교](evidence/red-cliffs-3d-map-port/scale-lanes-recording/03-tight-formation.jpg)
- [x] 교전 중 직접 지정한 아군 이동은 거리 유지선 안으로 접근할 수 있다. 위임 AI는 44의 교전 유지선을 지킨다.

## 17. 화면 녹화 버튼과 짧은 이동

- [x] 상단의 녹화 시작·중지 버튼을 마우스로 눌러 MP4 저장과 디코딩을 검증했다. 저장 폴더 단추를 옆에 두었다. [녹화 중 화면](evidence/red-cliffs-3d-map-port/scale-lanes-recording/04-recording-controls.png) · [MP4 샘플](evidence/red-cliffs-3d-map-port/scale-lanes-recording/05-recording-button.mp4)
- [x] 관우 함대의 실제 녹화와 전투 로그를 대조했다. 마지막 이동은 목적지 (539.402, 572.451), 방위 −34.472°로 접수됐고 기존 버전은 약 9.63 전투 좌표 앞에서 멈췄다. 성계 전장의 도착 판정을 10에서 0.08로 줄였다. 같은 명령 재현에서 목적지 오차 0.1 미만, 방위 오차 1° 미만을 확인했다. 다음 이동을 방향 지정 없이 내리면 이전 방위 고정이 해제된다.

## 18. 2D 헥사 항법과 배경 렌더링

- [x] 2D 성계에서 육각 격자를 제공한다. 3D에서는 격자 표시가 꺼지고 이미 제출한 이동 명령을 유지한다. 2D 전투 규칙과 격자 표시의 현재 동작은 36절에 기록한다.
- [x] 확대 화면을 POC와 같은 시드·중앙 성계·세로 시야 410에서 비교했다. 기존 제품은 1536×1008 화면에 전체 지도를 한 번 그린 뒤 확대했다. POC와 현재 제품은 별, 암석의 윤곽, 성계 라벨과 상세 궤도를 현재 확대율에서 그린다. 성운은 두 버전 모두 절차 생성 텍스처를 사용한다. [확대 비교](evidence/red-cliffs-3d-map-port/hex-live-background/02-2d-zoom-comparison.jpg)
- [x] POC 3D 배경 커밋 `999ad687`의 고도별 소행성 군집, 항로 위·아래의 파편, 여러 층의 성운을 제품 월드 축척에 맞췄다. [3D 배경](evidence/red-cliffs-3d-map-port/hex-live-background/03-3d-elevation.png)

## 19. 2D 헥사 모드 고정 사거리

- [x] 2D 헥사 모드에서 인접 판정 칸 중심 간격을 전장 좌표 24로 고정했다. 기본 사거리는 레이저 2칸, 레일건 3칸, 미사일 4칸, 전투기 3칸이다. 일반 탐지 2칸과 정찰 탐지 4칸을 적용했다. 기존 사격각과 플랫폼 조건을 유지한다.
- [x] 같은 함대 위치에서 두 확대 수준으로 무기별 경계 안팎과 탐지를 검사해 결과가 같은 것을 확인했다. 하위 패널은 칸 단위로 표시한다. [2D 전체 지도](evidence/red-cliffs-3d-map-port/fixed-hex-ranges/01-overview.png) · [2D 확대](evidence/red-cliffs-3d-map-port/fixed-hex-ranges/02-intermediate.png)
- [x] 이 단계에서 3D와 당시의 2D 자유 이동 모드는 기존 연속 좌표 사거리를 사용했다. 카메라 전환 시 이동 경로를 유지했다. 기준 커밋의 2D 입력과 교전은 §28과 §36에 기록했다. [3D 사거리](evidence/red-cliffs-3d-map-port/fixed-hex-ranges/03-3d.png)

## 20. 2D 격자 점선과 표시 설정

- [x] 23:02 녹화와 카메라 재현으로 확대에 따라 표시 격자의 칸 중심이 바뀌고 함대 전장 좌표는 같은 것을 확인했다.
- [x] 2D 육각 격자와 칸 강조선을 가는 점선으로 표시한다. **헥사 선 표시** 체크박스로 선만 숨길 수 있으며, 고정 사거리 판정은 계속 적용된다. [점선 격자](evidence/red-cliffs-3d-map-port/hex-line-display/01-dotted-grid.png) · [격자 숨김](evidence/red-cliffs-3d-map-port/hex-line-display/02-grid-hidden.png)

## 21. 2D 확대 중 함대와 격자 정렬

- [x] 2D 표시 격자를 전장 좌표에 고정했다. 정지한 함대의 아이콘, 선택 테두리 및 클릭 영역은 해당 칸 중심을 기준으로 표시한다. 함대의 전장 좌표와 24단위 탐지·사거리 판정을 유지한다.
- [x] 줌을 왕복할 때 함대의 전장 좌표, 격자 칸과 전투 판정이 유지되고 선택 테두리가 칸 내부에 있는지 검사했다. Godot 회귀 검증 132개를 통과했다. [전체 지도](evidence/red-cliffs-3d-map-port/stable-hex-zoom/01-overview.png) · [확대](evidence/red-cliffs-3d-map-port/stable-hex-zoom/02-zoomed.png) · [축소 복귀](evidence/red-cliffs-3d-map-port/stable-hex-zoom/03-returned.png)

## 22. 2D 함대 이동 연속 표시 및 3D 조작 녹화

- [x] 2D 표식이 자유 이동과 같은 틱 사이 보간 좌표로 움직이게 했다. 정지할 때만 표시 위치를 칸 중심으로 보정한다. 아래 영상은 당시의 헥사 경유 경로를 보여주며, 현재 경로는 23절에 기록한다.
- [x] Godot에서 실제 우클릭 명령으로 여섯 칸을 지나는 이동과 도착 후 줌 왕복을 검증했다. 아스트라가 최종 영상과 프레임별 좌표를 대조하고 검증한 2D 범위에 100% 수락 판정을 냈다. Godot 회귀 검증 132개를 통과했다. [2D 검증 영상](evidence/red-cliffs-3d-map-port/continuous-hex-motion/01-2d-hex-movement-and-zoom.mp4)
- [x] 재현용 가시 접촉 배치에서 휠 줌 인·아웃, 함대 선택과 이동, 공격 대상 지정·확정 및 함재기 1회 공격을 실제 입력 경로로 조작해 녹화했다. [3D 조작 및 교전 영상](evidence/red-cliffs-3d-map-port/continuous-hex-motion/02-3d-gameplay-controls-and-engagement.mp4)

## 23. 2D 직선 항로

- [x] 2D 이동 명령은 헥사 경유점을 생성하지 않는다. 헥사 모드의 최종 목적지 보정은 28절에 기록한다. 육각 격자 표시와 24단위 탐지·사거리 판정, 기존 전장 경계와 장애물 처리를 유지한다.
- [x] Godot에서 헥사 격자를 켠 채 칸 중앙에서 벗어난 지점으로 우클릭했다. 직선 항로에 중간 경유점이 없고 함대가 목적지에 도착함을 확인했다. 회귀 검증 132개를 통과했다. [직선 항로 화면](evidence/red-cliffs-3d-map-port/direct-2d-navigation/2d-direct-course.png)

## 24. 2D 헥사 안 함대 표시 비율 고정

- [x] 헥사 모드에서 함대 이미지와 선택 테두리를 칸에 비례해 확대·축소한다. 선택 테두리의 폭은 칸 폭의 60%다. 줌 단계별 대표 함선 표시는 25절에 기록한다.
- [x] Godot에서 전체 지도부터 3D 전환 직전까지 줌을 왕복하며 28개 표본을 측정했다. 표시 비율, 정지 함대의 칸과 전장 좌표, 탐지·사거리 판정이 유지됐고 우클릭 직선 이동이 지정 지점에 도착했다. 회귀 검증 133개를 통과했다. 아스트라는 최종 영상의 네 프레임에서 선택 테두리와 칸의 폭을 직접 측정해 약 60%를 확인했다. [검증 영상](evidence/red-cliffs-3d-map-port/fixed-hex-marker-ratio/2d-hex-marker-zoom-and-move.mp4)

## 25. 2D 줌 단계별 함선 표시 복원

- [x] 2D 헥사 모드에서 확대율에 따라 대표 함선을 3개부터 최대 11개까지 표시한다. 표시 척수가 바뀌는 구간에도 선택 테두리 폭은 헥사의 60%를 유지한다.
- [x] Godot 녹화에서 유비 함대가 전체 지도 3개, 최근접 2D 11개, 전체 지도 복귀 3개로 표시됐다. 줌 후에도 같은 칸을 유지하며 직선 이동이 지정 지점에 도착했다. 회귀 검증 134개를 통과했다. [함선 표시 검증 영상](evidence/red-cliffs-3d-map-port/hex-marker-roster/2d-hex-zoom-hull-count.mp4)

## 26. 2D 통행 금지 구역 표시

- [x] 실제 항행 판정의 장애물 경계를 사용해 통행 금지 구역을 붉게 채운다. 헥사 선을 채움 위에 표시하고, 장애물이 칸을 가로지르면 막힌 부분만 채운다. 포인터를 구역에 올리면 **통행 금지**를 표시한다.
- [x] 녹화에서 세 함대의 이동을 막은 목적지 좌표를 Godot에서 검증하고 해당 구역을 캡처했다. 회귀 검증 134개를 통과했다. [통행 금지 화면](evidence/red-cliffs-3d-map-port/blocked-terrain/2d-blocked-terrain.png)

## 27. 2D 배경 밀도와 통행 금지 구역 정렬

- [x] 적벽대전 3D 전장에서 2D 배경과 같은 시드의 소행성 분포 및 가스 밀도로 금지 경계를 생성한다. 밀집 구역만 표시하고 중앙의 십자 항로를 열어 둔다. [밀집 구역 전체 지도](evidence/red-cliffs-3d-map-port/density-navigation/01-dense-regions.png)
- [x] 녹화에서 막혔던 세 목적지에 직선 항로가 열렸고, 마초 함대가 당시 지정 지점까지 도착했다. 회귀 검증 136개를 통과했다. [녹화 속 항로 재현](evidence/red-cliffs-3d-map-port/density-navigation/02-clear-recorded-route.png)

## 28. 2D 헥사 목적지를 칸 중심으로 보정

- [x] 2D 헥사 모드에서 클릭한 칸 중심을 한 번에 이동 목표로 전달한다. 헥사 경유점을 추가하지 않으며, 다중 함대에는 기존 대형 간격을 적용한다.
- [x] Godot에서 칸 중앙에서 벗어난 지점을 클릭했을 때 항로와 목적지 표식이 처음부터 칸 중심을 가리켰다. 함대가 해당 목적지에 도착했고 회귀 검증 136개를 통과했다. [칸 중심 항로](evidence/red-cliffs-3d-map-port/hex-center-move/2d-hex-center-move.png)

## 29. 성계 미니맵과 선택 함대의 범위

- [x] 성운·소행성·성계가 보이는 축소 지도 위에 함대 기호와 현재 카메라 범위를 표시한다. 미니맵 클릭은 지도 좌표에 대응한다. 확인된 적과 추정 접촉은 탐지 결과에서 공개된 위치로 그리며, 놓친 접촉은 숨긴다. [미니맵](evidence/red-cliffs-3d-map-port/sector-minimap/sector-minimap.png)
- [x] 2D 성계에서 선택된 아군의 탐지·레일건·미사일·전투기·레이저 경계를 표시한다. 헥사 모드에서는 실제 판정 칸에 맞추며, 같은 거리의 항목은 이름을 묶고 선택을 해제하면 범위를 숨긴다. [선택](evidence/red-cliffs-3d-map-port/selected-ranges/01-selected-ranges.png) · [선택 해제](evidence/red-cliffs-3d-map-port/selected-ranges/02-no-selection.png)

## 30. 사거리 경계와 2D 격자 일치

- [x] 2D 화면 격자, 칸 중심 이동 목적지, 탐지·사거리 경계에 인접 중심 간격 24인 동일한 전장 좌표 격자를 사용한다. 선택 함대의 탐지와 무기 범위 선은 그 격자의 칸 경계를 따라 그려진다. [격자와 범위 경계](evidence/red-cliffs-3d-map-port/range-grid-alignment/01-selected-ranges.png)

## 31. 2D 탐지 및 단거리·장거리 교전

- [x] 2D 헥사 모드에서 일반 탐지는 2칸, 정찰 지원 함선·장비 또는 활성 탐지 스킬이 있는 함대는 3칸이다. 활성 공개 스킬도 3칸 밖의 새 접촉과 이동 명령을 공개하지 않는다.
- [x] 레이저·레일건·뇌격은 1칸, 미사일·전투기는 2칸이다. 기존 피해·사격각·소모 자원 규칙을 적용한다. Godot에서 각 범위의 안팎과 줌 왕복, 3D 복귀를 검증했다. [2D 교전 거리](evidence/red-cliffs-3d-map-port/close-hex-combat/01-selected-ranges.png)

## 32. 모든 무기의 1칸 교전과 역할 조정

- [x] 2D 헥사에서 레이저·레일건·뇌격·미사일·전투기 사거리를 모두 1칸으로 제한하고 위임·적 AI가 해당 사거리에서 교전할 수 있게 목표 접근 거리를 줄인다. [한 칸 사거리](evidence/red-cliffs-3d-map-port/one-hex-weapons/01-selected-ranges.png)
- [x] 레일건은 기본 피해 100과 기존 에너지 4를 사용한다. 레이저는 피해 150·에너지 20·열 30, 미사일은 기본 명중률 90%, 전투기는 기본 피해 180을 사용한다. 양쪽 전투기가 같은 틱에 서로를 공격하면 유효 출격 전력을 상쇄하고 남은 몫만 함대에 피해를 준다. 2D 헥사를 벗어나면 3D 무기와 접근 거리 기준으로 복귀한다. [무기 규칙 문서](RED-CLIFFS-3D-HEX-WEAPONS.md)


## 33. 2D 그룹 탐지·공격 범위 표시와 녹화 리뷰

- [x] 다중 선택 및 저장 그룹을 다시 선택하면 탐지·공격이 덮는 칸을 각각 합쳐 바깥 경계만 그리고, 탐지와 공격 라벨을 한 번씩 표시한다. 서로 떨어진 범위도 각각 그리며, 2D 탐지·무기 판정과 단일 선택 표시는 기존 기준을 사용한다.
- [x] Godot 회귀 검증 142개를 통과했다. 동일한 범위, 인접해 겹치는 범위, 분리된 범위의 경계를 검사했고, 실제 전투 화면에서 세 함대 그룹을 생성하고 다시 선택해 표시를 확인했다. [단일 선택](evidence/red-cliffs-3d-map-port/group-range-union/01-single.png) · [그룹 선택](evidence/red-cliffs-3d-map-port/group-range-union/02-group.png)
- [x] 조조군 격파 목표는 적을 탐지하기 전 `적 미확인`, 교전 중 적 접촉이 있으면 `진행`으로 표시한다. 완료 여부는 공개된 전투 결산의 정식 승리로 판정한다. [전투 시작 화면](evidence/red-cliffs-3d-map-port/gameplay-review-fixes/review-01-enemy-unconfirmed.png)
- [x] 한 번의 갱신에 여러 함대가 도착하면 이동 완료 알림을 한 줄로 표시한다. 교신 기록이 가득 차면 아군 궤멸·항복 경보를 일반 알림보다 우선 보존한다. [항복 경보 화면](evidence/red-cliffs-3d-map-port/gameplay-review-fixes/review-02-surrender-log.png)
- [x] 2D 성계에서 우측 HUD에 가려진 아군과 확인된 적 함대에 선택할 수 있는 보조 표식을 표시한다. 실제 전장 위치와 거리 판정을 유지하며, 가까운 빈 공간에 표식을 배치한다. [밀집 함대와 선택 화면](evidence/red-cliffs-3d-map-port/gameplay-review-fixes/review-03-hud-fleet-label.png)
- [x] 아스트라가 2D 화면과 소스를 독립 검토했다. 밀집 시 표식 누락과 과도하게 긴 연결선을 수정한 뒤 두 함대가 겹치는 경우의 표식과 클릭을 Godot으로 검증하고 아스트라 재검토에서 승인을 받았다.
- [x] 적벽대전 진입 경로 검증은 Godot 헤드리스에서 151개를 통과했다. 그래픽 실행은 화면 캡처 검사를 포함해 218개를 통과했다.

## 34. 2D 헥사 점유 한도와 밀집 지형

- [x] 2D 헥사의 한 칸에는 아군과 적군을 합쳐 살아 있는 함대가 두 개까지 들어간다. 자리가 없으면 이동 중인 함대는 기존 항로에서 대기하고, 자리가 나면 계속 이동한다. 만석 헥사의 꼭짓점을 가로지르는 이동과 칸 밖에서의 조기 도착을 차단한다. [혼합 점유 검증](evidence/red-cliffs-3d-map-port/hex-capacity-density/01-mixed-side-full-cell.png)
- [x] 초기 배치는 한도 초과 시 일괄 거절한다. 증원은 목표 칸이 차 있으면 인접한 항행 가능 칸에 배치한다. 기존 배치가 두 함대를 초과하면 해당 함대 위치를 보존하고 헥사 모드 활성화를 보류한다.
- [x] 시드가 같은 지도에서 붉게 표시되는 통행 제한 구역을 26곳에서 29곳으로 늘렸다. 지도의 제한 면적은 18.33%에서 23.88%로, 생성된 소행성 수는 3,123개에서 3,686개로 증가했다. 가스 텍스처의 표본 평균 불투명도는 6.0%에서 8.6%로 증가했다. 십자 항행 통로와 기존에 검증한 세 직선 항로는 Godot에서 다시 확인했다. [밀집 지형 검증](evidence/red-cliffs-3d-map-port/hex-capacity-density/00-density-overview.png)
- [x] 아스트라가 찾은 헥사 경계 통과·도착 문제를 수정하고 회귀 검사에 추가했다. 아스트라 재검토에서 추가 수정 사항이 없음을 확인했다.

## 35. 2D·3D 공통 정차 제한과 통행 제한 면적 60%

- [x] §34의 진입 제한을 정차 제한으로 변경했다. 같은 칸에 같은 진영 두 함대 또는 양 진영 한 함대씩 머물 수 있다. 이동 중인 함대는 두 함대가 정차한 칸을 함께 통과하고 중간 경유점도 계속 지나간다. [2D 통과](evidence/red-cliffs-3d-map-port/hex-transit-dwell/01-transit-through-occupied-hex.png)
- [x] 목적지가 차면 접근 칸의 남은 자리에서 대기한다. 접근 칸도 찼으면 실제로 도달할 수 있는 빈 칸에 정차하고, 원래 목적지가 비었을 때 재출발한다. 정지·방향 전환 명령을 수용 한도로 거부해도 기존 지휘권과 이동 경로를 유지한다.
- [x] 3D에서도 같은 전장 격자와 정차 규칙을 적용한다. 3D는 헥사 선을 표시하지 않으며, 시점 전환 시 대기 위치와 목적지가 이어진다. [3D 통과](evidence/red-cliffs-3d-map-port/hex-transit-dwell/02-3d-occupied-hex-transit.png)
- [x] 양쪽 시점에 사용하는 통행 제한 다각형의 면적을 전체 전장의 60.05%로 조정했다. 십자 항행 통로, 시작 배치와 기존에 검증한 직선 항로 세 곳을 Godot에서 다시 확인했다. [제한 구역 지도](evidence/red-cliffs-3d-map-port/hex-transit-dwell/00-density-overview.png)
- [x] 아스트라 의견에 따라 접근 칸 대기, 목적지 재시도 시점, 위임 보존, 진형 재배치를 보완했다. 재검토에서 승인을 받았다.

## 36. 2D 성계 탐지와 교전 거리 고정

- [x] 2D 성계에서 일반 탐지 2칸, 탐지 지원 함선·스킬 3칸, 모든 무기 사거리 1칸을 항상 적용한다. `헥사 선 표시`는 격자 선의 표시만 바꾼다. 3D 전환 시 3D 교전 규칙을 적용한다.
- [x] 마지막 접촉 좌표가 한 칸 안에 남아 있어도 적 함대의 실제 위치가 두 칸 이상 떨어지면 2D에서 무기를 발사할 수 없다.
- [x] Godot 헤드리스 경로 검사 170개를 통과했다. 줌 변경·F8·헥사 선 숨기기 뒤의 거리 판정과 3D 전환을 검사했다. 아스트라가 사용자의 녹화본과 수정 코드를 검토했다. [헥사 선을 숨긴 2D 탐지·공격 범위](evidence/red-cliffs-3d-map-port/hex-transit-dwell/03-2d-ranges-with-grid-hidden.png)

## 37. 동오 Blender R6 전투 모델

- [x] `(DONE) 동오 함선 디자인 재작업`의 Blender R6 GLB 8종을 적벽대전 3D의 기존 동오 함종 슬롯에 적용했다. 전열함·포격함·공성함·보급함·전자전함·요격함·강습모함·고속정이다. 각 런타임 GLB가 해당 원본과 일치함을 해시로 확인했다.
- [x] Godot에서 8종의 메시와 금속 표면 텍스처를 확인했다. 3D 전투의 주유 함대에서 선체 방향과 선미 추진 효과를 확인했다. [함종별 8종](evidence/red-cliffs-3d-map-port/wu-r6-models/01-dongwu-r6-eight-runtime-hulls.png) · [전투 화면](evidence/red-cliffs-3d-map-port/wu-r6-models/02-dongwu-battle.png)

## 38. 홈 메뉴 정리

- [x] 실제 게임 홈에는 **적벽대전 3D**와 **설정** 두 항목을 표시한다. Godot에서 3D 전투 진입·재진입, 홈 복귀, 설정 열기·닫기를 확인했다. [홈 화면](evidence/red-cliffs-3d-map-port/home-two-menu/home.png)

## 39. 2D 전투 녹화 검토 반영

- [x] 축소 화면에서 밀집한 확인 적 함대는 수량 라벨로 묶는다. 확대하거나 표식 위에 커서를 올리면 개별 이름을 표시한다. 선택 함대명과 사거리 문구에 배치 우선순위를 준다. [밀집 라벨](evidence/red-cliffs-3d-map-port/video-review-ui/01-compact-enemy-labels.png)
- [x] 선택 함대에 초점을 맞출 때 상단 조작부와 하단 지휘관 패널 사이를 기준으로 삼는다. 최대 축소 상태에서 패널에 가려진 선택 함대는 보조 표식으로 표시한다. [카메라 초점](evidence/red-cliffs-3d-map-port/video-review-ui/02-hud-safe-focus.png)
- [x] 승인된 이동은 목적지 펄스와 청록색 점선으로 표시한다. 도착 방향을 지정하면 별도의 금색 화살표가 나타난다. [이동과 방향](evidence/red-cliffs-3d-map-port/video-review-ui/03-move-path-and-heading.png)
- [x] 발사점과 명중 지점에 서로 다른 표식을 추가했다. 항복 후에도 함대 카드에 사령관 이름과 항복 상태를 표시한다. [발사와 피격](evidence/red-cliffs-3d-map-port/video-review-ui/04-launch-and-impact.png) · [항복 카드](evidence/red-cliffs-3d-map-port/video-review-ui/05-surrender-card.png)
- [x] 아스트라 검토에서 발견한 군집 라벨의 호버 위치 불일치를 보완했다. 실제 라벨 배치와 호버 판정은 같은 화면 영역을 사용한다. Godot 경로 검사 187개를 통과했고, 창 모드에서 군집 라벨 위에 마우스를 올렸을 때 개별 함대명이 펼쳐지는 화면을 확인했다. [개별 함대명 표시](evidence/red-cliffs-3d-map-port/video-review-ui/06-enemy-labels-hover.png)
