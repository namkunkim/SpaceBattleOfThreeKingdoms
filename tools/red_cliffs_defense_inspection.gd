extends SceneTree

const DEFENSE := preload("res://scenes/RedCliffsDefenseBattle.tscn")

class FrozenClock extends TickClock:
	func advance(_real_s: float) -> int:
		return 0

class InspectionBattle extends "res://scripts/red_cliffs_defense_battle.gd":
	func _process(delta: float) -> void:
		if not clock is FrozenClock:
			clock = FrozenClock.new()
			_sim_acc_clock = FrozenClock.new()
		super._process(delta)

	func issue(_command: Dictionary) -> void:
		pass

func _initialize() -> void:
	_open.call_deferred()

func _open() -> void:
	var battle := DEFENSE.instantiate()
	battle.set_script(InspectionBattle)
	root.add_child(battle)
	current_scene = battle
	if battle.sim == null:
		push_error("Inspection scene failed to initialize.")
		quit(1)
		return
	battle.clock = FrozenClock.new()
	battle._sim_acc_clock = FrozenClock.new()
	var result: Dictionary = battle.presentation.hud.begin_battle()
	if not result.ok:
		push_error("Inspection scene failed to start.")
		quit(1)
		return
	battle.show_sector_extent()
	root.title = "적벽 지도 확인 · 교전 및 AI OFF"
	var initial := int(battle.sim.st.tick)
	print("INSPECTION_READY tick=", initial)
	await create_timer(2.0).timeout
	if not is_instance_valid(battle):
		return
	if battle.sim.st.tick != initial:
		push_error("Unexpected simulation tick in inspection mode.")
		quit(1)
		return
	print("INSPECTION_FROZEN tick=", battle.sim.st.tick, " 2D/3D camera available")
	if OS.get_cmdline_user_args().has("--verify"):
		quit(0)