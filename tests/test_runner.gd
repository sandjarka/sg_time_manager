extends Node
## Native scene entry point for the standalone Time Manager fixture.

#region Constants
const CLOCK_SCRIPT = preload("res://addons/sg_time_manager/core/time_manager.gd")
const CLOCK_PATH: String = "res://addons/sg_time_manager/core/time_manager.gd"
const AUTOLOAD_KEY: String = "autoload/TimeManager"
const OWNERSHIP_KEY: String = "time_manager/plugin/owned_autoload_entry"
const WATCHDOG_SECONDS: float = 45.0
const PERFORMANCE_WATCHDOG_SECONDS: float = 900.0
const PERFORMANCE_WARMUPS: int = 3
const PERFORMANCE_TRIALS: int = 10
const PERFORMANCE_DRAIN_SLICE_USEC: int = 50_000
const HASH_MODULUS: int = 2_147_483_647
const SECOND: int = CLOCK_SCRIPT.USEC_PER_SECOND
const HOUR: int = CLOCK_SCRIPT.USEC_PER_HOUR
const DAY: int = CLOCK_SCRIPT.USEC_PER_DAY
const FRAME_TOLERANCE_USEC: int = 100
#endregion

#region Private Properties
var _clock: CLOCK_SCRIPT
var _case_id: String = "HARNESS"
var _case_passed: int = 0
var _case_failed: int = 0
var _passed: int = 0
var _failed: int = 0
var _tick_count: int = 0
var _change_count: int = 0
var _saved_tree_paused: bool = false
var _saved_time_scale: float = 1.0
#endregion

#region Lifecycle
func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	_saved_tree_paused = get_tree().paused
	_saved_time_scale = Engine.time_scale
	var timeout: float = PERFORMANCE_WATCHDOG_SECONDS if _performance_requested() else WATCHDOG_SECONDS
	get_tree().create_timer(timeout, true, false, true).timeout.connect(_on_timeout)
	_run.call_deferred()


func _run() -> void:
	_clock = get_node_or_null("/root/TimeManager") as CLOCK_SCRIPT
	if _performance_requested():
		print("Time Manager | performance mode")
		_print_performance_environment()
		if _clock == null:
			_expect_equal(false, true, "benchmark fixture requires the TimeManager Autoload")
			_report_case()
		elif OS.get_cmdline_user_args().has("--gpu"):
			await _run_case("P04", _benchmark_sky)
		else:
			await _run_case("P01", _benchmark_schedule)
			await _run_case("P02", _benchmark_backlog)
			await _run_case("P03", _benchmark_lamps)
			print("Time Manager | P04 | pending GPU run, use -- --performance --gpu in a desktop renderer")
		_finish()
		return

	print("Time Manager | functional mode")
	await _run_case("H01", _test_fixture)
	if _clock == null:
		_finish()
		return

	_clock.time_changed.connect(_record_clock_change)
	await _run_case("C01", _test_constant_carry)
	await _run_case("C02", _test_clock_controls)
	await _run_case("C03", _test_clock_bounds)
	await _run_case("C04", _test_day_night_partitions)
	await _run_case("C05", _test_real_time_sampling)
	await _run_case("C06", _test_invalid_clock_inputs)
	await _run_case("H02", _test_unnotified_stall)
	await _run_case("CAL01", _test_gregorian_calendar)
	await _run_case("CAL02", _test_custom_calendar)
	await _run_case("A01", _test_clock_convenience)
	await _run_case("A02", _test_adjustable_day_window)
	await _run_case("A03", _test_day_phases)
	await _run_case("A04", _test_complete_clock_snapshot)
	await _run_case("A05", _test_scheduler_convenience)
	await _run_case("L01", _test_clock_and_scheduler_reentry)
	await _run_case("L02", _test_visual_source_lifecycle)
	await _run_case("L03", _test_demo_pooling)
	await _run_case("S01", _test_scheduler_ties)
	await _run_case("S02", _test_scheduler_skip_policies)
	await _run_case("S03", _test_scheduler_rewind)
	await _run_case("S04", _test_scheduler_reentrancy)
	await _run_case("S05", _test_scheduler_pause)
	await _run_case("S06", _test_scheduler_cap)
	await _run_case("R01", _test_restore_commit)
	await _run_case("R02", _test_restore_cancel)
	await _run_case("R03", _test_rejected_scheduler_snapshot)
	await _run_case("R04", _test_exact_scheduler_snapshot)
	await _run_case("R05", _test_clock_only_restore)
	await _run_case("V01", _test_independent_worlds)
	await _run_case("V02", _test_replaced_visual_resources)
	await _run_case("V03", _test_lighting_profile)
	await _run_case("V04", _test_sun_and_moon)
	await _run_case("V05", _test_visual_samples_and_exposure)
	await _run_case("V06", _test_star_composition)
	await _run_case("V07", _test_lamp_hysteresis)
	await _run_case("V08", _test_preview_runtime_isolation)
	_finish()


func _performance_requested() -> bool:
	return OS.get_cmdline_user_args().has("--performance")


func _run_case(id: String, test: Callable) -> void:
	_case_id = id
	_case_passed = 0
	_case_failed = 0
	_saved_tree_paused = get_tree().paused
	_saved_time_scale = Engine.time_scale
	_disable_automatic_advance()
	await test.call()
	_restore_test_environment()
	_report_case()


func _disable_automatic_advance() -> void:
	if _clock != null:
		_expect_equal(_clock.set_automatic_advance(false), OK, "disable automatic advancement")


func _restore_test_environment() -> void:
	_disable_automatic_advance()
	get_tree().paused = _saved_tree_paused
	Engine.time_scale = _saved_time_scale


func _on_timeout() -> void:
	_expect_equal(false, true, "watchdog expired")
	_restore_test_environment()
	_report_case()
	_finish()


func _finish() -> void:
	print("Time Manager | total | %d passed, %d failed" % [_passed, _failed])
	get_tree().quit(0 if _failed == 0 else 1)


func _report_case() -> void:
	print("Time Manager | %s | %d passed, %d failed" % [_case_id, _case_passed, _case_failed])


func _expect_equal(actual: Variant, expected: Variant, label: String) -> void:
	if actual == expected:
		_case_passed += 1
		_passed += 1
	else:
		_case_failed += 1
		_failed += 1
		push_error("%s | %s | expected %s, got %s" % [_case_id, label, str(expected), str(actual)])
#endregion

#region Host fixture
func _test_fixture() -> void:
	_expect_equal(_clock != null, true, "expected the TimeManager Autoload at /root/TimeManager")
	var active_entry: Variant = ProjectSettings.get_setting(AUTOLOAD_KEY, null)
	var managed_entry: Variant = ProjectSettings.get_setting(OWNERSHIP_KEY, null)
	_expect_equal(_singleton_path(active_entry), CLOCK_PATH, "active Autoload script")
	_expect_equal(_singleton_path(managed_entry), CLOCK_PATH, "persisted ownership marker")

	var script_uid: int = ResourceLoader.get_resource_uid(CLOCK_PATH)
	_expect_equal(ResourceUID.has_id(script_uid), true, "clock script UID is registered")
	if ResourceUID.has_id(script_uid):
		_expect_equal(ResourceUID.get_id_path(script_uid), CLOCK_PATH, "clock script UID path")

	for demo_name: String in ["clock_demo", "day_night_demo", "integration_demo"]:
		var scene_path: String = "res://demo/%s.tscn" % demo_name
		_expect_equal(ResourceLoader.exists(scene_path, "PackedScene"), true, scene_path)


func _singleton_path(raw_entry: Variant) -> String:
	if not raw_entry is String:
		return ""
	var entry: String = raw_entry
	if not entry.begins_with("*"):
		return ""
	var path: String = entry.substr(1)
	if path.begins_with("uid://"):
		var uid: int = ResourceUID.text_to_id(path)
		if not ResourceUID.has_id(uid):
			return ""
		path = ResourceUID.get_id_path(uid)
	return path.simplify_path()
#endregion

#region Clock
func _reset_clock(hour: int = 8) -> void:
	var settings := TimeSettings.new()
	settings.start_hour = hour
	settings.automatic_advance = false
	_expect_equal(_clock.start_new_game(settings), OK, "start a controlled session")


func _record_clock_change(
		_previous: int, _current: int, reason: CLOCK_SCRIPT.ChangeReason) -> void:
	_change_count += 1
	if reason == CLOCK_SCRIPT.ChangeReason.TICK:
		_tick_count += 1


func _test_constant_carry() -> void:
	_reset_clock(0)
	var timeline: Array[Array] = []
	var speed_changes: Array[float] = []
	var record_timeline := func(previous: int, current: int, reason: CLOCK_SCRIPT.ChangeReason) -> void:
		timeline.append([previous, current, reason])
	var record_speed := func(speed: float) -> void: speed_changes.append(speed)
	_clock.time_changed.connect(record_timeline)
	_clock.speed_multiplier_changed.connect(record_speed)

	_expect_equal(_clock.set_speed_multiplier(0.5), OK, "set half speed")
	_expect_equal(_clock._advance_real_usec(1), OK, "first half microsecond")
	_expect_equal(_clock.get_instant_usec(), 0, "carry is below one whole microsecond")
	_expect_equal(timeline.size(), 0, "no tick on a fractional-only step")
	_expect_equal(_clock._advance_real_usec(1), OK, "second half microsecond")
	_expect_equal(timeline, [[0, 1, CLOCK_SCRIPT.ChangeReason.TICK]], "one tick from accumulated carry")

	_expect_equal(_clock.set_speed_multiplier(0.0), OK, "set zero speed")
	_expect_equal(_clock._advance_real_usec(100), OK, "zero-speed step")
	_expect_equal(_clock.get_instant_usec(), 1, "zero speed preserves the instant")
	_expect_equal(timeline.size(), 1, "zero speed does not publish a tick")
	_expect_equal(_clock.set_speed_multiplier(2.0), OK, "set double speed")
	_expect_equal(_clock._advance_real_usec(3), OK, "three real microseconds at double speed")
	_expect_equal(_clock.get_instant_usec(), 7, "double-speed result")
	_expect_equal(_clock.advance_seconds(0.0000005), OK, "first explicit fractional advance")
	_expect_equal(timeline.size(), 2, "explicit fraction does not publish a skip by itself")
	_expect_equal(_clock.advance_seconds(0.0000005), OK, "second explicit fractional advance")
	_expect_equal(timeline, [
		[0, 1, CLOCK_SCRIPT.ChangeReason.TICK],
		[1, 7, CLOCK_SCRIPT.ChangeReason.TICK],
		[7, 8, CLOCK_SCRIPT.ChangeReason.SKIP],
	], "complete timeline at eight microseconds")
	_expect_equal(_clock.get_instant_usec(), 8, "final controlled instant")
	_expect_equal(speed_changes, [0.5, 0.0, 2.0], "one signal per actual speed change")

	_clock.time_changed.disconnect(record_timeline)
	_clock.speed_multiplier_changed.disconnect(record_speed)


func _test_clock_controls() -> void:
	_reset_clock()
	_expect_equal(_clock.get_day_number(), 1, "startup day")
	_expect_equal(_clock.get_formatted_time(), "08:00", "startup time")
	_expect_equal(_clock.set_automatic_advance(true), OK, "allow automatic advance before pause")

	var events: Array[String] = []
	var reasons: Array[int] = []
	var record_time := func(_previous: int, _current: int, reason: CLOCK_SCRIPT.ChangeReason) -> void:
		events.append("time")
		reasons.append(reason)
	var record_day := func(day: int) -> void: events.append("day %d" % day)
	var record_hour := func(hour: int) -> void: events.append("hour %d" % hour)
	var record_minute := func(hour: int, minute: int) -> void:
		events.append("minute %02d:%02d" % [hour, minute])
	var record_pause := func(paused: bool) -> void: events.append("pause" if paused else "resume")
	var record_auto := func(enabled: bool) -> void: events.append("auto=%s" % str(enabled))
	_clock.time_changed.connect(record_time)
	_clock.day_changed.connect(record_day)
	_clock.hour_changed.connect(record_hour)
	_clock.minute_changed.connect(record_minute)
	_clock.pause_changed.connect(record_pause)
	_clock.automatic_advance_changed.connect(record_auto)

	_expect_equal(_clock.pause(), OK, "pause")
	_expect_equal(_clock.pause(), OK, "repeat pause")
	_expect_equal(_clock.is_paused(), true, "manual pause flag")
	_expect_equal(_clock.is_running(), false, "paused clock stays idle")
	_expect_equal(_clock.set_time_of_day(7, 30, 1), OK, "manual SET while paused")
	_expect_equal(_clock.get_formatted_time(), "07:30", "24-hour format")
	_expect_equal(_clock.get_second(), 1, "SET retained seconds")
	_expect_equal(_clock.resume(), OK, "resume")
	_expect_equal(_clock.resume(), OK, "repeat resume")
	_expect_equal(_clock.set_automatic_advance(false), OK, "switch to external authority")
	_expect_equal(_clock.skip_to_hour(7, 30), OK, "strict next 07:30")
	_expect_equal(_clock.get_day_number(), 2, "SKIP moved to next day")
	_expect_equal(_clock.get_second(), 0, "SKIP lands at the start of the minute")
	_expect_equal(_clock.is_paused(), false, "resumed manual pause flag")
	_expect_equal(_clock.is_automatic_advance_enabled(), false, "external authority remains active")
	_expect_equal(reasons, [CLOCK_SCRIPT.ChangeReason.SET, CLOCK_SCRIPT.ChangeReason.SKIP],
		"manual changes are SET followed by SKIP")
	_expect_equal(events, [
		"pause", "time", "hour 7", "minute 07:30", "resume", "auto=false",
		"time", "day 2", "hour 7", "minute 07:30",
	], "control changes and aggregate signal order")

	_clock.time_changed.disconnect(record_time)
	_clock.day_changed.disconnect(record_day)
	_clock.hour_changed.disconnect(record_hour)
	_clock.minute_changed.disconnect(record_minute)
	_clock.pause_changed.disconnect(record_pause)
	_clock.automatic_advance_changed.disconnect(record_auto)


func _test_real_time_sampling() -> void:
	_reset_clock()
	get_tree().paused = false
	Engine.time_scale = 0.1
	_expect_equal(_clock.set_automatic_advance(true), OK, "enable automatic advance")
	await _expect_live_window("time scale 0.1")
	Engine.time_scale = 4.0
	await _expect_live_window("time scale 4")

	_expect_equal(_clock.pause(), OK, "manual pause")
	await _expect_stopped_window("manual pause")
	_expect_equal(_clock.resume(), OK, "manual resume")
	await _expect_live_window("manual resume")

	get_tree().paused = true
	await _expect_stopped_window("SceneTree pause")
	get_tree().paused = false
	var resumed_instant: int = _clock.get_instant_usec()
	await get_tree().process_frame
	_expect_equal(_clock.get_instant_usec(), resumed_instant, "first unpaused sample rebases")
	await _expect_live_window("SceneTree resume")

	_expect_equal(_clock.set_automatic_advance(false), OK, "disable automatic advancement")
	await _expect_stopped_window("automatic advancement disabled")
	_expect_equal(_clock.set_automatic_advance(true), OK, "re-enable automatic advancement")
	await _expect_live_window("automatic advancement enabled")

	_clock.notification(NOTIFICATION_APPLICATION_PAUSED)
	await _expect_stopped_window("application pause")
	_clock.notification(NOTIFICATION_APPLICATION_RESUMED)
	await _expect_live_window("application resume")


func _expect_live_window(label: String) -> void:
	var start_usec: int = Time.get_ticks_usec()
	var start_instant: int = _clock.get_instant_usec()
	var ticks: int = _tick_count
	await get_tree().process_frame
	var frame_usec: int = Time.get_ticks_usec()
	await get_tree().process_frame
	var end_usec: int = Time.get_ticks_usec()
	var advanced: int = _clock.get_instant_usec() - start_instant
	var elapsed: int = end_usec - start_usec
	var tolerance: int = maxi(frame_usec - start_usec, end_usec - frame_usec) + FRAME_TOLERANCE_USEC
	_expect_equal(advanced > 0 and _tick_count > ticks, true, "%s publishes real-time ticks" % label)
	_expect_equal(absi(advanced - elapsed) <= tolerance,
		true, "%s remains within the monotonic interval" % label)


func _expect_stopped_window(label: String) -> void:
	var instant: int = _clock.get_instant_usec()
	var ticks: int = _tick_count
	await get_tree().process_frame
	await get_tree().process_frame
	await get_tree().create_timer(0.03, true, false, true).timeout
	_expect_equal(_clock.get_instant_usec(), instant, "%s preserves the instant" % label)
	_expect_equal(_tick_count, ticks, "%s publishes no ticks" % label)
#endregion

#region Calendar
func _test_gregorian_calendar() -> void:
	_reset_clock(0)
	_expect_equal([GameCalendar.DAY_USEC, GameCalendar.MINUTE_USEC, GameCalendar.MAX_INSTANT],
		[DAY, CLOCK_SCRIPT.USEC_PER_MINUTE, CLOCK_SCRIPT.MAX_INSTANT_USEC], "calendar public unit aliases follow the clock")
	var changes: int = _change_count
	var snapshot: Dictionary[String, Variant] = _clock.get_state()
	var calendar := GameCalendar.new()
	_expect_equal(calendar.validate(), OK, "default calendar is valid")
	var leap_usec: int = calendar.date_to_instant_usec(2000, 2, 29)
	_expect_equal(leap_usec, 59 * CLOCK_SCRIPT.USEC_PER_DAY, "2000 leap day timestamp")
	_expect_equal(_civil_fields(calendar.get_local_date(leap_usec)), [2000, 2, 29, 1],
		"leap day round-trip and Monday-zero weekday")

	var century := GameCalendar.new()
	century.epoch_year = 1900
	_expect_equal(century.date_to_instant_usec(1900, 2, 29), -1, "1900 was not a leap year")

	var last_of_year: int = calendar.date_to_instant_usec(2000, 12, 31)
	_expect_equal(_civil_fields(calendar.get_local_date(last_of_year)), [2000, 12, 31, 6],
		"last day of 2000")
	_expect_equal(_civil_fields(calendar.get_local_date(last_of_year + CLOCK_SCRIPT.USEC_PER_DAY)),
		[2001, 1, 1, 0], "first day of 2001")
	var last_civil: int = calendar.date_to_instant_usec(9999, 12, 31)
	_expect_equal(_civil_fields(calendar.get_local_date(last_civil)), [9999, 12, 31, 4],
		"last supported civil day")
	_expect_equal(calendar.get_local_date(last_civil + CLOCK_SCRIPT.USEC_PER_DAY), {},
		"day beyond civil range")

	var offset_date: Dictionary[String, Variant] = calendar.get_local_date(0, -60)
	_expect_equal(_civil_fields(offset_date), [1999, 12, 31, 4], "regional civil date at epoch")
	_expect_equal(offset_date.get("usec_of_day"), 23 * CLOCK_SCRIPT.USEC_PER_HOUR,
		"regional civil time at epoch")
	_expect_equal(GameCalendar.get_local_time(0, -60), {
		"local_day_number": 0, "usec_of_day": 23 * CLOCK_SCRIPT.USEC_PER_HOUR,
	}, "static regional time at epoch")
	_expect_equal(calendar.epoch_year, 2000, "calendar epoch is unchanged by queries")
	_expect_equal(_clock.get_state(), snapshot, "calendar queries leave the clock state intact")
	_expect_equal(_change_count, changes, "calendar queries emit no clock changes")


func _test_custom_calendar() -> void:
	_reset_clock(0)
	var changes: int = _change_count
	var snapshot: Dictionary[String, Variant] = _clock.get_state()
	var calendar := GameCalendar.new()
	calendar.mode = GameCalendar.Mode.CUSTOM
	calendar.epoch_year = 1
	calendar.month_lengths = [2, 3]
	calendar.month_names = ["A", "B"]
	calendar.week_length = 5
	calendar.season_names = ["cold", "warm"]
	calendar.season_start_months = [1, 2]
	_expect_equal(calendar.validate(), OK, "custom calendar is valid")

	var first_week := [
		[1, 1, 1, 0, "A", "cold"],
		[1, 1, 2, 1, "A", "cold"],
		[1, 2, 1, 2, "B", "warm"],
		[1, 2, 2, 3, "B", "warm"],
		[1, 2, 3, 4, "B", "warm"],
		[2, 1, 1, 0, "A", "cold"],
	]
	for day: int in range(first_week.size()):
		var date: Dictionary[String, Variant] = calendar.get_local_date(day * CLOCK_SCRIPT.USEC_PER_DAY)
		var fields: Array[Variant] = _civil_fields(date)
		fields.append(date.get("month_name"))
		fields.append(date.get("season"))
		_expect_equal(fields, first_week[day], "custom day %d" % (day + 1))

	_expect_equal(calendar.get_local_date(0, -1440), {}, "civil day before the custom epoch")
	_expect_equal(GameCalendar.get_local_time(0, -1440), {"local_day_number": 0, "usec_of_day": 0},
		"regional time at the same instant remains valid")
	var offset_usec: int = calendar.date_to_instant_usec(1, 2, 1, 360)
	_expect_equal(offset_usec, 2 * CLOCK_SCRIPT.USEC_PER_DAY - 6 * CLOCK_SCRIPT.USEC_PER_HOUR,
		"custom date conversion with +360 minute offset")
	_expect_equal(_civil_fields(calendar.get_local_date(offset_usec, 360)), [1, 2, 1, 2],
		"custom offset round-trip")

	calendar.month_names = ["A"]
	_expect_equal(calendar.validate(), ERR_INVALID_PARAMETER, "mismatched month name count")
	_expect_equal(calendar.get_local_date(0), {}, "invalid configuration cannot convert a date")
	_expect_equal(_clock.get_state(), snapshot, "custom calendar leaves the clock state intact")
	_expect_equal(_change_count, changes, "custom calendar emits no clock changes")


func _civil_fields(date: Dictionary[String, Variant]) -> Array[Variant]:
	return [date.get("year"), date.get("month"), date.get("day"), date.get("weekday_index")]
#endregion

#region Additional clock and host cases
func _test_clock_bounds() -> void:
	_reset_clock(0)
	var large: int = 1 << 54
	_expect_equal(_clock._advance_real_usec(large + 1), OK, "integral large step")
	_expect_equal(_clock.get_instant_usec(), large + 1, "preserve low bit above binary64 precision")
	_reset_clock(0)
	_clock._advance_real_usec(large)
	_clock._advance_real_usec(1)
	_expect_equal(_clock.get_instant_usec(), large + 1, "split preserves same instant")

	var limit: int = CLOCK_SCRIPT.MAX_INSTANT_USEC
	_clock.set_instant_usec(limit - 5)
	_expect_equal(_clock._advance_real_usec(5), OK, "advance exactly to upper bound")
	_clock.set_speed_multiplier(100.0)
	var before: Dictionary = _clock.get_state()
	var fraction: float = _clock._fraction_usec
	var changes: int = _change_count
	for elapsed: int in [1, -1, 0x7fffffffffffffff]:
		_expect_equal(_clock._advance_real_usec(elapsed), ERR_INVALID_PARAMETER, "reject bounded elapsed %d" % elapsed)
	_expect_equal(_clock.get_state(), before, "invalid advances preserve clock state")
	_expect_equal(_clock.get_instant_usec(), limit, "upper bound is representable")
	_expect_equal(_clock._fraction_usec, fraction, "invalid advances preserve carry")
	_expect_equal(_change_count, changes, "invalid advances publish nothing")


func _test_day_night_partitions() -> void:
	_reset_clock(0)
	_clock.set_rate_mode(TimeSettings.RateMode.DAY_NIGHT)
	_clock.set_time_of_day(5, 59, 24)
	_expect_equal(_clock._advance_real_usec(SECOND), OK, "mixed-rate dawn step")
	_expect_equal(_clock.get_instant_usec(), 6 * HOUR + 18 * SECOND, "dawn changes rate inside one step")
	_clock.set_time_of_day(23, 59, 59)
	var boundaries: Array[String] = []
	var day_changed := func(_day: int) -> void: boundaries.append("day")
	var hour_changed := func(_hour: int) -> void: boundaries.append("hour")
	var minute_changed := func(_hour: int, _minute: int) -> void: boundaries.append("minute")
	_clock.day_changed.connect(day_changed)
	_clock.hour_changed.connect(hour_changed)
	_clock.minute_changed.connect(minute_changed)
	_clock._advance_real_usec(SECOND)
	_expect_equal(boundaries, ["day", "hour", "minute"], "midnight boundary order")
	_clock.day_changed.disconnect(day_changed)
	_clock.hour_changed.disconnect(hour_changed)
	_clock.minute_changed.disconnect(minute_changed)

	_clock.set_instant_usec(8 * HOUR)
	_clock._advance_real_usec(1800 * SECOND)
	_expect_equal(_clock.get_instant_usec(), DAY + 8 * HOUR, "default real day period")
	_clock.set_instant_usec(5 * HOUR)
	for index: int in range(250):
		_clock._advance_real_usec(317_000)
	var short_partitioned: int = _clock.get_instant_usec()
	_clock.set_instant_usec(5 * HOUR)
	_clock._advance_real_usec(250 * 317_000)
	_expect_equal(absi(short_partitioned - _clock.get_instant_usec()) <= 2, true,
		"ordinary default-rate partitions stay within two microseconds")

	var day_minutes: float = 17.0
	var night_minutes: float = 29.0
	_clock.set_rate_mode(TimeSettings.RateMode.DAY_NIGHT, day_minutes, night_minutes)
	var initial: int = 8 * HOUR + 137
	_clock.set_instant_usec(initial)
	var rng := RandomNumberGenerator.new()
	rng.seed = 414
	var steps: int = 100_000
	var total: int = 0
	for index: int in range(steps):
		var elapsed: int = rng.randi_range(1, 2 * SECOND)
		total += elapsed
		_clock._advance_real_usec(elapsed)
	var partitioned: int = _clock.get_instant_usec()
	var fraction: float = _clock._fraction_usec
	_clock.set_instant_usec(initial)
	_clock._advance_real_usec(total)

	var real_day: float = day_minutes * 60.0 * float(SECOND)
	var real_night: float = night_minutes * 60.0 * float(SECOND)
	var day_rate: float = float(12 * HOUR) / real_day
	var night_rate: float = float(12 * HOUR) / real_night
	var period: float = real_day + real_night
	var since_dawn: float = float(initial - 6 * HOUR) / day_rate + float(total)
	var cycles: int = int(floor(since_dawn / period))
	var real_position: float = fposmod(since_dawn, period)
	var game_position: float = real_position * day_rate if real_position < real_day else (
		float(12 * HOUR) + (real_position - real_day) * night_rate)
	var reference: float = float(cycles * DAY + 6 * HOUR) + game_position
	var bound: float = maxf(2.0, ceil(64.0 * pow(2.0, -52.0) * (
		maxf(day_rate, night_rate) * float(total) + float(DAY) * float(steps + 1))))
	print("Time Manager | C04 | %d elapsed us, %d steps, partitioned %d + %.9f, single %d + %.9f, bound %.1f us" % [
		total, steps, partitioned, fraction, _clock.get_instant_usec(), _clock._fraction_usec, bound,
	])
	_expect_equal(absf(float(partitioned) + fraction - reference) <= bound, true, "partitioned stress meets analytical bound")
	_expect_equal(absf(float(_clock.get_instant_usec()) + _clock._fraction_usec - reference) <= bound, true,
		"single stress step meets analytical bound")


func _test_invalid_clock_inputs() -> void:
	_reset_clock(0)
	var before: Dictionary = _clock.get_state()
	var changes: int = _change_count
	for number: float in [NAN, INF, -INF, -1.0]:
		_expect_equal(_clock.set_speed_multiplier(number), ERR_INVALID_PARAMETER, "reject invalid speed")
		_expect_equal(_clock.advance_seconds(number), ERR_INVALID_PARAMETER, "reject invalid game advancement")
		_expect_equal(_clock.set_rate_mode(TimeSettings.RateMode.DAY_NIGHT, 20.0, number), ERR_INVALID_PARAMETER,
			"reject invalid rate duration")
	var settings := TimeSettings.new()
	settings.start_day = 0
	_expect_equal(_clock.start_new_game(settings), ERR_INVALID_PARAMETER, "reject invalid start day")
	_expect_equal(_clock.get_state(), before, "invalid controls preserve snapshot")
	_expect_equal(_change_count, changes, "invalid controls publish no time change")

	_clock.set_instant_usec(CLOCK_SCRIPT.MAX_INSTANT_USEC)
	changes = _change_count
	var pauses: Array[bool] = []
	var record_pause := func(paused: bool) -> void: pauses.append(paused)
	_clock.pause_changed.connect(record_pause)
	_clock.set_automatic_advance(true)
	await get_tree().process_frame
	await get_tree().create_timer(0.03, true, false, true).timeout
	await get_tree().process_frame
	await get_tree().process_frame
	_expect_equal(pauses, [true], "automatic range limit pauses once")
	_expect_equal(_clock.get_instant_usec(), CLOCK_SCRIPT.MAX_INSTANT_USEC, "automatic limit preserves upper bound")
	_expect_equal(_change_count, changes, "automatic limit emits no clock movement")
	_clock.pause_changed.disconnect(record_pause)


func _test_unnotified_stall() -> void:
	_reset_clock(0)
	_clock.notification(NOTIFICATION_APPLICATION_PAUSED)
	_clock.notification(NOTIFICATION_APPLICATION_RESUMED)
	_expect_equal(_clock.get_instant_usec(), 0, "notifications rebase without advancing")
	_expect_equal(_clock._advance_real_usec(3 * HOUR), OK, "unnotified monotonic stall integrates elapsed")
	_expect_equal(_clock.get_instant_usec(), 3 * HOUR, "unnotified stall follows ordinary rate policy")
#endregion

#region Scheduler fixture and lifecycle
func _add_scheduler(log: Array) -> TimeScheduler:
	var scheduler := TimeScheduler.new()
	scheduler.max_deliveries_per_frame = 0
	scheduler.occurrence_due.connect(func(id: StringName, first: int, last: int, count: int) -> void:
		log.append([id, first, last, count])
	)
	add_child(scheduler)
	return scheduler


func _register_each_second(scheduler: TimeScheduler, id: StringName, rewind: bool = false,
		policy: TimeScheduler.SkipPolicy = TimeScheduler.SkipPolicy.DELIVER_ALL) -> void:
	_expect_equal(scheduler.register_event(id, SECOND, SECOND, policy, rewind), OK, "register %s" % id)


func _entry(id: StringName, stamp: int) -> Array:
	return [id, stamp, stamp, 1]


func _test_clock_and_scheduler_reentry() -> void:
	_reset_clock(0)
	var log: Array = []
	var scheduler: TimeScheduler = _add_scheduler(log)
	_register_each_second(scheduler, &"A")
	await get_tree().process_frame
	_clock.advance_seconds(1.0)
	_expect_equal(scheduler.deliver_pending(), 1, "first attached crossing")

	var root: Window = get_tree().root
	root.remove_child(_clock)
	_expect_equal(_clock.get_instant_usec(), SECOND, "detachment preserves clock")
	_expect_equal(scheduler.deliver_pending(), 0, "scheduler parks when source exits")
	_clock.request_ready()
	root.add_child(_clock)
	await get_tree().process_frame
	_clock.advance_seconds(1.0)
	_expect_equal(scheduler.deliver_pending(), 1, "same clock reattaches once")
	var parent := Node.new()
	add_child(parent)
	scheduler.reparent(parent)
	scheduler.request_ready()
	parent.remove_child(scheduler)
	parent.add_child(scheduler)
	await get_tree().process_frame
	_clock.advance_seconds(1.0)
	_expect_equal(scheduler.deliver_pending(), 1, "scheduler survives reparent and repeated entry")
	_expect_equal(log, [_entry(&"A", SECOND), _entry(&"A", 2 * SECOND), _entry(&"A", 3 * SECOND)],
		"one occurrence per crossing across attachment changes")
	parent.free()


func _test_demo_pooling() -> void:
	var long_log: Array = []
	var long_lived: TimeScheduler = _add_scheduler(long_log)
	long_lived.register_event(&"observer", 11 * HOUR + SECOND, DAY)
	var day_index: int = 0
	var sessions: Array[int] = []
	var record := func(_previous: int, current: int, reason: CLOCK_SCRIPT.ChangeReason) -> void:
		if reason == CLOCK_SCRIPT.ChangeReason.NEW_GAME:
			sessions.append(current)
	_clock.time_changed.connect(record)
	for demo_name: String in ["clock_demo", "day_night_demo", "integration_demo"]:
		var scene: PackedScene = load("res://demo/%s.tscn" % demo_name) as PackedScene
		_expect_equal(scene != null, true, "load %s" % demo_name)
		if scene == null:
			continue
		var demo: Node = scene.instantiate()
		add_child(demo)
		await get_tree().process_frame
		_clock.set_automatic_advance(false)
		remove_child(demo)
		day_index += 1
		var instant: int = day_index * DAY + 11 * HOUR
		_clock.set_instant_usec(instant)
		_clock.advance_seconds(1.0)
		_expect_equal(long_lived.deliver_pending(), 1, "%s detachment preserves the long-lived observer" % demo_name)
		_expect_equal((long_log.back() if not long_log.is_empty() else null), _entry(&"observer", instant + SECOND), "observer sees one detached-scene crossing")
		var count: int = sessions.size()
		add_child(demo)
		await get_tree().process_frame
		_expect_equal(sessions.size(), count, "%s pooling does not reset session" % demo_name)
		_expect_equal(_clock.get_hour(), 11, "%s pooling preserves clock" % demo_name)
		demo.free()
	_expect_equal(sessions.size(), 2, "clock and integration scenarios initialize once")
	_clock.time_changed.disconnect(record)
	long_lived.free()
#endregion

#region Extended clock and scheduling API
func _test_clock_convenience() -> void:
	var settings: TimeSettings = TimeSettings.new()
	settings.start_day = 3
	settings.start_hour = 8
	settings.start_minute = 1
	settings.start_paused = true
	settings.automatic_advance = false
	_expect_equal(_clock.start_new_game(settings), OK, "start paused with explicit bootstrap values")
	_clock.set_time_of_day(8, 1, 2)
	var initial: int = _clock.get_instant_usec()
	_expect_equal(_clock.get_formatted_time(), "08:01", "default format")
	_expect_equal(_clock.get_formatted_time(true), "08:01:02", "seconds format")
	_clock.set_speed_multiplier(2.5)
	_clock.set_day_night_boundaries(8.125, 17.0)
	var before: Dictionary = _clock.get_state()
	var changes: int = _change_count
	var view: TimeSettings = _clock.get_settings()
	var another_view: TimeSettings = _clock.get_settings()
	_expect_equal(view == another_view, false, "each settings query returns a distinct resource")
	_expect_equal([view.start_day, view.start_hour, view.start_minute], [3, 8, 1], "bootstrap provenance")
	_expect_equal([view.sunrise_hour, view.sunset_hour, view.speed_multiplier, view.start_paused],
		[8.125, 17.0, 2.5, true], "settings include effective controls")
	settings.start_day = 1
	view.sunrise_hour = 0.0
	view.start_hour = 1
	view.speed_multiplier = 9.0
	_expect_equal(_clock.get_settings().start_day, 3, "original resource edits leave bootstrap intact")
	_expect_equal(_clock.get_settings().start_hour, 8, "detached resource edits leave bootstrap intact")
	_expect_equal(_clock.get_state(), before, "detached settings cannot change active clock state")
	_expect_equal(_change_count, changes, "detached edits publish no time change")

	var log: Array[Array] = []
	var record_time := func(previous: int, current: int, reason: CLOCK_SCRIPT.ChangeReason) -> void:
		log.append([previous, current, reason])
	var record_day := func(day: int) -> void: log.append(["day", day])
	var record_hour := func(hour: int) -> void: log.append(["hour", hour])
	var record_minute := func(hour: int, minute: int) -> void: log.append(["minute", hour, minute])
	var record_phase := func(phase: CLOCK_SCRIPT.DayPhase) -> void: log.append(["phase", phase])
	_clock.time_changed.connect(record_time)
	_clock.day_changed.connect(record_day)
	_clock.hour_changed.connect(record_hour)
	_clock.minute_changed.connect(record_minute)
	_clock.day_phase_changed.connect(record_phase)
	var tiny_minutes: float = 0.0000005 / 60.0
	var cases: Array[Array] = [
		[_clock.advance_minutes, 2.5, 150.0],
		[_clock.advance_hours, 0.5, 1800.0],
		[_clock.advance_days, 0.25, 21600.0],
		[_clock.advance_minutes, tiny_minutes, tiny_minutes * 60.0],
	]
	for test_case: Array in cases:
		var advance: Callable = test_case[0]
		_clock.set_instant_usec(initial - 1)
		_clock.set_instant_usec(initial)
		log.clear()
		_expect_equal(advance.call(test_case[1]), OK, "advance by convenience unit while paused")
		var advanced: Dictionary = _clock.get_state()
		var signals: Array[Array] = log.duplicate()
		_clock.set_instant_usec(initial - 1)
		_clock.set_instant_usec(initial)
		log.clear()
		_expect_equal(_clock.advance_seconds(test_case[2]), OK, "advance equivalent seconds")
		_expect_equal(_clock.get_state(), advanced, "unit advancement preserves the same instant and carry")
		_expect_equal(log, signals, "unit advancement publishes the same ordered payloads")
	_clock.time_changed.disconnect(record_time)
	_clock.day_changed.disconnect(record_day)
	_clock.hour_changed.disconnect(record_hour)
	_clock.minute_changed.disconnect(record_minute)
	_clock.day_phase_changed.disconnect(record_phase)

	before = _clock.get_state()
	changes = _change_count
	for advance: Callable in [_clock.advance_minutes, _clock.advance_hours, _clock.advance_days]:
		_expect_equal(advance.call(0.0), OK, "zero unit advancement")
		for invalid: float in [-1.0, NAN, INF, 1.0e307]:
			_expect_equal(advance.call(invalid), ERR_INVALID_PARAMETER, "reject invalid or overflowing unit amount")
	_expect_equal(_clock.get_state(), before, "zero and invalid unit inputs preserve state")
	_expect_equal(_change_count, changes, "zero and invalid unit inputs publish no time change")


func _test_adjustable_day_window() -> void:
	_reset_clock()
	var boundaries: Array[Array] = []
	var record_boundary := func(sunrise: int, sunset: int) -> void: boundaries.append([sunrise, sunset])
	_clock.day_night_boundaries_changed.connect(record_boundary)
	_expect_equal(_clock.set_day_night_boundaries(8.0, 17.0), OK, "configure 08:00 to 17:00")
	_clock.set_rate_mode(TimeSettings.RateMode.DAY_NIGHT, 15.0, 30.0)
	_clock.set_time_of_day(7, 59, 30)
	_expect_equal(_clock._advance_real_usec(2 * SECOND), OK, "integrate across adjusted sunrise")
	_expect_equal(_clock.get_formatted_time(true), "08:00:36", "adjusted sunrise arithmetic")
	var initial: int = _clock.get_instant_usec()
	_expect_equal(_clock._advance_real_usec(2 * 45 * 60 * SECOND), OK, "two full asymmetric periods")
	_expect_equal(_clock.get_instant_usec(), initial + 2 * DAY, "full periods stay exact")
	_clock.set_time_of_day(7, 59, 30)
	var partition_start: int = _clock.get_instant_usec()
	for index: int in range(250):
		_clock._advance_real_usec(317_000)
	var partitioned: int = _clock.get_instant_usec()
	_clock.set_instant_usec(partition_start)
	_clock._advance_real_usec(250 * 317_000)
	_expect_equal(absi(partitioned - _clock.get_instant_usec()) <= 2, true,
		"asymmetric partitions stay within two microseconds")

	_expect_equal(_clock.set_day_night_boundaries(18.0, 6.0), OK, "configure wrapped window")
	_clock.set_rate_mode(TimeSettings.RateMode.DAY_NIGHT, 30.0, 10.0)
	_clock.set_speed_multiplier(2.0)
	_clock.set_time_of_day(5, 50)
	_expect_equal(_clock._advance_real_usec(25 * SECOND), OK, "integrate across adjusted sunset")
	_expect_equal(_clock.get_formatted_time(true), "06:30:00", "wrapped sunset arithmetic")
	_clock.set_time_of_day(18, 0)
	_expect_equal(_clock.is_day(), true, "sunrise enters day")
	_clock.set_time_of_day(0, 0)
	_expect_equal([_clock.is_day(), _clock.is_between_hours(18.0, 6.0)], [true, true], "wrapped day includes midnight")
	_expect_equal(_clock.is_between_hours(0.0, 24.0), false, "normalized-equal query is empty")
	_expect_equal(_clock.is_between_hours(NAN, 1.0), false, "nonfinite hour query is false")
	_clock.set_time_of_day(6, 0)
	_expect_equal([_clock.is_day(), _clock.is_night()], [false, true], "sunset enters night")
	_clock.pause()
	_clock.advance_seconds(0.0000005)
	initial = _clock.get_instant_usec()
	var carry: float = _clock._fraction_usec
	_expect_equal(_clock.set_day_night_boundaries(6.125, 24.0), OK, "configure a fractional hour and normalized midnight while paused")
	_expect_equal([_clock.get_sunrise_usec(), _clock.get_sunset_usec()], [6 * HOUR + 450 * SECOND, 0], "quantized boundaries")
	_expect_equal([_clock.get_instant_usec(), _clock._fraction_usec], [initial, carry], "boundary edit preserves instant and carry")
	var previous: Dictionary = _clock.get_state()
	_expect_equal(_clock.set_day_night_boundaries(6.125, 0.0), OK, "equal normalized pair is a no-op")
	_expect_equal(_clock.set_day_night_boundaries(0.0, 24.0), ERR_INVALID_PARAMETER, "coincident boundaries are invalid")
	_expect_equal(_clock.set_day_night_boundaries(6.0, NAN), ERR_INVALID_PARAMETER, "nonfinite boundary is invalid")
	var invalid: TimeSettings = _clock.get_settings()
	invalid.sunset_hour = invalid.sunrise_hour
	_expect_equal(_clock.start_new_game(invalid), ERR_INVALID_PARAMETER, "invalid bootstrap boundaries are rejected")
	_expect_equal(_clock.get_state(), previous, "invalid boundary inputs preserve state")
	_expect_equal(boundaries, [[8 * HOUR, 17 * HOUR], [18 * HOUR, 6 * HOUR], [6 * HOUR + 450 * SECOND, 0]],
		"one notification per changed normalized pair")
	_clock.day_night_boundaries_changed.disconnect(record_boundary)


func _test_day_phases() -> void:
	_reset_clock(0)
	_clock.set_time_of_day(5, 29, 59)
	var phases: Array[int] = [_clock.get_day_phase()]
	var order: Array[String] = []
	var busy: Array[int] = []
	var record_phase := func(phase: CLOCK_SCRIPT.DayPhase) -> void:
		phases.append(phase)
		order.append("phase")
		busy.append(_clock.advance_days(NAN))
	var record_boundary := func(_sunrise: int, _sunset: int) -> void: order.append("boundary")
	var record_time := func(_previous: int, _current: int, _reason: CLOCK_SCRIPT.ChangeReason) -> void: order.append("time")
	_clock.day_phase_changed.connect(record_phase)
	_clock.day_night_boundaries_changed.connect(record_boundary)
	_clock.time_changed.connect(record_time)
	_clock._advance_real_usec(SECOND)
	for endpoint: Array in [[6, 0], [12, 0], [16, 0], [18, 0], [18, 30]]:
		_clock.set_time_of_day(endpoint[0], endpoint[1])
	_expect_equal(phases, [CLOCK_SCRIPT.DayPhase.NIGHT, CLOCK_SCRIPT.DayPhase.DAWN,
		CLOCK_SCRIPT.DayPhase.MORNING, CLOCK_SCRIPT.DayPhase.AFTERNOON, CLOCK_SCRIPT.DayPhase.EVENING,
		CLOCK_SCRIPT.DayPhase.DUSK, CLOCK_SCRIPT.DayPhase.NIGHT], "default half-open phase endpoints")
	_expect_equal(order, ["time", "phase", "time", "phase", "time", "phase", "time", "phase", "time", "phase", "time", "phase"],
		"phase follows time on TICK and SET")
	order.clear()
	_expect_equal(_clock.advance_days(2.0), OK, "skip two full cycles")
	_expect_equal(order, ["time"], "unchanged endpoint phase emits nothing")
	order.clear()
	_clock.set_instant_usec(6 * HOUR)
	_expect_equal(order, ["time", "phase"], "backward SET emits only the final phase")
	_expect_equal(_clock.get_day_phase(), CLOCK_SCRIPT.DayPhase.MORNING, "backward SET final phase")
	order.clear()
	_clock.set_day_night_boundaries(8.0, 17.0)
	_expect_equal(order, ["boundary", "phase"], "boundary-only edit emits boundary then phase")
	_expect_equal(_clock.get_day_phase(), CLOCK_SCRIPT.DayPhase.NIGHT, "boundary edit changes endpoint classification")
	order.clear()
	_clock.set_day_night_boundaries(8.5, 17.0)
	_expect_equal(order, ["boundary"], "boundary edit within the same phase emits only boundary")
	_clock.pause()
	order.clear()
	_expect_equal(_clock.restore_state(_clock.get_state()), OK, "restore unchanged paused endpoint")
	_expect_equal(order, ["time", "phase"], "RESTORE publishes the endpoint phase once")
	order.clear()
	var settings: TimeSettings = _clock.get_settings()
	settings.start_hour = 6
	_expect_equal(_clock.start_new_game(settings), OK, "start new game at the same endpoint")
	_expect_equal(order, ["time", "phase"], "NEW_GAME publishes the endpoint phase once")
	_expect_equal(busy.count(ERR_BUSY), phases.size() - 1, "all phase callbacks guard writes with busy precedence")
	_clock.day_phase_changed.disconnect(record_phase)
	_clock.day_night_boundaries_changed.disconnect(record_boundary)
	_clock.time_changed.disconnect(record_time)


func _test_complete_clock_snapshot() -> void:
	var settings: TimeSettings = TimeSettings.new()
	settings.start_paused = true
	settings.rate_mode = TimeSettings.RateMode.DAY_NIGHT
	settings.day_duration_minutes = 15.25
	settings.night_duration_minutes = 29.5
	settings.sunrise_hour = 19.0
	settings.sunset_hour = 5.0
	settings.speed_multiplier = 4.125
	_expect_equal(_clock.start_new_game(settings), OK, "start clock with complete custom settings")
	var large: int = (1 << 53) + 17
	_clock.set_instant_usec(large)
	_clock.advance_seconds(0.000000123456789)
	var saved: Dictionary = _clock.get_state()
	var decoded: Dictionary = JSON.parse_string(JSON.stringify(saved, "", true, true))
	_reset_clock(9)
	_clock.advance_seconds(0.00000075)
	var current: Dictionary = _clock.get_state()
	var order: Array[String] = []
	var on_time := func(_previous: int, _current: int, _reason: CLOCK_SCRIPT.ChangeReason) -> void: order.append("time")
	var on_day := func(_day: int) -> void: order.append("day")
	var on_hour := func(_hour: int) -> void: order.append("hour")
	var on_minute := func(_hour: int, _minute: int) -> void: order.append("minute")
	var on_boundary := func(_sunrise: int, _sunset: int) -> void: order.append("boundary")
	var on_phase := func(_phase: CLOCK_SCRIPT.DayPhase) -> void: order.append("phase")
	var on_speed := func(_speed: float) -> void: order.append("speed")
	var on_pause := func(_paused: bool) -> void: order.append("pause")
	var on_automatic := func(_enabled: bool) -> void: order.append("automatic")
	var on_commit := func() -> void: order.append("commit")
	var on_cancel := func() -> void: order.append("cancel")
	_clock.time_changed.connect(on_time)
	_clock.day_changed.connect(on_day)
	_clock.hour_changed.connect(on_hour)
	_clock.minute_changed.connect(on_minute)
	_clock.day_night_boundaries_changed.connect(on_boundary)
	_clock.day_phase_changed.connect(on_phase)
	_clock.speed_multiplier_changed.connect(on_speed)
	_clock.pause_changed.connect(on_pause)
	_clock.automatic_advance_changed.connect(on_automatic)
	_clock.state_restore_committing.connect(on_commit)
	_clock.state_restore_cancelled.connect(on_cancel)
	for kind: String in ["partial rate", "equal boundaries", "missing authority", "invalid fraction", "fractional day", "boolean speed", "future boundary"]:
		var malformed: Dictionary = decoded.duplicate(true)
		match kind:
			"partial rate":
				malformed["rate"].erase("night_duration_minutes")
			"equal boundaries":
				malformed["rate"]["sunset_usec"] = malformed["rate"]["sunrise_usec"]
			"missing authority":
				malformed.erase("automatic_advance")
			"invalid fraction":
				malformed["fraction_usec"] = 1.0
			"fractional day":
				malformed["day_number"] = 1.5
			"boolean speed":
				malformed["speed_multiplier"] = true
			"future boundary":
				malformed["rate"]["sunset_usec"] = DAY
		_expect_equal(_clock.restore_state(malformed, false), ERR_INVALID_DATA, "reject %s" % kind)
		_expect_equal(_clock.get_state(), current, "invalid clock snapshot preserves all active fields")
		_expect_equal(_clock.is_restoring_state(), false, "invalid snapshot opens no barrier")
	_expect_equal(order, [], "invalid snapshots publish nothing")
	_expect_equal(_clock.restore_state(decoded, false), OK, "stage full-precision JSON")
	_expect_equal(_clock.get_instant_usec(), large, "integer instant survives above 2^53")
	_expect_equal(_clock.get_state(), saved, "provisional queries expose complete restored state and exact fraction")
	_expect_equal(_clock.get_settings().start_hour, 9, "restore preserves bootstrap provenance")
	_expect_equal(order, [], "staging is silent")
	_expect_equal(_clock.cancel_state_restore(), OK, "cancel staged clock")
	_expect_equal(_clock.get_state(), current, "cancellation restores all fields")
	_expect_equal(order, ["cancel"], "cancellation publishes only its barrier hook")
	order.clear()
	_expect_equal(_clock.restore_state(decoded), OK, "immediate restore follows transaction protocol")
	_expect_equal(_clock.get_state(), saved, "committed clock exactly matches the source fields")
	_expect_equal(order, ["commit", "time", "day", "hour", "minute", "boundary", "phase", "speed", "pause", "automatic"],
		"complete restore publication order")
	_clock.time_changed.disconnect(on_time)
	_clock.day_changed.disconnect(on_day)
	_clock.hour_changed.disconnect(on_hour)
	_clock.minute_changed.disconnect(on_minute)
	_clock.day_night_boundaries_changed.disconnect(on_boundary)
	_clock.day_phase_changed.disconnect(on_phase)
	_clock.speed_multiplier_changed.disconnect(on_speed)
	_clock.pause_changed.disconnect(on_pause)
	_clock.automatic_advance_changed.disconnect(on_automatic)
	_clock.state_restore_committing.disconnect(on_commit)
	_clock.state_restore_cancelled.disconnect(on_cancel)
	_clock.set_instant_usec(CLOCK_SCRIPT.MAX_INSTANT_USEC)
	var final: Dictionary = _clock.get_state()
	var maximum_json: Dictionary = JSON.parse_string(JSON.stringify(final, "", true, true))
	_expect_equal(_clock.restore_state(maximum_json), OK, "restore maximum day and in-day value")
	_expect_equal(_clock.get_instant_usec(), CLOCK_SCRIPT.MAX_INSTANT_USEC, "maximum instant survives split JSON values")


func _test_scheduler_convenience() -> void:
	_reset_clock(9)
	var log: Array = []
	var scheduler: TimeScheduler = _add_scheduler(log)
	var now: int = _clock.get_instant_usec()
	_expect_equal(scheduler.schedule_once(&"early", now + SECOND), ERR_UNCONFIGURED, "convenience API requires attachment")
	await get_tree().process_frame
	_clock.pause()
	_expect_equal(scheduler.schedule_daily(&"daily", 9), OK, "daily equality selects the next day")
	_expect_equal(scheduler.schedule_once(&"once", now), ERR_INVALID_PARAMETER, "one-shot equality is invalid")
	_expect_equal(scheduler.schedule_once(&"once", now - 1), ERR_INVALID_PARAMETER, "historical one-shot is invalid")
	_expect_equal(scheduler.schedule_once(&"once", now + SECOND), OK, "future one-shot")
	_expect_equal(scheduler.schedule_interval(&"interval", 60 * SECOND), OK, "relative interval")
	_expect_equal(scheduler.schedule_interval(&"invalid", SECOND - 1), ERR_INVALID_PARAMETER, "reject subminimum interval")
	_expect_equal(scheduler.schedule_interval(&"invalid", SECOND, now), ERR_INVALID_PARAMETER, "reject interval at current time")
	_expect_equal(scheduler.schedule_interval(&"explicit", 60 * SECOND, now + 2 * SECOND), OK, "explicit interval origin")
	_expect_equal(scheduler.schedule_weekly(&"monday", 0, 9), OK, "clock week starts Monday")
	var gregorian: GameCalendar = GameCalendar.new()
	_expect_equal(scheduler.schedule_weekly(&"saturday", 5, 9, 0, gregorian), OK, "default civil epoch starts Saturday")
	var custom: GameCalendar = GameCalendar.new()
	custom.mode = GameCalendar.Mode.CUSTOM
	custom.week_length = 5
	_expect_equal(scheduler.schedule_weekly(&"fair", 3, 10, 0, custom, 180), OK, "custom regional week")
	_expect_equal(scheduler.schedule_weekly(&"invalid", 5, 10, 0, custom), ERR_INVALID_PARAMETER, "custom weekday range")
	_expect_equal(scheduler.schedule_weekly(&"invalid", 0, 10, 0, null, 1441), ERR_INVALID_PARAMETER, "offset range")
	_expect_equal(scheduler.schedule_daily(&"invalid", 24), ERR_INVALID_PARAMETER, "24:00 is outside scheduling hour range")
	_expect_equal(scheduler.schedule_daily(&"daily", 10), ERR_ALREADY_EXISTS, "duplicate registration ID")
	var captured: Dictionary = {}
	for event: Dictionary in scheduler.get_state()["events"]:
		captured[event["id"]] = [event["first"], event["interval"]]
	_expect_equal(captured, {
		"daily": [str(DAY + 9 * HOUR), str(DAY)],
		"once": [str(now + SECOND), "0"],
		"interval": [str(now + 60 * SECOND), str(60 * SECOND)],
		"explicit": [str(now + 2 * SECOND), str(60 * SECOND)],
		"monday": [str(7 * DAY + 9 * HOUR), str(7 * DAY)],
		"saturday": [str(7 * DAY + 9 * HOUR), str(7 * DAY)],
		"fair": [str(3 * DAY + 7 * HOUR), str(5 * DAY)],
	}, "exact first and repeat stamps")
	custom.week_length = 4
	_expect_equal(scheduler.get_state()["events"][-1]["interval"], str(5 * DAY), "weekly interval survives later calendar changes")
	_expect_equal(log, [], "registration and validation publish no occurrence")
	_clock.advance_seconds(1.0)
	_expect_equal(scheduler.get_pending_span_count(), 1, "once has one pending delivery")
	_expect_equal(scheduler.has_event(&"once"), true, "membership includes pending one-shot")
	_expect_equal(scheduler.cancel_event(&"once"), OK, "cancel pending one-shot")
	_expect_equal(scheduler.cancel_event(&"once"), ERR_DOES_NOT_EXIST, "cancel absent ID")
	_expect_equal(scheduler.has_event(&"once"), false, "canceled ID is absent")
	_expect_equal(scheduler.get_pending_span_count(), 0, "cancel drops pending spans")
	_expect_equal(scheduler.schedule_once(&"once", now + 3 * SECOND), OK, "re-register canceled ID")

	_clock.set_instant_usec(0)
	_expect_equal(scheduler.schedule_weekly(&"regional_sunday", 6, 23, 30, null, -60), OK, "clock weekday during local day zero")
	_expect_equal(scheduler.get_state()["events"][-1]["first"], str(30 * CLOCK_SCRIPT.USEC_PER_MINUTE),
		"negative offset translates local day zero to an exact future stamp")
	custom.epoch_year = 1
	_expect_equal(scheduler.schedule_weekly(&"unavailable", 0, 0, 0, custom, -60), ERR_INVALID_PARAMETER,
		"reject nonexistent civil date at the epoch")
	_clock.set_instant_usec(CLOCK_SCRIPT.MAX_INSTANT_USEC)
	_expect_equal(scheduler.schedule_daily(&"overflow", 0), ERR_INVALID_PARAMETER, "reject unrepresentable next day")
	_expect_equal(scheduler.schedule_interval(&"overflow", SECOND), ERR_INVALID_PARAMETER, "reject unrepresentable next interval")
	_expect_equal(_clock.restore_state(_clock.get_state(), false), OK, "stage a clock restore")
	_expect_equal(scheduler.schedule_daily(&"", -1), ERR_BUSY, "restore barrier has precedence over invalid scheduling")
	_expect_equal(scheduler.cancel_event(&"once"), ERR_BUSY, "restore barrier blocks cancellation")
	_expect_equal(scheduler.has_event(&"once"), true, "membership reports committed state during restore")
	_clock.cancel_state_restore()
	_expect_equal(log, [], "schedule changes and cancellation emit no occurrence")
	scheduler.free()
#endregion

#region Scheduler behavior
func _test_scheduler_ties() -> void:
	_reset_clock(0)
	var log: Array = []
	var scheduler: TimeScheduler = _add_scheduler(log)
	_register_each_second(scheduler, &"A")
	_register_each_second(scheduler, &"B", false, TimeScheduler.SkipPolicy.IGNORE)
	_expect_equal(scheduler.register_event(&"left_edge", 0), OK, "register left-edge sentinel")
	await get_tree().process_frame
	_clock._advance_real_usec(SECOND)
	_clock._advance_real_usec(2 * SECOND)
	_expect_equal(scheduler.deliver_pending(2), 2, "delivery budget counts notifications")
	_expect_equal(log, [_entry(&"A", SECOND), _entry(&"B", SECOND)], "earliest tie follows registration order")
	_expect_equal(scheduler.deliver_pending(), 4, "later pairs remain pending")
	_expect_equal(log.slice(2), [
		_entry(&"A", 2 * SECOND), _entry(&"B", 2 * SECOND), _entry(&"A", 3 * SECOND), _entry(&"B", 3 * SECOND),
	], "later pairs remain in chronological and registration order")
	_expect_equal(scheduler.get_pending_span_count(), 0, "queue is drained")
	scheduler.free()


func _test_scheduler_skip_policies() -> void:
	_reset_clock(8)
	var log: Array = []
	var scheduler: TimeScheduler = _add_scheduler(log)
	var start: int = 9 * HOUR
	scheduler.register_event(&"A", start, DAY, TimeScheduler.SkipPolicy.DELIVER_ALL)
	scheduler.register_event(&"B", start, DAY, TimeScheduler.SkipPolicy.COALESCE)
	scheduler.register_event(&"C", start, DAY, TimeScheduler.SkipPolicy.IGNORE)
	await get_tree().process_frame
	_clock.advance_seconds(7.0 * 86400.0)
	var last: int = start + 6 * DAY
	_expect_equal(scheduler.deliver_pending(), 8, "one coalesced and seven ordinary daily deliveries")
	var expected: Array = [_entry(&"A", start), [&"B", start, last, 7]]
	for day: int in range(1, 7):
		expected.append(_entry(&"A", start + day * DAY))
	_expect_equal(log, expected, "SKIP policies and tie order")
	for event: Dictionary in scheduler.get_state()["events"]:
		_expect_equal(event["reserved_through"], str(last), "all skip policies reserve the same final stamp")
	scheduler.free()


func _test_scheduler_rewind() -> void:
	_reset_clock(0)
	var log: Array = []
	var scheduler: TimeScheduler = _add_scheduler(log)
	_register_each_second(scheduler, &"A", true)
	_register_each_second(scheduler, &"B")
	_register_each_second(scheduler, &"C", true, TimeScheduler.SkipPolicy.COALESCE)
	await get_tree().process_frame
	_clock.advance_seconds(3.0)
	_clock.set_instant_usec(SECOND)
	_expect_equal(log, [], "SET delivers no occurrences")
	_clock.advance_seconds(2.0)
	_expect_equal(scheduler.deliver_pending(), 8, "pending future trim prevents duplicates")
	_expect_equal(log, [
		_entry(&"A", SECOND), _entry(&"B", SECOND), _entry(&"C", SECOND),
		_entry(&"A", 2 * SECOND), _entry(&"B", 2 * SECOND), [&"C", 2 * SECOND, 3 * SECOND, 2],
		_entry(&"A", 3 * SECOND), _entry(&"B", 3 * SECOND),
	], "trimmed ordinary and aggregate crossings")
	log.clear()
	_clock.set_instant_usec(SECOND)
	_clock.advance_seconds(2.0)
	scheduler.deliver_pending()
	_expect_equal(log, [_entry(&"A", 2 * SECOND), [&"C", 2 * SECOND, 3 * SECOND, 2],
		_entry(&"A", 3 * SECOND)], "only opted-in events reserve delivered time again")
	scheduler.free()


func _test_scheduler_reentrancy() -> void:
	_reset_clock(0)
	for action: String in ["remove_event", "new_game", "detach"]:
		_clock.set_instant_usec(0)
		var log: Array = []
		var scheduler: TimeScheduler = _add_scheduler(log)
		_register_each_second(scheduler, &"A")
		await get_tree().process_frame
		var saved: Dictionary = scheduler.get_state()
		var callback := func(_id: StringName, _first: int, _last: int, _count: int) -> void:
			_expect_equal(scheduler.register_event(&"B", SECOND), ERR_BUSY, "reject reentrant registration")
			_expect_equal(scheduler.remove_event(&"A"), ERR_BUSY, "reject reentrant removal")
			_expect_equal(scheduler.restore_state(saved), ERR_BUSY, "reject reentrant restore")
			_expect_equal(scheduler.deliver_pending(), 0, "reject nested drain")
			match action:
				"remove_event":
					scheduler.remove_event.call_deferred(&"A")
				"new_game":
					_reset_clock(0)
				"detach":
					remove_child(scheduler)
		scheduler.occurrence_due.connect(callback, CONNECT_ONE_SHOT)
		_clock.advance_seconds(3.0)
		var budget: int = 1 if action == "remove_event" else 128
		_expect_equal(scheduler.deliver_pending(budget), 1, "current callback completes")
		await get_tree().process_frame
		_expect_equal(log, [_entry(&"A", SECOND)], "batch stops at the applicable boundary")
		if action == "remove_event":
			_expect_equal(scheduler.get_pending_span_count(), 0, "deferred removal clears pending work")
		scheduler.free()


func _test_scheduler_pause() -> void:
	_reset_clock(0)
	var log: Array = []
	var scheduler: TimeScheduler = _add_scheduler(log)
	_register_each_second(scheduler, &"A")
	await get_tree().process_frame
	_clock.advance_seconds(3.0)
	get_tree().paused = true
	scheduler.max_deliveries_per_frame = 1
	await get_tree().process_frame
	await get_tree().process_frame
	_expect_equal(log, [], "tree pause blocks automatic delivery")
	_expect_equal(scheduler.deliver_pending(1), 1, "explicit drain works while tree is paused")
	_reset_clock(0)
	_expect_equal(scheduler.get_pending_span_count(), 0, "new game discards old queue")
	_expect_equal(scheduler.get_state()["events"][0]["reserved_through"], "-1", "new game resets registration cursor")
	_clock.pause()
	_clock.advance_seconds(1.0)
	get_tree().paused = false
	await get_tree().process_frame
	await get_tree().process_frame
	_expect_equal(log, [_entry(&"A", SECOND), _entry(&"A", SECOND)], "manual clock pause allows queued delivery")
	scheduler.free()


func _test_scheduler_cap() -> void:
	_reset_clock(0)
	var log: Array = []
	var scheduler: TimeScheduler = _add_scheduler(log)
	_register_each_second(scheduler, &"A", false, TimeScheduler.SkipPolicy.COALESCE)
	await get_tree().process_frame
	var cap: int = TimeScheduler.MAX_PENDING_SPANS
	var snapshot: Dictionary = scheduler.get_state()
	var pending: Array = snapshot["pending"]
	for index: int in range(1, cap):
		var stamp: String = str(index * SECOND)
		pending.append({"id": "A", "first": stamp, "last": stamp, "aggregate": true})
	snapshot["events"][0]["reserved_through"] = str((cap - 1) * SECOND)
	_expect_equal(scheduler.restore_state(snapshot), OK, "restore near-cap fixture")
	_clock.set_instant_usec((cap - 1) * SECOND)
	var alerts: Array[int] = []
	scheduler.backlog_overflowed.connect(func(limit: int) -> void: alerts.append(limit))
	_clock.advance_seconds(1.0)
	_expect_equal(scheduler.get_pending_span_count(), cap, "capacity is inclusive")
	_clock.advance_seconds(1.0)
	_clock.advance_seconds(1.0)
	_expect_equal(alerts, [cap], "overflow emits only once")
	_expect_equal(scheduler.get_pending_span_count(), cap, "overflow retains existing queue")
	_expect_equal(scheduler.get_state()["events"][0]["reserved_through"], str(cap * SECOND), "overflow retains cursor")
	_expect_equal(scheduler.deliver_pending(), 0, "faulted scheduler delivers nothing")
	_expect_equal(scheduler.restore_state(snapshot), OK, "valid restore clears fault")
	_expect_equal(scheduler.is_backlog_overflowed(), false, "restored fault flag")
	scheduler.remove_event(&"A")
	var limit: int = CLOCK_SCRIPT.MAX_INSTANT_USEC
	_clock.set_instant_usec(limit - 3)
	_expect_equal(scheduler.register_event(&"edge", limit - 2, limit), OK, "register large repeat interval")
	_clock.advance_seconds(0.000003)
	_expect_equal(scheduler.deliver_pending(), 1, "deliver only the representable occurrence")
	_expect_equal(log, [_entry(&"edge", limit - 2)], "no wrapped occurrence")
	scheduler.free()
#endregion

#region Restore transactions and schemas
func _test_restore_commit() -> void:
	_reset_clock(0)
	var log: Array = []
	var publications: Array[String] = []
	var observed: Array[Dictionary] = []
	var observed_barrier: Array[bool] = []
	var scheduler := TimeScheduler.new()
	var observe_time := func(_previous: int, _current: int, reason: CLOCK_SCRIPT.ChangeReason) -> void:
		if reason == CLOCK_SCRIPT.ChangeReason.RESTORE:
			publications.append("restore")
			observed.append(scheduler.get_state())
			observed_barrier.append(_clock.is_restoring_state())
	var observe_commit := func() -> void: publications.append("commit")
	var observe_day := func(_day: int) -> void: publications.append("day")
	var observe_hour := func(_hour: int) -> void: publications.append("hour")
	var observe_minute := func(_hour: int, _minute: int) -> void: publications.append("minute")
	var observe_phase := func(_phase: CLOCK_SCRIPT.DayPhase) -> void: publications.append("phase")
	var observe_speed := func(_speed: float) -> void: publications.append("speed")
	var observe_pause := func(_paused: bool) -> void: publications.append("pause")
	_clock.speed_multiplier_changed.connect(observe_speed)
	_clock.pause_changed.connect(observe_pause)
	_clock.time_changed.connect(observe_time)
	_clock.state_restore_committing.connect(observe_commit)
	_clock.day_changed.connect(observe_day)
	_clock.hour_changed.connect(observe_hour)
	_clock.minute_changed.connect(observe_minute)
	_clock.day_phase_changed.connect(observe_phase)
	scheduler.max_deliveries_per_frame = 0
	scheduler.occurrence_due.connect(func(id: StringName, first: int, last: int, count: int) -> void:
		log.append([id, first, last, count])
	)
	add_child(scheduler)
	_register_each_second(scheduler, &"A")
	var cycle := DayNightCycle.new()
	var samples: Array[float] = []
	cycle.solar_elevation_changed.connect(func(elevation: float) -> void: samples.append(elevation))
	add_child(cycle)
	await get_tree().process_frame
	_clock.advance_seconds(2.0)
	var saved_clock: Dictionary = _clock.get_state()
	var saved_scheduler: Dictionary = scheduler.get_state()
	_clock.advance_seconds(1.0)
	_clock.set_speed_multiplier(2.0)
	_clock.pause()
	var live: Dictionary = scheduler.get_state()
	publications.clear()
	samples.clear()

	_expect_equal(_clock.restore_state(saved_clock, false), OK, "stage valid clock")
	_expect_equal(_clock.advance_seconds(1.0), ERR_BUSY, "block clock writes during restoration")
	_expect_equal(scheduler.deliver_pending(), 0, "block drain during restoration")
	cycle.refresh()
	cycle.rebind()
	await get_tree().process_frame
	_expect_equal(samples, [], "cycle keeps its last committed presentation while pending")
	_expect_equal(publications, [], "silent clock restore emits nothing")
	_expect_equal(scheduler.restore_state(saved_scheduler), OK, "stage scheduler")
	_expect_equal(scheduler.restore_state(saved_scheduler), ERR_BUSY, "only one scheduler stage")
	_expect_equal(scheduler.get_state(), live, "pending scheduler state is not public")
	_expect_equal(_clock.notify_state_restored(), OK, "commit combined restore")
	_expect_equal(publications, ["commit", "restore", "day", "hour", "minute", "phase", "speed", "pause"], "committed signal order")
	_expect_equal(observed, [saved_scheduler], "even an early time observer sees committed scheduler state")
	_expect_equal(observed_barrier, [true], "barrier remains open during publication")
	_expect_equal(_clock.is_restoring_state(), false, "barrier closes after commit")
	_expect_equal(samples.size(), 1, "cycle samples exactly once on commit")
	_expect_equal(log, [], "commit emits no occurrences")
	_expect_equal(scheduler.deliver_pending(), 2, "saved queue is available after commit")
	_expect_equal(log, [_entry(&"A", SECOND), _entry(&"A", 2 * SECOND)], "saved occurrence stamps")

	_clock.time_changed.disconnect(observe_time)
	_clock.state_restore_committing.disconnect(observe_commit)
	_clock.day_changed.disconnect(observe_day)
	_clock.hour_changed.disconnect(observe_hour)
	_clock.minute_changed.disconnect(observe_minute)
	_clock.day_phase_changed.disconnect(observe_phase)
	_clock.speed_multiplier_changed.disconnect(observe_speed)
	_clock.pause_changed.disconnect(observe_pause)
	scheduler.free()
	cycle.free()


func _test_restore_cancel() -> void:
	_reset_clock(0)
	var log: Array = []
	var scheduler: TimeScheduler = _add_scheduler(log)
	_register_each_second(scheduler, &"A")
	await get_tree().process_frame
	var saved: Dictionary = _clock.get_state()
	var saved_scheduler: Dictionary = scheduler.get_state()
	_clock.advance_seconds(2.0000005)
	var live: Dictionary = _clock.get_state()
	var pending: Dictionary = scheduler.get_state()
	var carry: float = _clock._fraction_usec
	var changes: int = _change_count
	var abort_barriers: Array[bool] = []
	var observe_abort := func() -> void: abort_barriers.append(_clock.is_restoring_state())
	_clock.state_restore_cancelled.connect(observe_abort)

	var invalid_clock: Dictionary = saved.duplicate()
	invalid_clock["day_number"] = 0
	_expect_equal(_clock.restore_state(invalid_clock, false), ERR_INVALID_DATA, "reject malformed clock snapshot")
	_expect_equal(_clock.get_state(), live, "invalid clock leaves snapshot intact")
	_expect_equal(_clock.restore_state(saved, false), OK, "open silent transaction")
	_expect_equal(_clock.restore_state(saved, false), ERR_BUSY, "reject a nested clock restore")
	_expect_equal(scheduler.restore_state({}), ERR_INVALID_DATA, "reject malformed scheduler snapshot")
	_expect_equal(_clock.cancel_state_restore(), OK, "cancel failed combined load")
	_expect_equal(abort_barriers, [true], "cancel emits abort under the barrier")
	_expect_equal(_change_count, changes, "cancel publishes no timeline change")
	_expect_equal(_clock.get_state(), live, "cancel restores prior clock")
	_expect_equal(_clock._fraction_usec, carry, "cancel restores fractional carry")
	_expect_equal(scheduler.get_state(), pending, "cancel preserves prior scheduler state")
	_expect_equal(_clock.notify_state_restored(), ERR_UNCONFIGURED, "idle notify cannot publish")
	_expect_equal(_clock.restore_state(saved, false), OK, "retry clock staging")
	_expect_equal(scheduler.restore_state(saved_scheduler), OK, "retry scheduler staging")
	_expect_equal(_clock.notify_state_restored(), OK, "commit valid retry")
	_expect_equal(scheduler.get_state(), saved_scheduler, "retry installs saved scheduler")
	_clock.state_restore_cancelled.disconnect(observe_abort)
	scheduler.free()

	var scene: PackedScene = load("res://demo/integration_demo.tscn") as PackedScene
	_expect_equal(scene != null, true, "load combined restore demo")
	if scene == null:
		return
	var demo: Control = scene.instantiate() as Control
	add_child(demo)
	await get_tree().process_frame
	var demo_scheduler: TimeScheduler = demo.get_node(^"TimeScheduler") as TimeScheduler
	demo_scheduler.max_deliveries_per_frame = 0
	demo.call("_on_save")
	_clock.advance_seconds(7200.0)
	var demo_clock_before: Dictionary = _clock.get_state()
	var demo_scheduler_before: Dictionary = demo_scheduler.get_state()
	var log_view: RichTextLabel = demo.get_node(^"%Log") as RichTextLabel
	var demo_saved_scheduler: Dictionary[String, Variant] = demo.get("_scheduler_snapshot")
	var malformed: Dictionary[String, Variant] = {}
	demo.set("_scheduler_snapshot", malformed)
	changes = _change_count
	demo.call("_on_restore")
	_expect_equal(_clock.get_state(), demo_clock_before, "demo failed load rolls back clock")
	_expect_equal(demo_scheduler.get_state(), demo_scheduler_before, "demo failed load preserves pending work")
	_expect_equal(_change_count, changes, "demo failed load emits no RESTORE")
	_expect_equal(log_view.get_parsed_text().contains(error_string(ERR_INVALID_DATA)), true, "demo shows actual load error")
	_expect_equal(log_view.get_parsed_text().contains("Load cancelled"), true, "demo reports rollback")
	demo.set("_scheduler_snapshot", demo_saved_scheduler)
	demo.call("_on_restore")
	_expect_equal(_change_count, changes + 1, "demo valid retry emits one RESTORE")
	_expect_equal(log_view.get_parsed_text().contains("Restored without replaying history"), true, "demo reports success")
	demo.free()


func _test_rejected_scheduler_snapshot() -> void:
	_reset_clock(0)
	var log: Array = []
	var scheduler: TimeScheduler = _add_scheduler(log)
	_register_each_second(scheduler, &"A", true)
	await get_tree().process_frame
	_clock.advance_seconds(3.0)
	var baseline: Dictionary = scheduler.get_state()
	for kind: String in ["overlap", "policy", "aggregate", "cursor", "lattice", "decimal", "schema", "capacity"]:
		var snapshot: Dictionary = baseline.duplicate(true)
		var queue: Array = snapshot["pending"]
		match kind:
			"overlap":
				queue.append(queue[0].duplicate())
			"policy":
				snapshot["events"][0]["policy"] = 99
			"aggregate":
				queue[0]["aggregate"] = true
			"cursor":
				snapshot["events"][0]["reserved_through"] = str(2 * SECOND)
			"lattice":
				queue[0]["first"] = str(SECOND + 1)
			"decimal":
				queue[0]["first"] = "0" + str(SECOND)
			"schema":
				snapshot.erase("overflowed")
			"capacity":
				queue.resize(TimeScheduler.MAX_PENDING_SPANS + 1)
		_expect_equal(scheduler.restore_state(snapshot), ERR_INVALID_DATA, "reject malformed %s snapshot" % kind)
		_expect_equal(scheduler.get_state(), baseline, "reject %s without replacing live state" % kind)
	var late_invalid: Dictionary = baseline.duplicate(true)
	late_invalid["overflowed"] = true
	late_invalid["events"][0]["reserved_through"] = str(4 * SECOND)
	late_invalid["pending"].append({"id": "A", "first": str(4 * SECOND), "last": str(5 * SECOND), "aggregate": false})
	_expect_equal(scheduler.restore_state(late_invalid), ERR_INVALID_DATA, "reject stale rewind tail in the last span")
	_expect_equal(scheduler.get_state(), baseline, "late invalid record preserves overflow, cursors and queue")
	_expect_equal(log, [], "invalid snapshots emit no occurrences")
	scheduler.free()


func _test_exact_scheduler_snapshot() -> void:
	_reset_clock(0)
	var log: Array = []
	var first: int = (1 << 53) + 1
	var scheduler: TimeScheduler = _add_scheduler(log)
	scheduler.register_event(&"A", 0)
	scheduler.register_event(&"B", first, SECOND, TimeScheduler.SkipPolicy.COALESCE, true)
	scheduler.register_event(&"C", first)
	scheduler.register_event(&"D", CLOCK_SCRIPT.MAX_INSTANT_USEC)
	scheduler.remove_event(&"A")
	await get_tree().process_frame
	_clock.set_instant_usec(first - 1)
	_clock._advance_real_usec(SECOND + 1)
	_clock.advance_seconds(1.0)
	_clock.set_instant_usec(CLOCK_SCRIPT.MAX_INSTANT_USEC - 1)
	_clock._advance_real_usec(1)
	var baseline: Dictionary = scheduler.get_state()
	var snapshot: Dictionary = JSON.parse_string(JSON.stringify(baseline, "", true, true))
	_expect_equal(scheduler.restore_state(snapshot), OK, "restore exact JSON strings and relative registration order")
	var canonical: Dictionary = scheduler.get_state()
	_expect_equal(canonical, baseline, "JSON round trip retains event and pending records")
	_expect_equal(canonical["events"][0]["order"], 0, "first remaining registration has rank zero")
	_expect_equal(canonical["events"][1]["order"], 1, "second remaining registration has rank one")
	_expect_equal(canonical["pending"][2]["first"], str(first + 2 * SECOND), "preserve exact aggregate stamp above 2^53")
	_expect_equal(canonical["pending"][2]["aggregate"], true, "preserve coalesced span")
	_expect_equal(canonical["pending"][3]["last"], str(CLOCK_SCRIPT.MAX_INSTANT_USEC), "preserve exact upper bound stamp")
	_expect_equal(scheduler.deliver_pending(), 5, "restored pending spans drain once")
	_expect_equal(log, [_entry(&"B", first), _entry(&"C", first), _entry(&"B", first + SECOND),
		_entry(&"B", first + 2 * SECOND), _entry(&"D", CLOCK_SCRIPT.MAX_INSTANT_USEC)],
		"delivery preserves exact high stamps and relative ties")
	var malformed: Dictionary = snapshot.duplicate(true)
	malformed["events"][0]["reserved_through"] = "9223372036854775808"
	_expect_equal(scheduler.restore_state(malformed), ERR_INVALID_DATA, "reject out-of-range decimal")
	scheduler.remove_event(&"B")
	scheduler.register_event(&"B", first, SECOND, TimeScheduler.SkipPolicy.COALESCE, true)
	_expect_equal(scheduler.restore_state(snapshot), ERR_INVALID_DATA, "reject nonmatching relative registration order")
	scheduler.free()


func _test_clock_only_restore() -> void:
	_reset_clock(0)
	var log: Array = []
	var scheduler: TimeScheduler = _add_scheduler(log)
	_register_each_second(scheduler, &"A")
	await get_tree().process_frame
	var saved: Dictionary = _clock.get_state()
	_clock.advance_seconds(3.0)
	var pending: Dictionary = scheduler.get_state()
	_expect_equal(_clock.restore_state(saved, false), OK, "begin clock-only stage")
	_expect_equal(_clock.cancel_state_restore(), OK, "cancel clock-only stage")
	_expect_equal(scheduler.get_state(), pending, "cancel keeps pending queue")
	_expect_equal(_clock.restore_state(saved), OK, "commit clock-only restore")
	_expect_equal(log, [], "clock-only commit does not deliver")
	_expect_equal(scheduler.get_pending_span_count(), 0, "clock-only restore discards pending effects")
	_clock.advance_seconds(3.0)
	_expect_equal(scheduler.get_pending_span_count(), 0, "preserved cursor prevents replay")
	_clock.advance_seconds(1.0)
	_expect_equal(scheduler.get_pending_span_count(), 1, "later eligible crossing is queued")
	remove_child(scheduler)
	_clock.restore_state(saved)
	add_child(scheduler)
	await get_tree().process_frame
	_expect_equal(scheduler.get_pending_span_count(), 0, "re-entry after missed restore discards old queue")
	_expect_equal(scheduler.get_state()["events"][0]["reserved_through"], str(4 * SECOND), "missed restore preserves cursor")
	scheduler.free()
#endregion

#region Visual binding and resource leases
func _test_visual_source_lifecycle() -> void:
	_reset_clock(0)
	var cycle := DayNightCycle.new()
	var stars := MeshInstance3D.new()
	stars.material_override = _make_star_material()
	add_child(stars)
	var source: Material = stars.material_override
	var night := NightSky.new()
	night.cycle = cycle
	night.target = stars
	add_child(night)
	await get_tree().process_frame
	_expect_equal(stars.material_override, source, "explicit cycle outside tree stays dormant")
	add_child(cycle)
	await get_tree().process_frame
	_expect_equal(stars.material_override != source, true, "cycle entry acquires star material")
	remove_child(cycle)
	_expect_equal(stars.material_override, source, "cycle exit releases star lease")
	add_child(cycle)
	await get_tree().process_frame
	_expect_equal(stars.material_override != source, true, "same cycle re-entry reacquires star lease")
	remove_child(night)
	_expect_equal(stars.material_override, source, "subscriber exit releases star lease")
	add_child(night)
	await get_tree().process_frame
	var old_clone: ShaderMaterial = stars.material_override as ShaderMaterial
	cycle.free()
	_expect_equal(stars.material_override, source, "freed source leaves no stale lease")

	var replacement := DayNightCycle.new()
	var samples: Array[float] = []
	replacement.solar_elevation_changed.connect(func(elevation: float) -> void: samples.append(elevation))
	add_child(replacement)
	await get_tree().process_frame
	night.cycle = replacement
	night.rebind()
	_expect_equal(stars.material_override != source and stars.material_override != old_clone, true,
		"explicit replacement immediately acquires a fresh lease")
	_expect_equal(samples.size(), 1, "subscriber rebind uses present committed elevation")
	var active: Material = stars.material_override
	night.rebind()
	_expect_equal(stars.material_override, active, "idempotent rebind retains clone")
	var saved: Dictionary = _clock.get_state()
	_clock.restore_state(saved, false)
	remove_child(night)
	add_child(night)
	await get_tree().process_frame
	_expect_equal(stars.material_override, source, "subscriber re-entry during a restore stays dormant")
	_clock.cancel_state_restore()
	_expect_equal(stars.material_override != source, true, "dormant subscriber catches rolled-back committed sample")
	_expect_equal(samples.size(), 1, "an existing cycle emits no extra elevation on cancellation")
	var root: Window = get_tree().root
	root.remove_child(_clock)
	var foreign := Node.new()
	foreign.name = &"TimeManager"
	root.add_child(foreign)
	await get_tree().process_frame
	replacement.rebind()
	_expect_equal(samples.size(), 1, "foreign clock name leaves cycle dormant")
	foreign.free()
	root.add_child(_clock)
	await get_tree().process_frame
	_expect_equal(samples.size(), 2, "typed clock re-entry publishes one committed sample")
	night.free()
	replacement.free()
	stars.free()


func _make_toon_environment() -> Environment:
	var material := ShaderMaterial.new()
	material.shader = preload("res://addons/sg_time_manager/shaders/toon_sky.gdshader")
	var sky := Sky.new()
	sky.sky_material = material
	var environment := Environment.new()
	environment.background_mode = Environment.BG_SKY
	environment.sky = sky
	return environment


func _make_star_material() -> ShaderMaterial:
	var material := ShaderMaterial.new()
	material.shader = preload("res://addons/sg_time_manager/shaders/night_sky.gdshader")
	return material


func _test_independent_worlds() -> void:
	_reset_clock(0)
	var original_environment: Environment = _make_toon_environment()
	var original_sky: Sky = original_environment.sky
	var original_sky_material: ShaderMaterial = original_sky.sky_material as ShaderMaterial
	var original_stars: ShaderMaterial = _make_star_material()
	var original_lamp := StandardMaterial3D.new()
	var viewports: Array[SubViewport] = []
	var worlds: Array[WorldEnvironment] = []
	var cycles: Array[DayNightCycle] = []
	var skies: Array[ToonSky] = []
	var stars: Array[MeshInstance3D] = []
	var bulbs: Array[MeshInstance3D] = []
	for offset: int in [0, 720]:
		var viewport := SubViewport.new()
		viewport.own_world_3d = true
		add_child(viewport)
		viewports.append(viewport)
		var world := WorldEnvironment.new()
		world.environment = original_environment
		viewport.add_child(world)
		worlds.append(world)
		var cycle := DayNightCycle.new()
		cycle.world_environment = world
		cycle.offset_minutes = offset
		viewport.add_child(cycle)
		cycles.append(cycle)
		var sky := ToonSky.new()
		sky.cycle = cycle
		sky.world_environment = world
		viewport.add_child(sky)
		skies.append(sky)
		var star_mesh := MeshInstance3D.new()
		star_mesh.material_override = original_stars
		viewport.add_child(star_mesh)
		stars.append(star_mesh)
		var night := NightSky.new()
		night.cycle = cycle
		night.target = star_mesh
		viewport.add_child(night)
		var bulb := MeshInstance3D.new()
		bulb.material_override = original_lamp
		viewport.add_child(bulb)
		bulbs.append(bulb)
		var lamp := StreetLamp.new()
		lamp.cycle = cycle
		lamp.emissive_mesh = bulb
		viewport.add_child(lamp)

	await get_tree().process_frame
	_expect_equal(skies[0].get_weights() != skies[1].get_weights(), true, "regional samples differ")
	_expect_equal(worlds[0].environment != worlds[1].environment, true, "world shells are isolated")
	_expect_equal(worlds[0].environment.sky.sky_material != worlds[1].environment.sky.sky_material, true,
		"sky materials are isolated")
	_expect_equal(stars[0].material_override != stars[1].material_override, true, "star materials are isolated")
	_expect_equal(bulbs[0].material_override != bulbs[1].material_override, true, "lamp materials are isolated")
	_expect_equal(original_environment.sky, original_sky, "shared Environment stays unchanged")
	_expect_equal(original_sky.sky_material, original_sky_material, "shared Sky stays unchanged")
	_expect_equal(original_lamp.emission_enabled, false, "shared lamp material stays unchanged")
	_expect_equal((worlds[0].environment.sky.sky_material as ShaderMaterial).shader, original_sky_material.shader,
		"read-only shader is shared")
	var contender := ToonSky.new()
	contender.cycle = cycles[0]
	contender.world_environment = worlds[0]
	viewports[0].add_child(contender)
	var active_sky: Sky = worlds[0].environment.sky
	contender.rebind()
	_expect_equal(worlds[0].environment.sky, active_sky, "second sky writer stays passive")
	contender.free()
	for viewport: SubViewport in viewports:
		viewport.free()


func _test_replaced_visual_resources() -> void:
	_reset_clock(0)
	var original_environment: Environment = _make_toon_environment()
	var world := WorldEnvironment.new()
	world.environment = original_environment
	add_child(world)
	var cycle := DayNightCycle.new()
	cycle.world_environment = world
	add_child(cycle)
	var toon := ToonSky.new()
	toon.cycle = cycle
	toon.world_environment = world
	add_child(toon)
	var mesh := MeshInstance3D.new()
	var sphere := SphereMesh.new()
	var surface := StandardMaterial3D.new()
	sphere.material = surface
	mesh.mesh = sphere
	add_child(mesh)
	var light := OmniLight3D.new()
	light.light_energy = 0.123456
	add_child(light)
	var lamp := StreetLamp.new()
	lamp.cycle = cycle
	lamp.emissive_mesh = mesh
	lamp.lights = [light]
	add_child(lamp)
	await get_tree().process_frame

	var old_shell: Environment = world.environment
	var old_sky: Sky = old_shell.sky
	var old_material: ShaderMaterial = old_sky.sky_material as ShaderMaterial
	var original_night_weight: Variant = old_material.get_shader_parameter(&"night_weight")
	var replacement: Environment = _make_toon_environment()
	world.environment = replacement
	_clock.set_time_of_day(12, 0)
	_expect_equal(world.environment != replacement and world.environment != old_shell, true, "reconcile replaced environment")
	_expect_equal(old_material.get_shader_parameter(&"night_weight"), original_night_weight, "detached sky stops receiving writes")
	var material: ShaderMaterial = world.environment.sky.sky_material as ShaderMaterial
	var bad := ShaderMaterial.new()
	var wrong_mode := Shader.new()
	wrong_mode.code = "shader_type spatial; uniform float night_weight; uniform float dusk_weight; uniform float day_weight;"
	bad.shader = wrong_mode
	world.environment.sky.sky_material = bad
	var before: Sky = world.environment.sky
	toon.rebind()
	toon.rebind()
	_expect_equal(world.environment.sky, before, "invalid sky shader does not replace Sky")
	_expect_equal(world.environment.sky.sky_material, bad, "invalid sky shader does not replace material")
	var repaired: ShaderMaterial = material.duplicate() as ShaderMaterial
	world.environment.sky.sky_material = repaired
	toon.rebind()
	var rebound_sky: Sky = world.environment.sky
	toon.rebind()
	_expect_equal(rebound_sky != before, true, "valid replacement acquires fresh Sky")
	_expect_equal(world.environment.sky, rebound_sky, "repeated sample preserves live sky identity")
	remove_child(toon)
	_expect_equal(world.environment.sky, before, "sky detach restores superseded source branch")
	_expect_equal(world.environment.sky.sky_material, repaired, "repaired source material survives detach")
	add_child(toon)
	toon.rebind()

	_expect_equal(surface.emission_enabled, false, "lamp never edits its surface source")
	_expect_equal(mesh.get_surface_override_material(0) is StandardMaterial3D, true, "lamp installs a surface override")
	var blocking := ShaderMaterial.new()
	mesh.material_override = blocking
	lamp.rebind()
	_expect_equal(mesh.get_surface_override_material(0), null, "lamp releases a masked surface")
	_expect_equal(mesh.material_override, blocking, "incompatible mesh-wide override is preserved")
	var lamp_override := StandardMaterial3D.new()
	mesh.material_override = lamp_override
	lamp.rebind()
	_expect_equal(mesh.material_override != lamp_override, true, "lamp reacquires compatible mesh-wide material")
	light.light_energy = 0.876543
	var external_energy: float = light.light_energy
	remove_child(lamp)
	_expect_equal(mesh.material_override, lamp_override, "lamp restores original override")
	_expect_equal(light.light_energy, external_energy, "lamp preserves external scalar edit")
	remove_child(cycle)
	_expect_equal(world.environment, replacement, "cycle restores replaced environment reference")
	_expect_equal(world.has_meta(&"_time_manager_sky_owner"), false, "cycle exit clears dependent sky owner")
	cycle.free()
	toon.free()
	lamp.free()
	world.free()
	mesh.free()
	light.free()
#endregion

#region Derived visual samples
func _expect_near(actual: Variant, expected: float, label: String, tolerance: float = 0.00001) -> void:
	var matches: bool = (actual is float or actual is int) and absf(float(actual) - expected) <= tolerance
	_expect_equal(matches, true, "%s (expected %s, got %s)" % [label, expected, actual])


func _test_lighting_profile() -> void:
	_reset_clock(12)
	_clock.pause()
	var shared := LightingProfile.new()
	_expect_equal(shared.validate(), OK, "default profile validates")
	var cycle := DayNightCycle.new()
	var other := DayNightCycle.new()
	cycle.lighting_profile = shared
	other.lighting_profile = shared
	var world := WorldEnvironment.new()
	var source := Environment.new()
	var original_ambient_source: int = source.ambient_light_source
	world.environment = source
	cycle.world_environment = world
	var samples: Array[bool] = []
	cycle.visual_sample_changed.connect(func(_stamp: int, snap: bool) -> void: samples.append(snap))
	add_child(world)
	add_child(cycle)
	add_child(other)
	await get_tree().process_frame
	_expect_equal(samples, [true], "initial profile sample snaps")

	var custom := LightingProfile.new()
	custom.ambient_energy_curve = Curve.new()
	custom.ambient_energy_curve.max_value = 2.0
	custom.ambient_energy_curve.add_point(Vector2(0.35, 1.5))
	custom.fog_density_curve = Curve.new()
	var bad := LightingProfile.new()
	bad.twilight_start_deg = bad.twilight_end_deg
	_expect_equal(cycle.set_lighting_profile(custom), OK, "valid profile changes while paused")
	_expect_equal(samples, [true, true], "valid switch emits one snap")
	_expect_near(world.environment.ambient_light_energy, 1.5, "single curve point is constant")
	_expect_near(world.environment.fog_density, custom.day_fog_density, "empty curve falls back")
	_expect_equal(other.lighting_profile, shared, "other cycle retains its shared asset")
	_expect_equal(cycle.set_lighting_profile(bad), ERR_INVALID_PARAMETER, "invalid thresholds reject whole profile")
	_expect_equal(samples, [true, true], "invalid switch emits nothing")
	_expect_equal(cycle.lighting_profile, custom, "invalid switch keeps prior asset")
	custom.day_ambient_energy = NAN
	custom.ambient_energy_curve = null
	cycle.refresh()
	_expect_near(world.environment.ambient_light_energy, 0.7, "invalid live field falls back")
	_expect_equal(cycle.set_lighting_profile(null), OK, "clear profile restores inline settings")
	_expect_equal(samples, [true, true, true, true], "refresh and clear each emit a snap")
	_expect_near(world.environment.ambient_light_energy, cycle.day_ambient_energy, "null profile uses inline values")
	_expect_equal(shared.validate(), OK, "shared profile stays valid")
	_expect_equal(source.ambient_light_source, original_ambient_source, "authored source remains intact")

	var path: String = "user://time_manager_profile_%d_%d.tres" % [get_instance_id(), Time.get_ticks_usec()]
	var saved_profile := LightingProfile.new()
	saved_profile.sun_energy = 2.4
	saved_profile.moon_energy_curve = Curve.new()
	saved_profile.moon_energy_curve.add_point(Vector2(0.5, 0.75))
	if ResourceSaver.save(saved_profile, path) == OK:
		var saved: LightingProfile = ResourceLoader.load(path, "", ResourceLoader.CACHE_MODE_IGNORE) as LightingProfile
		_expect_equal(saved != null and saved.validate() == OK, true, "profile survives a save/load round trip")
		if saved != null and saved.moon_energy_curve != null:
			_expect_near(saved.sun_energy, 2.4, "authored scalar round trips")
			_expect_near(saved.moon_energy_curve.get_point_position(0).y, 0.75, "authored curve point round trips")
		DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	else:
		_expect_equal(false, true, "save profile in the fixture user directory")
	cycle.free()
	other.free()
	world.free()


func _test_sun_and_moon() -> void:
	_reset_clock(0)
	var cycle := DayNightCycle.new()
	var sunlight := DirectionalLight3D.new()
	var moonlight := DirectionalLight3D.new()
	add_child(sunlight)
	add_child(moonlight)
	cycle.sun = sunlight
	cycle.moon = moonlight
	cycle.lunar_phase_epoch_usec = DAY
	cycle.lunar_period_days = 8.0
	add_child(cycle)
	await get_tree().process_frame
	for index: int in range(4):
		_clock.set_instant_usec(index * 6 * HOUR)
		var expected: Array[float] = [-90.0, 0.0, 90.0, 0.0]
		_expect_near(cycle.get_solar_elevation_deg(), expected[index], "default orbit at %02d:00" % (index * 6))
		_expect_near(cycle.get_solar_direction().length(), 1.0, "source direction has unit length")
		_expect_near(sunlight.global_basis.z.dot(cycle.get_solar_direction()), 1.0, "light rays point away from source")
	for index: int in range(4):
		_clock.set_instant_usec((1 + index * 2) * DAY)
		_expect_near(cycle.get_lunar_phase(), float(index) * 0.25, "lunar quarter", 1.0e-9)
		_expect_near(cycle.get_lunar_illumination(), [0.0, 0.5, 1.0, 0.5][index], "lunar illumination")
		_expect_near(moonlight.global_basis.z.dot(cycle.get_lunar_direction()), 1.0, "lunar direction applies to bound light")
	_clock.set_instant_usec(5 * DAY)
	_expect_equal(cycle.get_lunar_direction().is_equal_approx(-cycle.get_solar_direction()), false, "moon tilt is independent at full moon")
	_clock.set_instant_usec(9 * DAY)
	_expect_near(cycle.get_lunar_phase(), 0.0, "period wrap")

	cycle.use_astronomical_model = true
	for offset: int in [-60, 180]:
		cycle.offset_minutes = offset
		var midnight: int = 60 * DAY - offset * CLOCK_SCRIPT.USEC_PER_MINUTE
		_clock.set_instant_usec(midnight - SECOND)
		var before: Vector3 = cycle.get_solar_direction()
		_clock.set_instant_usec(midnight + SECOND)
		_expect_equal(before.distance_to(cycle.get_solar_direction()) < 0.001, true, "calendar fallback is continuous at local midnight")
	var calendar := GameCalendar.new()
	cycle.calendar = calendar
	var leap_day: int = calendar.date_to_instant_usec(2000, 2, 29, cycle.offset_minutes)
	_clock.set_instant_usec(leap_day - SECOND)
	var before_leap: Vector3 = cycle.get_solar_direction()
	_clock.set_instant_usec(leap_day + SECOND)
	_expect_equal(before_leap.distance_to(cycle.get_solar_direction()) < 0.001, true, "Gregorian leap date has continuous declination")
	cycle.free()
	sunlight.free()
	moonlight.free()


func _test_visual_samples_and_exposure() -> void:
	_reset_clock(8)
	var camera := Camera3D.new()
	var source := CameraAttributesPractical.new()
	source.exposure_multiplier = 0.75
	camera.attributes = source
	add_child(camera)
	var cycle := DayNightCycle.new()
	cycle.exposure_camera = camera
	cycle.update_interval_seconds = 5.0
	var profile := LightingProfile.new()
	profile.manage_exposure = true
	profile.exposure_multiplier = 1.5
	cycle.lighting_profile = profile
	var samples: Array[bool] = []
	cycle.visual_sample_changed.connect(func(_stamp: int, snap: bool) -> void: samples.append(snap))
	add_child(cycle)
	await get_tree().process_frame
	var method: StringName = RenderingServer.get_current_rendering_method()
	var supported: bool = (method == &"forward_plus" or method == &"mobile") \
		and bool(ProjectSettings.get_setting("rendering/lights_and_shadows/use_physical_light_units", false)) \
		and RenderingServer.get_rendering_device() != null
	_expect_equal(camera.attributes != source, supported, "managed attributes require renderer capability")
	_expect_near(camera.attributes.exposure_multiplier, 1.5 if supported else 0.75, "effective camera exposure")
	_expect_near(source.exposure_multiplier, 0.75, "source camera attributes stay untouched")
	samples.clear()
	_clock._advance_real_usec(SECOND)
	_expect_equal(samples, [], "natural sample is throttled")
	cycle.update_interval_seconds = 0.0
	_clock._advance_real_usec(SECOND)
	_expect_equal(samples, [false], "zero throttle permits natural sample")
	_clock.pause()
	_clock.set_time_of_day(12, 0)
	var saved: Dictionary = _clock.get_state()
	var saved_direction: Vector3 = cycle.get_lunar_direction()
	_clock.set_time_of_day(18, 0)
	_expect_equal(samples, [false, true, true], "explicit time seeks remain immediate while paused")
	var committed_stamp: int = cycle.get_sample_instant_usec()
	_clock.restore_state(saved, false)
	cycle.refresh()
	_expect_equal(cycle.get_sample_instant_usec(), committed_stamp, "silent restore leaves committed visual sample intact")
	_expect_equal(samples.size(), 3, "silent restore and refresh emit nothing")
	_expect_equal(cycle.set_lighting_profile(null), ERR_BUSY, "restore blocks profile replacement")
	_clock.notify_state_restored()
	_expect_equal(samples, [false, true, true, true], "restore snaps exactly once")
	_expect_equal(cycle.get_lunar_direction().is_equal_approx(saved_direction), true, "restore reproduces lunar sample")
	cycle.set_lighting_profile(null)
	_expect_equal(camera.attributes, source, "profile opt-out restores the authored camera attributes")
	cycle.free()
	camera.free()


func _test_star_composition() -> void:
	_reset_clock(0)
	var world := WorldEnvironment.new()
	var original: Environment = _make_toon_environment()
	world.environment = original
	add_child(world)
	var cycle := DayNightCycle.new()
	cycle.world_environment = world
	add_child(cycle)
	var toon := ToonSky.new()
	toon.cycle = cycle
	toon.world_environment = world
	toon.zenith_gradient = Gradient.new()
	toon.zenith_gradient.colors = PackedColorArray([Color.BLUE, Color.BLUE])
	add_child(toon)
	var mesh := MeshInstance3D.new()
	var star_source: ShaderMaterial = _make_star_material()
	mesh.material_override = star_source
	add_child(mesh)
	var night := NightSky.new()
	night.cycle = cycle
	night.target = mesh
	night.rotation_period_days = 2.0
	night.twinkle_strength = 0.5
	night.twinkle_period_seconds = 20.0
	add_child(night)
	await get_tree().process_frame
	var stamp: int = 10 * SECOND
	_clock.set_instant_usec(stamp)
	var material: ShaderMaterial = mesh.material_override as ShaderMaterial
	var rotation: float = material.get_shader_parameter(&"star_rotation")
	_expect_near(rotation, TAU * float(stamp) / float(2 * DAY), "rotation uses the absolute instant")
	_expect_near(material.get_shader_parameter(&"star_twinkle_phase"), 0.5, "twinkle period uses game seconds")
	var snapshot: Dictionary = _clock.get_state()
	Engine.time_scale = 0.25
	_clock.set_instant_usec(20 * SECOND)
	_clock.restore_state(snapshot)
	_expect_near(material.get_shader_parameter(&"star_rotation"), rotation, "rewind restores exact motion under a different engine scale")
	_expect_equal(mesh.material_override, material, "mesh lease stays stable")

	var sky: Sky = world.environment.sky
	var sky_material: ShaderMaterial = sky.sky_material as ShaderMaterial
	night.target = null
	night.toon_sky = toon
	night.rebind()
	_expect_equal(world.environment.sky, sky, "combined stars retain the sky owner")
	_expect_equal(mesh.material_override, star_source, "changing to combined mode releases the mesh")
	_expect_near(sky_material.get_shader_parameter(&"star_rotation"), rotation, "both branches receive the same motion")
	_expect_equal(sky_material.get_shader_parameter(&"use_zenith_gradient"), true, "ToonSky uses authored native gradient")
	toon.zenith_gradient = null
	cycle.refresh()
	_expect_equal(sky_material.get_shader_parameter(&"use_zenith_gradient"), false, "removing gradient keeps the authored legacy colors")
	var contender := NightSky.new()
	contender.cycle = cycle
	contender.toon_sky = toon
	contender.star_intensity = 4.0
	add_child(contender)
	contender.rebind()
	_expect_near(sky_material.get_shader_parameter(&"star_intensity"), 1.0, "second star client cannot replace the first")
	_clock.set_time_of_day(12, 0)
	var weights: Vector3 = toon.get_weights()
	_expect_near(weights.x + weights.y + weights.z, 1.0, "ToonSky keeps normalized weights")
	_expect_near(sky_material.get_shader_parameter(&"star_visibility"), 0.0, "combined stars fade in daylight")
	_expect_equal(original.sky != sky, true, "source Sky stays separate")
	contender.free()
	var custom_shader := Shader.new()
	custom_shader.code = "shader_type sky; uniform float night_weight; uniform float dusk_weight; uniform float day_weight; void sky() { COLOR = vec3(day_weight, dusk_weight, night_weight); }"
	var custom_source := ShaderMaterial.new()
	custom_source.shader = custom_shader
	world.environment.sky.sky_material = custom_source
	toon.rebind()
	night.rebind()
	var custom_bound: ShaderMaterial = world.environment.sky.sky_material as ShaderMaterial
	_expect_equal(custom_bound != custom_source and custom_bound.shader == custom_shader, true, "legacy sky material is still bound")
	_expect_near(custom_bound.get_shader_parameter(&"day_weight"), weights.z, "legacy shader receives weights without optional uniforms")
	_expect_near(sky_material.get_shader_parameter(&"star_visibility"), 0.0, "superseded shader leaf stops changing")
	night.free()
	mesh.free()
	toon.free()
	cycle.free()
	world.free()


func _test_lamp_hysteresis() -> void:
	_reset_clock(12)
	var cycle := DayNightCycle.new()
	var lamp := StreetLamp.new()
	var bulb := MeshInstance3D.new()
	var surfaces := ArrayMesh.new()
	var first := StandardMaterial3D.new()
	var second := StandardMaterial3D.new()
	var vertices: Array = []
	vertices.resize(Mesh.ARRAY_MAX)
	vertices[Mesh.ARRAY_VERTEX] = PackedVector3Array([Vector3.ZERO, Vector3.RIGHT, Vector3.UP])
	for material: StandardMaterial3D in [first, second]:
		surfaces.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, vertices)
		surfaces.surface_set_material(surfaces.get_surface_count() - 1, material)
	bulb.mesh = surfaces
	var light := OmniLight3D.new()
	add_child(light)
	add_child(bulb)
	add_child(cycle)
	lamp.cycle = cycle
	lamp.lights = [light, light]
	lamp.emissive_mesh = bulb
	add_child(lamp)
	await get_tree().process_frame
	var base: int = 12 * HOUR
	_send_lamp_sample(cycle, -2.0, base, true)
	_expect_near(lamp.get_lighting_blend(), 0.5, "legacy ramp at midpoint remains continuous")
	lamp.use_hysteresis = true
	_send_lamp_sample(cycle, 1.0, base, true)
	_send_lamp_sample(cycle, -4.0, base + SECOND, false)
	_expect_near(light.light_energy, 0.0, "natural latch begins from current output")
	_send_lamp_sample(cycle, -2.0, base + 61 * SECOND, false)
	_expect_near(lamp.get_lighting_blend(), 0.5, "halfway fade holds latch in the band")
	_send_lamp_sample(cycle, 1.0, base + 61 * SECOND, false)
	_expect_near(lamp.get_lighting_blend(), 0.5, "reversal preserves instantaneous output")
	_send_lamp_sample(cycle, -1.0, base + 91 * SECOND, false)
	_expect_near(lamp.get_lighting_blend(), 0.421875, "reverse fade continues in game time")
	_send_lamp_sample(cycle, -1.5, base, true)
	_expect_near(lamp.get_lighting_blend(), 1.0, "snap at midpoint selects ON")
	lamp.emission_surface_index = 1
	lamp.intensity_curve = Curve.new()
	lamp.intensity_curve.add_point(Vector2(0.5, 0.25))
	lamp.rebind()
	_expect_equal(bulb.get_surface_override_material(0), null, "previous surface is released")
	_expect_equal(bulb.get_surface_override_material(1) is StandardMaterial3D, true, "selected surface has an owned override")
	_expect_near(light.light_energy, 0.5, "intensity curve scales final gain once per light")
	_expect_equal(first.emission_enabled or second.emission_enabled, false, "surface sources stay unchanged")
	lamp.free()
	bulb.free()
	light.free()
	cycle.free()


func _send_lamp_sample(cycle: DayNightCycle, elevation: float, stamp: int, snap: bool) -> void:
	cycle._elevation = elevation
	cycle.visual_sample_changed.emit(stamp, snap)


func _test_preview_runtime_isolation() -> void:
	_reset_clock(8)
	var root := Node3D.new()
	var cycle := DayNightCycle.new()
	var mesh := MeshInstance3D.new()
	var camera := Camera3D.new()
	var light := OmniLight3D.new()
	var material := StandardMaterial3D.new()
	mesh.material_override = material
	cycle.name = &"EditorCycle"
	for child: Node in [cycle, mesh, camera, light]:
		root.add_child(child)
		child.owner = root
	add_child(root)
	var log: Array = []
	var scheduler: TimeScheduler = _add_scheduler(log)
	await get_tree().process_frame
	var before: Dictionary = _clock.get_state()
	var scheduler_before: Dictionary = scheduler.get_state()
	cycle.preview_enabled = true
	cycle.preview_hour = 19.0
	cycle.preview_camera = camera
	cycle.preview_geometry = [mesh]
	cycle.preview_lights = [light]
	var clock_changes: int = _change_count
	var preview_samples: Array[int] = []
	cycle.preview_sample_changed.connect(func(stamp: int) -> void: preview_samples.append(stamp))
	cycle.refresh()
	await get_tree().process_frame
	_expect_equal(cycle.get_child_count(true), 0, "runtime preview controls create no temporary nodes")
	_expect_equal(preview_samples, [], "runtime publishes no editor preview samples")
	_expect_equal(_change_count, clock_changes, "preview controls emit no clock changes")
	_expect_equal(_clock.get_state(), before, "preview controls preserve core state")
	_expect_equal(scheduler.get_state(), scheduler_before, "preview controls preserve scheduler state")
	_expect_equal(log, [], "preview controls schedule no occurrences")
	_expect_equal(mesh.material_override, material, "authored material remains assigned")
	var packed := PackedScene.new()
	_expect_equal(packed.pack(root), OK, "fixture can be packed with injected preview values")
	var reopened: Node3D = packed.instantiate() as Node3D
	if reopened != null:
		var reopened_cycle: DayNightCycle = reopened.get_node("EditorCycle") as DayNightCycle
		_expect_equal(reopened_cycle.preview_enabled, false, "preview enabled is excluded from storage")
		_expect_equal(reopened_cycle.preview_hour, 8.0, "preview hour is excluded from storage")
		_expect_equal(reopened_cycle.preview_camera, null, "preview camera is excluded from storage")
		_expect_equal(reopened_cycle.preview_geometry.is_empty() and reopened_cycle.preview_lights.is_empty(), true, "preview mappings are excluded from storage")
		reopened.free()
	else:
		_expect_equal(false, true, "instantiate the packed preview fixture")
	scheduler.free()
	root.free()
#endregion

#region Performance scenarios
func _print_performance_environment() -> void:
	var metadata: Dictionary = {
		"engine": Engine.get_version_info(),
		"os": OS.get_name(),
		"cpu": OS.get_processor_name(),
		"display": DisplayServer.get_name(),
		"renderer": RenderingServer.get_current_rendering_method(),
		"gpu": RenderingServer.get_video_adapter_name(),
		"gpu_vendor": RenderingServer.get_video_adapter_vendor(),
		"graphics_api": RenderingServer.get_video_adapter_api_version(),
		"timer": "Time.get_ticks_usec()",
	}
	print("Time Manager | environment | %s" % JSON.stringify(metadata))


func _read_memory() -> int:
	return int(Performance.get_monitor(Performance.MEMORY_STATIC))


func _report_measurements(label: String, measurements: Dictionary) -> void:
	var summary: Dictionary = {}
	for metric: String in measurements:
		var values: Array = measurements[metric].duplicate()
		if values.is_empty():
			continue
		values.sort()
		@warning_ignore("integer_division")
		var middle: int = values.size() / 2
		var median: float = float(values[middle])
		if values.size() % 2 == 0:
			median = (float(values[middle - 1]) + median) * 0.5
		var p95_index: int = maxi(0, ceili(float(values.size()) * 0.95) - 1)
		summary[metric] = {"samples": values.size(), "median": median, "p95": values[p95_index], "max": values[-1]}
	print("Time Manager | %s | %s" % [label, JSON.stringify(summary)])


func _hash_occurrence(previous: int, index: int, stamp: int) -> int:
	@warning_ignore("integer_division")
	var seconds: int = stamp / SECOND
	return posmod(previous * 31 + index * 17 + seconds, HASH_MODULUS)


func _expected_daily_hash(event_count: int) -> int:
	var digest: int = 0
	for day: int in range(31):
		for tie_group: int in range(2):
			var stamp: int = day * DAY + (tie_group + 1) * SECOND
			for index: int in range(tie_group, event_count, 2):
				digest = _hash_occurrence(digest, index, stamp)
	return digest


func _benchmark_schedule() -> void:
	for event_count: int in [1000, 10000]:
		var expected_digest: int = _expected_daily_hash(event_count)
		for budget: int in [128, 1000]:
			var measurements: Dictionary = {"register_usec": [], "enqueue_usec": [], "drain_usec": [],
				"serialize_usec": [], "peak_spans": [], "memory_delta_bytes": []}
			for trial: int in range(PERFORMANCE_WARMUPS + PERFORMANCE_TRIALS):
				_reset_clock(0)
				var memory_before: int = _read_memory()
				var scheduler := TimeScheduler.new()
				scheduler.max_deliveries_per_frame = 0
				add_child(scheduler)
				await get_tree().process_frame
				var indexes: Dictionary[StringName, int] = {}
				var audit: Dictionary = {"count": 0, "digest": 0, "invalid": false}
				scheduler.occurrence_due.connect(func(id: StringName, first: int, last: int, count: int) -> void:
					if first != last or count != 1:
						audit["invalid"] = true
					audit["count"] += count
					audit["digest"] = _hash_occurrence(audit["digest"], indexes[id], first)
				)
				var started: int = Time.get_ticks_usec()
				var registered: int = 0
				for index: int in range(event_count):
					var id := StringName("event_%d" % index)
					indexes[id] = index
					if scheduler.register_event(id, (index % 2 + 1) * SECOND, DAY) == OK:
						registered += 1
				var register_time: int = Time.get_ticks_usec() - started

				started = Time.get_ticks_usec()
				for _tick: int in range(4):
					_clock._advance_real_usec(SECOND)
				_clock.advance_days(30.0)
				var enqueue_time: int = Time.get_ticks_usec() - started
				var peak: int = scheduler.get_pending_span_count()
				var memory_delta: int = _read_memory() - memory_before

				started = Time.get_ticks_usec()
				var serialized: String = JSON.stringify(scheduler.get_state(), "", true, true)
				var serialize_time: int = Time.get_ticks_usec() - started

				var delivered: int = 0
				var drain_time: int = 0
				var slice_started: int = Time.get_ticks_usec()
				while scheduler.get_pending_span_count() > 0:
					var batch: int = scheduler.deliver_pending(budget)
					if batch == 0:
						break
					delivered += batch
					var slice_elapsed: int = Time.get_ticks_usec() - slice_started
					if slice_elapsed >= PERFORMANCE_DRAIN_SLICE_USEC:
						drain_time += slice_elapsed
						await get_tree().process_frame
						slice_started = Time.get_ticks_usec()
				drain_time += Time.get_ticks_usec() - slice_started
				_expect_equal(registered, event_count, "all events registered")
				_expect_equal(delivered, event_count * 31, "exact delivery total")
				_expect_equal(audit["count"], event_count * 31, "exact callback total")
				_expect_equal(audit["digest"], expected_digest, "chronological and registration tie ordering")
				_expect_equal(audit["invalid"], false, "ordinary deliveries remain single occurrences")
				_expect_equal(scheduler.get_pending_span_count(), 0, "drain empties pending spans")
				_expect_equal(peak, event_count, "repeat lattice remains compressed")
				_expect_equal(not serialized.is_empty(), true, "checkpoint serializes")
				if trial >= PERFORMANCE_WARMUPS:
					measurements["register_usec"].append(register_time)
					measurements["enqueue_usec"].append(enqueue_time)
					measurements["serialize_usec"].append(serialize_time)
					measurements["drain_usec"].append(drain_time)
					measurements["peak_spans"].append(peak)
					measurements["memory_delta_bytes"].append(memory_delta)
				print("Time Manager | P01 | events %d, budget %d, trial %d, count %d, digest %d" %
					[event_count, budget, trial + 1, delivered, int(audit["digest"])])
				scheduler.free()
			_report_measurements("P01 events=%d budget=%d" % [event_count, budget], measurements)


func _benchmark_backlog() -> void:
	var cap: int = TimeScheduler.MAX_PENDING_SPANS
	var pending: Array[Dictionary] = []
	for index: int in range(1, cap):
		var stamp: String = str(index * SECOND)
		pending.append({"id": "coalesce", "first": stamp, "last": stamp, "aggregate": true})
	var measurements: Dictionary = {"rewind_usec": [], "restore_usec": [], "snapshot_bytes": [],
		"peak_spans": [], "memory_delta_bytes": []}
	var expected_digest: int = -1
	for trial: int in range(PERFORMANCE_WARMUPS + PERFORMANCE_TRIALS):
		_reset_clock(0)
		var memory_before: int = _read_memory()
		var occurrences: Array = []
		var scheduler: TimeScheduler = _add_scheduler(occurrences)
		scheduler.register_event(&"coalesce", SECOND, SECOND, TimeScheduler.SkipPolicy.COALESCE, true)
		scheduler.register_event(&"ignore", 3 * SECOND, 3 * SECOND, TimeScheduler.SkipPolicy.IGNORE, true)
		scheduler.register_event(&"all", 5 * SECOND, 5 * SECOND, TimeScheduler.SkipPolicy.DELIVER_ALL, true)
		var baseline: Dictionary = scheduler.get_state()
		var alerts: Array[int] = []
		scheduler.backlog_overflowed.connect(func(limit: int) -> void: alerts.append(limit))
		await get_tree().process_frame

		var started: int = Time.get_ticks_usec()
		for index: int in range(32):
			_clock.advance_seconds(10.0)
			_clock.set_instant_usec((index + 1) * SECOND)
		var rewind_time: int = Time.get_ticks_usec() - started
		var reversed: Dictionary = scheduler.get_state()
		var digest: int = JSON.stringify(reversed, "", true, true).hash()
		if trial == 0:
			expected_digest = digest
		_expect_equal(digest, expected_digest, "repeated rewind snapshot is deterministic")
		var cursors: Dictionary = {}
		for event: Dictionary in reversed["events"]:
			cursors[event["id"]] = str(event["reserved_through"]).to_int()
		var contained: bool = true
		for span: Dictionary in reversed["pending"]:
			if str(span["last"]).to_int() > cursors[span["id"]]:
				contained = false
				break
		_expect_equal(contained, true, "pending spans stay inside reservation cursors")

		_clock.set_instant_usec((cap - 1) * SECOND)
		var near_cap: Dictionary = baseline.duplicate(true)
		near_cap["events"][0]["reserved_through"] = str((cap - 1) * SECOND)
		near_cap["pending"] = pending
		started = Time.get_ticks_usec()
		_expect_equal(scheduler.restore_state(near_cap), OK, "restore a near-cap checkpoint")
		var restore_time: int = Time.get_ticks_usec() - started
		_clock.advance_seconds(1.0)
		var peak: int = scheduler.get_pending_span_count()
		_clock.advance_seconds(1.0)
		_clock.advance_seconds(1.0)
		_expect_equal(peak, cap, "capacity is reached exactly")
		_expect_equal(scheduler.get_pending_span_count(), cap, "overflow preserves the full queue")
		_expect_equal(alerts, [cap], "single fault notification")
		_expect_equal(scheduler.deliver_pending(1000), 0, "faulted delivery stays blocked")
		_expect_equal(occurrences, [], "no automatic delivery while faulted")
		var memory_delta: int = _read_memory() - memory_before
		var snapshot_bytes: int = JSON.stringify(scheduler.get_state(), "", true, true).to_utf8_buffer().size()
		_expect_equal(scheduler.restore_state(baseline), OK, "baseline restore releases the cap")
		_expect_equal(scheduler.is_backlog_overflowed(), false, "baseline clears fault")
		_expect_equal(scheduler.get_pending_span_count(), 0, "baseline clears backlog")
		if trial >= PERFORMANCE_WARMUPS:
			measurements["rewind_usec"].append(rewind_time)
			measurements["restore_usec"].append(restore_time)
			measurements["snapshot_bytes"].append(snapshot_bytes)
			measurements["peak_spans"].append(peak)
			measurements["memory_delta_bytes"].append(memory_delta)
		scheduler.free()
	_report_measurements("P02 reversals=32 checkpoint=%d" % cap, measurements)


func _benchmark_lamps() -> void:
	var material := StandardMaterial3D.new()
	var mesh := SphereMesh.new()
	mesh.material = material
	var measurements: Dictionary = {"binding_usec": [], "samples_usec": [], "owned_materials": [], "memory_delta_bytes": []}
	for trial: int in range(PERFORMANCE_WARMUPS + PERFORMANCE_TRIALS):
		_reset_clock(12)
		var memory_before: int = _read_memory()
		var root := Node.new()
		add_child(root)
		var cycles: Array[DayNightCycle] = []
		var bulbs: Array[MeshInstance3D] = []
		var lamps: Array[StreetLamp] = []
		for instance: int in range(2):
			var viewport := SubViewport.new()
			viewport.world_3d = World3D.new()
			root.add_child(viewport)
			var cycle := DayNightCycle.new()
			cycle.offset_minutes = 720 * instance
			cycle.update_interval_seconds = 0.0
			viewport.add_child(cycle)
			cycles.append(cycle)
			for index: int in range(500):
				var bulb := MeshInstance3D.new()
				bulb.mesh = mesh
				viewport.add_child(bulb)
				bulbs.append(bulb)
				var lamp := StreetLamp.new()
				lamp.cycle = cycle
				lamp.emissive_mesh = bulb
				lamp.use_hysteresis = index % 2 == 0
				if index % 2 == 0:
					var light := OmniLight3D.new()
					light.shadow_enabled = index % 4 == 0
					light.visible = index % 8 == 0
					viewport.add_child(light)
					lamp.lights = [light]
				viewport.add_child(lamp)
				lamps.append(lamp)
		var started: int = Time.get_ticks_usec()
		for cycle: DayNightCycle in cycles:
			cycle.rebind()
		for lamp: StreetLamp in lamps:
			lamp.rebind()
		var binding_time: int = Time.get_ticks_usec() - started
		var materials: Dictionary[int, int] = {}
		for bulb: MeshInstance3D in bulbs:
			var owned: Material = bulb.get_surface_override_material(0)
			if owned != null:
				materials[bulb.get_instance_id()] = owned.get_instance_id()
		started = Time.get_ticks_usec()
		for hour: int in [18, 0, 6, 12, 18, 0, 12, 0]:
			_clock.set_time_of_day(hour, 0)
		var sample_time: int = Time.get_ticks_usec() - started
		var stable: bool = materials.size() == 1000
		var illuminated: int = 0
		for bulb: MeshInstance3D in bulbs:
			var clone: StandardMaterial3D = bulb.get_surface_override_material(0) as StandardMaterial3D
			if clone == null or materials.get(bulb.get_instance_id(), 0) != clone.get_instance_id():
				stable = false
			elif is_equal_approx(clone.emission_energy_multiplier, 2.0):
				illuminated += 1
		_expect_equal(stable, true, "one stable override for each of the 1,000 lamps")
		_expect_equal(illuminated, 500, "exactly one world's lamps illuminate at midnight")
		_expect_equal(material.emission_enabled, false, "shared material stays unmodified")
		if trial >= PERFORMANCE_WARMUPS:
			measurements["binding_usec"].append(binding_time)
			measurements["samples_usec"].append(sample_time)
			measurements["owned_materials"].append(materials.size())
			measurements["memory_delta_bytes"].append(_read_memory() - memory_before)
		root.free()
		await get_tree().process_frame
	_report_measurements("P03 lamps=1000 worlds=2", measurements)


func _benchmark_sky() -> void:
	if DisplayServer.get_name() == "headless":
		print("Time Manager | P04 | pending, desktop rendering is required")
		return
	var frame_count: int = 300
	var warmup_frames: int = 60
	var container := SubViewportContainer.new()
	container.size = Vector2(640.0, 360.0)
	container.stretch = true
	add_child(container)
	var viewport := SubViewport.new()
	viewport.world_3d = World3D.new()
	viewport.size = Vector2i(640, 360)
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	container.add_child(viewport)
	var viewport_rid: RID = viewport.get_viewport_rid()
	var has_render_timing: bool = RenderingServer.has_method(&"viewport_set_measure_render_time") \
		and RenderingServer.has_method(&"viewport_get_measured_render_time_cpu") \
		and RenderingServer.has_method(&"viewport_get_measured_render_time_gpu")
	if has_render_timing:
		RenderingServer.call(&"viewport_set_measure_render_time", viewport_rid, true)
	var world := WorldEnvironment.new()
	world.environment = _make_toon_environment()
	viewport.add_child(world)
	var camera := Camera3D.new()
	viewport.add_child(camera)
	camera.make_current()
	var cycle := DayNightCycle.new()
	cycle.world_environment = world
	viewport.add_child(cycle)
	var toon := ToonSky.new()
	toon.cycle = cycle
	toon.world_environment = world
	viewport.add_child(toon)
	var mesh := MeshInstance3D.new()
	var sphere := SphereMesh.new()
	sphere.radius = 32.0
	sphere.height = 64.0
	mesh.mesh = sphere
	mesh.material_override = _make_star_material()
	mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	viewport.add_child(mesh)
	var night := NightSky.new()
	night.cycle = cycle
	viewport.add_child(night)
	var occurrences: Array = []
	var scheduler: TimeScheduler = _add_scheduler(occurrences)
	await get_tree().process_frame
	for hour: int in [0, 12]:
		for cadence: float in [0.1, 0.0]:
			for combined: bool in [false, true]:
				for motion: bool in [false, true]:
					_reset_clock(hour)
					mesh.visible = not combined
					cycle.update_interval_seconds = cadence
					night.target = null if combined else mesh
					night.toon_sky = toon if combined else null
					night.rotation_period_days = 3.0 if motion else 0.0
					night.twinkle_strength = 0.5 if motion else 0.0
					night.rebind()
					var sky: Sky = world.environment.sky
					var material: ShaderMaterial = (sky.sky_material if combined else mesh.material_override) as ShaderMaterial
					var timings: Dictionary = {"frame_usec": [], "viewport_cpu_msec": [], "viewport_gpu_msec": []}
					var started: int = Time.get_ticks_usec()
					for frame: int in range(warmup_frames + frame_count):
						if motion:
							_clock._advance_real_usec(10 * SECOND)
						await get_tree().process_frame
						var now: int = Time.get_ticks_usec()
						if frame >= warmup_frames:
							timings["frame_usec"].append(now - started)
							if has_render_timing:
								var cpu: float = RenderingServer.call(&"viewport_get_measured_render_time_cpu", viewport_rid)
								var gpu: float = RenderingServer.call(&"viewport_get_measured_render_time_gpu", viewport_rid)
								if cpu > 0.0:
									timings["viewport_cpu_msec"].append(cpu)
								if gpu > 0.0:
									timings["viewport_gpu_msec"].append(gpu)
						started = now
					var expected: float = TAU * float(posmod(cycle.get_sample_instant_usec(), 3 * DAY)) / float(3 * DAY) if motion else 0.0
					_expect_near(material.get_shader_parameter(&"star_rotation"), expected, "renderer fixture receives exact rotation")
					var phase: float = float(posmod(cycle.get_sample_instant_usec(), 30 * SECOND)) / float(30 * SECOND) if motion else 0.0
					_expect_near(material.get_shader_parameter(&"star_twinkle_phase"), phase, "renderer fixture receives exact twinkle phase")
					_expect_equal(world.environment.sky, sky, "sky identity stays stable")
					_expect_equal((sky.sky_material if combined else mesh.material_override), material, "star material identity stays stable")
					_expect_equal(occurrences, [], "visual sampling emits no scheduled occurrences")
					_report_measurements("P04 hour=%d cadence=%.2f combined=%s motion=%s sky_mode=%d" %
						[hour, cadence, combined, motion, sky.process_mode], timings)
	scheduler.free()
	container.free()
#endregion
