extends Node
## Authoritative game clock. All mutations must occur on the main thread.

#region Signals
signal time_changed(previous_usec: int, current_usec: int, reason: ChangeReason)
signal minute_changed(hour: int, minute: int)
signal hour_changed(hour: int)
signal day_changed(day_number: int)
signal day_night_boundaries_changed(sunrise_usec: int, sunset_usec: int)
signal day_phase_changed(phase: DayPhase)
signal speed_multiplier_changed(multiplier: float)
signal pause_changed(paused: bool)
signal automatic_advance_changed(enabled: bool)
## Integration hook before public RESTORE signals. The clock is still guarded.
signal state_restore_committing()
## The previous clock values are already visible. The clock is still guarded.
signal state_restore_cancelled()
#endregion

#region Enums
enum ChangeReason { TICK, SKIP, SET, RESTORE, NEW_GAME }
enum DayPhase { NIGHT, DAWN, MORNING, AFTERNOON, EVENING, DUSK }
#endregion

#region Constants
const USEC_PER_SECOND: int = 1_000_000
const USEC_PER_MINUTE: int = 60_000_000
const USEC_PER_HOUR: int = 3_600_000_000
const SECONDS_PER_DAY: int = 24 * 60 * 60
const USEC_PER_DAY: int = SECONDS_PER_DAY * USEC_PER_SECOND
const MAX_DAY: int = 3_652_059
const MAX_INSTANT_USEC: int = MAX_DAY * USEC_PER_DAY - 1
const MAX_SPEED: float = 100.0
const MIN_DURATION_MINUTES: float = 0.1
const MAX_DURATION_MINUTES: float = 1_000_000.0
## Default logical boundaries. Use the queries for the active boundaries.
const DAWN_USEC: int = 6 * USEC_PER_HOUR
const DUSK_USEC: int = 18 * USEC_PER_HOUR
const _FRACTION_DIGIT_BITS: int = 20
const _FRACTION_DIGIT_BASE: int = 1 << _FRACTION_DIGIT_BITS
const _FRACTION_DIGIT_MASK: int = _FRACTION_DIGIT_BASE - 1
#endregion

#region Private Properties
class ClockState:
	var instant_usec: int
	var fraction_usec: float
	var speed: float
	var paused: bool
	var automatic_advance: bool
	var rate_mode: TimeSettings.RateMode
	var day_duration_minutes: float
	var night_duration_minutes: float
	var sunrise_usec: int
	var sunset_usec: int


var _instant_usec: int = 8 * USEC_PER_HOUR
var _fraction_usec: float = 0.0
var _rate_mode: TimeSettings.RateMode = TimeSettings.RateMode.CONSTANT
var _day_duration_minutes: float = 20.0
var _night_duration_minutes: float = 10.0
var _sunrise_usec: int = DAWN_USEC
var _sunset_usec: int = DUSK_USEC
var _start_day: int = 1
var _start_hour: int = 8
var _start_minute: int = 0
var _speed_multiplier: float = 1.0
var _paused: bool = false
var _automatic_advance: bool = true
var _attached: bool = false
var _last_tick_usec: int = 0
var _was_running: bool = false
var _suspended: bool = false
var _dispatching: bool = false
var _restore_rollback: ClockState
var _session_revision: int = 0
var _restore_revision: int = 0
#endregion

#region Lifecycle
func _enter_tree() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	_attached = true
	_rebase()


func _exit_tree() -> void:
	_attached = false
	_rebase()
	if is_restoring_state() and not _dispatching:
		cancel_state_restore()


func _process(_delta: float) -> void:
	var now: int = Time.get_ticks_usec()
	var running: bool = is_running()
	var elapsed: int = maxi(0, now - _last_tick_usec)
	_last_tick_usec = now
	var previously_running: bool = _was_running
	_was_running = running
	if running and previously_running and elapsed > 0:
		var result: Error = _advance_real_usec(elapsed)
		if result == ERR_INVALID_PARAMETER:
			push_error("Time Manager: automatic advancement reached its supported range.")
			pause()


func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_PAUSED:
		_suspended = true
		_rebase()
	elif what == NOTIFICATION_APPLICATION_RESUMED:
		_suspended = false
		_rebase()
#endregion

#region Public Queries
## Returns the absolute nonnegative game timestamp in microseconds.
func get_instant_usec() -> int:
	return _instant_usec


func get_day_number() -> int:
	return _quotient(_instant_usec, USEC_PER_DAY) + 1


func get_week_number() -> int:
	return _quotient(get_day_number() - 1, 7) + 1


## Monday = 0, Sunday = 6, independent of optional calendar rules.
func get_weekday_index() -> int:
	return (get_day_number() - 1) % 7


func get_seconds_of_day() -> float:
	return float(_instant_usec % USEC_PER_DAY) / float(USEC_PER_SECOND)


func get_hour() -> int:
	return _quotient(_instant_usec % USEC_PER_DAY, USEC_PER_HOUR)


func get_minute() -> int:
	return _quotient(_instant_usec % USEC_PER_HOUR, USEC_PER_MINUTE)


func get_second() -> int:
	return _quotient(_instant_usec % USEC_PER_MINUTE, USEC_PER_SECOND)


func get_day_progress() -> float:
	return float(_instant_usec % USEC_PER_DAY) / float(USEC_PER_DAY)


func get_formatted_time(include_seconds: bool = false) -> String:
	var hours_minutes: String = "%02d:%02d" % [get_hour(), get_minute()]
	return "%s:%02d" % [hours_minutes, get_second()] if include_seconds else hours_minutes


## Detached effective settings, with the most recent new-game start fields.
func get_settings() -> TimeSettings:
	var settings: TimeSettings = TimeSettings.new()
	settings.start_day = _start_day
	settings.start_hour = _start_hour
	settings.start_minute = _start_minute
	settings.rate_mode = _rate_mode
	settings.day_duration_minutes = _day_duration_minutes
	settings.night_duration_minutes = _night_duration_minutes
	settings.sunrise_hour = float(_sunrise_usec) / float(USEC_PER_HOUR)
	settings.sunset_hour = float(_sunset_usec) / float(USEC_PER_HOUR)
	settings.speed_multiplier = _speed_multiplier
	settings.start_paused = _paused
	settings.automatic_advance = _automatic_advance
	return settings


func is_between_hours(from_hour: float, to_hour: float) -> bool:
	var from_usec: int = _hour_to_usec(from_hour)
	var to_usec: int = _hour_to_usec(to_hour)
	if from_usec < 0 or to_usec < 0:
		return false
	return posmod(_instant_usec % USEC_PER_DAY - from_usec, USEC_PER_DAY) < posmod(to_usec - from_usec, USEC_PER_DAY)


func is_day() -> bool:
	return _day_ring_position(_instant_usec) < _day_length_usec()


func is_night() -> bool:
	return not is_day()


func get_sunrise_usec() -> int:
	return _sunrise_usec


func get_sunset_usec() -> int:
	return _sunset_usec


func get_day_phase() -> DayPhase:
	return _phase_at(_instant_usec)


func get_speed_multiplier() -> float:
	return _speed_multiplier


func get_rate_mode() -> TimeSettings.RateMode:
	return _rate_mode


func is_paused() -> bool:
	return _paused


func is_automatic_advance_enabled() -> bool:
	return _automatic_advance


## Effective real-time progression; manual commands remain available while paused.
func is_running() -> bool:
	return _attached and not get_tree().paused and _automatic_advance and not _paused \
		and not _suspended and not is_restoring_state() and _speed_multiplier > 0.0
#endregion

#region Public Clock Control
## Validates and copies the settings, then starts a new session.
func start_new_game(settings: TimeSettings) -> Error:
	if _is_busy():
		return ERR_BUSY
	if settings == null or not _valid_settings(settings):
		return ERR_INVALID_PARAMETER
	var sunrise: int = _hour_to_usec(settings.sunrise_hour)
	var sunset: int = _hour_to_usec(settings.sunset_hour)
	if sunrise < 0 or sunset < 0 or sunrise == sunset:
		return ERR_INVALID_PARAMETER
	var previous: ClockState = _capture_clock_state()
	_start_day = settings.start_day
	_start_hour = settings.start_hour
	_start_minute = settings.start_minute
	_rate_mode = settings.rate_mode
	_day_duration_minutes = settings.day_duration_minutes
	_night_duration_minutes = settings.night_duration_minutes
	_sunrise_usec = sunrise
	_sunset_usec = sunset
	_speed_multiplier = settings.speed_multiplier
	_paused = settings.start_paused
	_automatic_advance = settings.automatic_advance
	_instant_usec = (settings.start_day - 1) * USEC_PER_DAY + settings.start_hour * USEC_PER_HOUR + settings.start_minute * USEC_PER_MINUTE
	_fraction_usec = 0.0
	_rebase()
	_publish(previous.instant_usec, ChangeReason.NEW_GAME, previous)
	return OK


## Changes the rate policy without reinitializing the timeline or fractional remainder.
func set_rate_mode(mode: TimeSettings.RateMode, day_minutes: float = 20.0, night_minutes: float = 10.0) -> Error:
	if _is_busy():
		return ERR_BUSY
	if not _valid_rate(mode, day_minutes, night_minutes):
		return ERR_INVALID_PARAMETER
	if _rate_mode == mode and _day_duration_minutes == day_minutes and _night_duration_minutes == night_minutes:
		return OK
	_rate_mode = mode
	_day_duration_minutes = day_minutes
	_night_duration_minutes = night_minutes
	_rebase()
	return OK


## Changes the logical day window without moving the clock.
func set_day_night_boundaries(sunrise_hour: float, sunset_hour: float) -> Error:
	if _is_busy():
		return ERR_BUSY
	var sunrise: int = _hour_to_usec(sunrise_hour)
	var sunset: int = _hour_to_usec(sunset_hour)
	if sunrise < 0 or sunset < 0 or sunrise == sunset:
		return ERR_INVALID_PARAMETER
	if sunrise == _sunrise_usec and sunset == _sunset_usec:
		return OK
	var previous_phase: DayPhase = get_day_phase()
	_sunrise_usec = sunrise
	_sunset_usec = sunset
	_rebase()
	_dispatching = true
	day_night_boundaries_changed.emit(_sunrise_usec, _sunset_usec)
	var phase: DayPhase = get_day_phase()
	if phase != previous_phase:
		day_phase_changed.emit(phase)
	_dispatching = false
	return OK


func set_speed_multiplier(multiplier: float) -> Error:
	if _is_busy():
		return ERR_BUSY
	if not _valid_speed(multiplier):
		return ERR_INVALID_PARAMETER
	if multiplier == _speed_multiplier:
		return OK
	_speed_multiplier = multiplier
	_rebase()
	_dispatching = true
	speed_multiplier_changed.emit(multiplier)
	_dispatching = false
	return OK


func set_automatic_advance(enabled: bool) -> Error:
	if _is_busy():
		return ERR_BUSY
	if enabled == _automatic_advance:
		return OK
	_automatic_advance = enabled
	_rebase()
	_dispatching = true
	automatic_advance_changed.emit(enabled)
	_dispatching = false
	return OK


func pause() -> Error:
	return _set_paused(true)


func resume() -> Error:
	return _set_paused(false)
#endregion

#region Public Timeline Control
## Sets a time within the current absolute day; does not replay events.
func set_time_of_day(hour: int, minute: int, second: int = 0) -> Error:
	if _is_busy():
		return ERR_BUSY
	if not _valid_time(hour, minute, second):
		return ERR_INVALID_PARAMETER
	return set_instant_usec(_instant_usec - _instant_usec % USEC_PER_DAY + hour * USEC_PER_HOUR + minute * USEC_PER_MINUTE + second * USEC_PER_SECOND)


func set_instant_usec(instant_usec: int) -> Error:
	if _is_busy():
		return ERR_BUSY
	if instant_usec < 0 or instant_usec > MAX_INSTANT_USEC:
		return ERR_INVALID_PARAMETER
	if instant_usec == _instant_usec:
		return OK
	_fraction_usec = 0.0
	_rebase()
	_commit(instant_usec, ChangeReason.SET)
	return OK


## Advances game seconds (not real seconds), independent of the rate policy.
func advance_seconds(game_seconds: float) -> Error:
	if _is_busy():
		return ERR_BUSY
	if not is_finite(game_seconds) or game_seconds < 0.0:
		return ERR_INVALID_PARAMETER
	var max_whole_seconds: int = _quotient(MAX_INSTANT_USEC - _instant_usec, USEC_PER_SECOND)
	if game_seconds >= float(max_whole_seconds + 1):
		return ERR_INVALID_PARAMETER
	var whole_seconds: int = int(game_seconds)
	var partial_usec: float = (game_seconds - float(whole_seconds)) * float(USEC_PER_SECOND) + _fraction_usec
	var partial_whole: int = int(partial_usec)
	var whole: int = whole_seconds * USEC_PER_SECOND
	if partial_whole > MAX_INSTANT_USEC - _instant_usec - whole:
		return ERR_INVALID_PARAMETER
	var fraction: float = partial_usec - float(partial_whole)
	return _apply_advance(whole + partial_whole, fraction, ChangeReason.SKIP)


func advance_minutes(minutes: float) -> Error:
	return advance_seconds(minutes * (float(USEC_PER_MINUTE) / float(USEC_PER_SECOND)))


func advance_hours(hours: float) -> Error:
	return advance_seconds(hours * (float(USEC_PER_HOUR) / float(USEC_PER_SECOND)))


func advance_days(days: float) -> Error:
	return advance_seconds(days * float(SECONDS_PER_DAY))


## Selects the strictly next occurrence, including the following day on equality.
func skip_to_hour(hour: int, minute: int = 0) -> Error:
	if _is_busy():
		return ERR_BUSY
	if not _valid_time(hour, minute, 0):
		return ERR_INVALID_PARAMETER
	var target: int = _instant_usec - _instant_usec % USEC_PER_DAY + hour * USEC_PER_HOUR + minute * USEC_PER_MINUTE
	if target <= _instant_usec:
		if USEC_PER_DAY > MAX_INSTANT_USEC - target:
			return ERR_INVALID_PARAMETER
		target += USEC_PER_DAY
	_fraction_usec = 0.0
	_rebase()
	_commit(target, ChangeReason.SKIP)
	return OK
#endregion

#region Public State Integration
## Complete active clock state. Calendar and bootstrap configuration remain external.
func get_state() -> Dictionary[String, Variant]:
	return {
		"day_number": get_day_number(),
		"usec_of_day": _instant_usec % USEC_PER_DAY,
		"fraction_usec": _fraction_usec,
		"speed_multiplier": _speed_multiplier,
		"paused": _paused,
		"automatic_advance": _automatic_advance,
		"rate": {
			"mode": int(_rate_mode),
			"day_duration_minutes": _day_duration_minutes,
			"night_duration_minutes": _night_duration_minutes,
			"sunrise_usec": _sunrise_usec,
			"sunset_usec": _sunset_usec,
		},
	}


## A pending restore remains guarded through commit and cancellation signals.
func is_restoring_state() -> bool:
	return _restore_rollback != null


## A silent restore blocks all writes until it is committed or cancelled.
func restore_state(state: Dictionary, notify: bool = true) -> Error:
	if _is_busy():
		return ERR_BUSY
	var candidate: ClockState = _parse_clock_state(state)
	if candidate == null:
		return ERR_INVALID_DATA
	_restore_rollback = _capture_clock_state()
	_install_clock_state(candidate)
	_rebase()
	if notify:
		return notify_state_restored()
	return OK


func notify_state_restored() -> Error:
	if _dispatching:
		return ERR_BUSY
	if not is_restoring_state():
		return ERR_UNCONFIGURED
	_publish(_restore_rollback.instant_usec, ChangeReason.RESTORE, _restore_rollback)
	_restore_rollback = null
	_rebase()
	return OK


func cancel_state_restore() -> Error:
	if _dispatching:
		return ERR_BUSY
	if not is_restoring_state():
		return ERR_UNCONFIGURED
	_install_clock_state(_restore_rollback)
	_dispatching = true
	state_restore_cancelled.emit()
	_dispatching = false
	_restore_rollback = null
	_rebase()
	return OK
#endregion

#region Private State Integration
func _parse_clock_state(state: Dictionary) -> ClockState:
	if not _valid_integral(state.get("day_number"), 1, MAX_DAY) \
		or not _valid_integral(state.get("usec_of_day"), 0, USEC_PER_DAY - 1):
		return null
	var speed: Variant = state.get("speed_multiplier")
	if not _is_number(speed) or not _valid_speed(float(speed)) or not state.get("paused") is bool:
		return null
	var fraction: Variant = state.get("fraction_usec")
	if not _is_number(fraction) or not is_finite(float(fraction)) or float(fraction) < 0.0 or float(fraction) >= 1.0:
		return null
	if not state.get("automatic_advance") is bool or not state.get("rate") is Dictionary:
		return null
	var rate: Dictionary = state["rate"]
	if not _valid_integral(rate.get("mode"), TimeSettings.RateMode.CONSTANT, TimeSettings.RateMode.DAY_NIGHT) \
		or not _valid_integral(rate.get("sunrise_usec"), 0, USEC_PER_DAY - 1) \
		or not _valid_integral(rate.get("sunset_usec"), 0, USEC_PER_DAY - 1):
		return null
	var mode: TimeSettings.RateMode = int(rate["mode"]) as TimeSettings.RateMode
	var sunrise: int = int(rate["sunrise_usec"])
	var sunset: int = int(rate["sunset_usec"])
	var day_duration: Variant = rate.get("day_duration_minutes")
	var night_duration: Variant = rate.get("night_duration_minutes")
	if sunrise == sunset or not _is_number(day_duration) or not _is_number(night_duration) \
		or not _valid_rate(mode, float(day_duration), float(night_duration)):
		return null
	var candidate: ClockState = ClockState.new()
	candidate.instant_usec = (int(state["day_number"]) - 1) * USEC_PER_DAY + int(state["usec_of_day"])
	candidate.speed = float(speed)
	candidate.paused = bool(state["paused"])
	candidate.fraction_usec = float(fraction)
	candidate.automatic_advance = bool(state["automatic_advance"])
	candidate.rate_mode = mode
	candidate.day_duration_minutes = float(day_duration)
	candidate.night_duration_minutes = float(night_duration)
	candidate.sunrise_usec = sunrise
	candidate.sunset_usec = sunset
	return candidate


func _capture_clock_state() -> ClockState:
	var state: ClockState = ClockState.new()
	state.instant_usec = _instant_usec
	state.fraction_usec = _fraction_usec
	state.speed = _speed_multiplier
	state.paused = _paused
	state.automatic_advance = _automatic_advance
	state.rate_mode = _rate_mode
	state.day_duration_minutes = _day_duration_minutes
	state.night_duration_minutes = _night_duration_minutes
	state.sunrise_usec = _sunrise_usec
	state.sunset_usec = _sunset_usec
	return state


func _install_clock_state(state: ClockState) -> void:
	_instant_usec = state.instant_usec
	_fraction_usec = state.fraction_usec
	_speed_multiplier = state.speed
	_paused = state.paused
	_automatic_advance = state.automatic_advance
	_rate_mode = state.rate_mode
	_day_duration_minutes = state.day_duration_minutes
	_night_duration_minutes = state.night_duration_minutes
	_sunrise_usec = state.sunrise_usec
	_sunset_usec = state.sunset_usec
#endregion

#region Private Time Math
## Integer division is intentional: all authoritative indices are integral.
@warning_ignore("integer_division")
func _quotient(value: int, divisor: int) -> int:
	return value / divisor


func _hour_to_usec(hour: float) -> int:
	if not is_finite(hour) or hour < 0.0 or hour > 24.0:
		return -1
	return posmod(int(roundf(hour * float(USEC_PER_HOUR))), USEC_PER_DAY)


func _day_ring_position(instant_usec: int) -> int:
	return posmod(instant_usec % USEC_PER_DAY - _sunrise_usec, USEC_PER_DAY)


func _day_length_usec() -> int:
	return posmod(_sunset_usec - _sunrise_usec, USEC_PER_DAY)


func _phase_at(instant_usec: int) -> DayPhase:
	var position: int = _day_ring_position(instant_usec)
	var daylight: int = _day_length_usec()
	if position < daylight:
		if position < _quotient(daylight, 2):
			return DayPhase.MORNING
		if position < _quotient(5 * daylight, 6):
			return DayPhase.AFTERNOON
		return DayPhase.EVENING
	var night_length: int = USEC_PER_DAY - daylight
	var after_sunset: int = position - daylight
	var twilight: int = mini(30 * USEC_PER_MINUTE, _quotient(night_length, 4))
	if after_sunset < twilight:
		return DayPhase.DUSK
	if after_sunset >= night_length - twilight:
		return DayPhase.DAWN
	return DayPhase.NIGHT


## Integrates real microseconds analytically across rate boundaries.
## Internal deterministic seam used by headless tests, not a public clock API.
func _advance_real_usec(elapsed_usec: int) -> Error:
	if _is_busy():
		return ERR_BUSY
	if elapsed_usec < 0:
		return ERR_INVALID_PARAMETER
	if elapsed_usec == 0 or _speed_multiplier == 0.0:
		return OK
	var room: int = MAX_INSTANT_USEC - _instant_usec
	if _rate_mode == TimeSettings.RateMode.CONSTANT:
		return _advance_constant_usec(elapsed_usec, room)
	return _advance_day_night_usec(elapsed_usec, room)


func _advance_constant_usec(elapsed_usec: int, room: int) -> Error:
	var whole_speed: int = int(_speed_multiplier)
	if whole_speed > 0 and elapsed_usec > _quotient(room, whole_speed):
		return ERR_INVALID_PARAMETER
	var whole: int = elapsed_usec * whole_speed
	var fractional_speed: float = _speed_multiplier - float(whole_speed)
	if fractional_speed == 0.0:
		return _apply_advance(whole, _fraction_usec, ChangeReason.TICK)

	var fractional_room: int = room - whole
	var fractional_whole: int = 0
	var fraction: float = 0.0
	# Evaluate elapsed * fractional_speed in four base-2^20 digits. Each
	# product stays bounded even when elapsed cannot be represented exactly as a float.
	for shift: int in range(3 * _FRACTION_DIGIT_BITS, -1, -_FRACTION_DIGIT_BITS):
		var digit: int = (elapsed_usec >> shift) & _FRACTION_DIGIT_MASK
		var product: float = fraction * float(_FRACTION_DIGIT_BASE) + float(digit) * fractional_speed
		var carry: int = int(product)
		if carry > fractional_room or fractional_whole > _quotient(fractional_room - carry, _FRACTION_DIGIT_BASE):
			return ERR_INVALID_PARAMETER
		fractional_whole = fractional_whole * _FRACTION_DIGIT_BASE + carry
		fraction = product - float(carry)
	return _apply_advance(whole + fractional_whole, fraction + _fraction_usec, ChangeReason.TICK)


func _advance_day_night_usec(elapsed_usec: int, room: int) -> Error:
	var day_duration_usec: float = _day_duration_minutes * float(USEC_PER_MINUTE)
	var night_duration_usec: float = _night_duration_minutes * float(USEC_PER_MINUTE)
	var period: float = day_duration_usec + night_duration_usec
	var daylight_usec: int = _day_length_usec()
	var day_rate: float = float(daylight_usec) / day_duration_usec
	var night_rate: float = float(USEC_PER_DAY - daylight_usec) / night_duration_usec
	var effective_elapsed: float = float(elapsed_usec) * _speed_multiplier
	var remaining: float = fmod(effective_elapsed, period)
	# Each full cycle advances one exact game day from any starting position.
	var cycles: float = roundf((effective_elapsed - remaining) / period)
	if cycles > float(_quotient(room, USEC_PER_DAY)):
		return ERR_INVALID_PARAMETER
	var whole: int = int(cycles) * USEC_PER_DAY
	var fraction: float = _fraction_usec
	var position: int = _day_ring_position(_instant_usec)
	for segment: int in range(3):
		if remaining <= 0.0:
			break
		var daylight: bool = position < daylight_usec
		var boundary: int = daylight_usec if daylight else USEC_PER_DAY
		var rate: float = day_rate if daylight else night_rate
		var distance: int = boundary - position
		var needed: float = (float(distance) - fraction) / rate
		var step: int
		if remaining >= needed:
			step = distance
			fraction = 0.0
			position = boundary % USEC_PER_DAY
			remaining = maxf(0.0, remaining - needed)
		else:
			var partial: float = remaining * rate + fraction
			step = mini(int(partial), distance)
			fraction = partial - float(step) if step < distance else 0.0
			remaining = 0.0
		if step > room - whole:
			return ERR_INVALID_PARAMETER
		whole += step
	if remaining > 0.0 and remaining > _four_ulps(period):
		return ERR_INVALID_PARAMETER
	return _apply_advance(whole, fraction, ChangeReason.TICK)


func _four_ulps(value: float) -> float:
	# Correct log rounding next to a power of two before measuring the spacing.
	var power_of_two: float = pow(2.0, floorf(log(value) / log(2.0)))
	if power_of_two > value:
		power_of_two *= 0.5
	elif power_of_two * 2.0 <= value:
		power_of_two *= 2.0
	return power_of_two / float(1 << 50)


func _apply_advance(whole: int, fraction: float, reason: ChangeReason) -> Error:
	var carry: int = int(fraction)
	if carry > MAX_INSTANT_USEC - _instant_usec - whole:
		return ERR_INVALID_PARAMETER
	_fraction_usec = fraction - float(carry)
	whole += carry
	if whole > 0:
		if reason == ChangeReason.SKIP:
			_rebase()
		_commit(_instant_usec + whole, reason)
	return OK
#endregion

#region Private Mutation and Validation
func _get_session_revision() -> int:
	return _session_revision


func _get_restore_revision() -> int:
	return _restore_revision


func _can_stage_restore() -> bool:
	return is_restoring_state() and not _dispatching


func _rebase() -> void:
	_last_tick_usec = Time.get_ticks_usec() if _attached else 0
	_was_running = is_running()


func _is_busy() -> bool:
	return _dispatching or is_restoring_state()


func _set_paused(value: bool) -> Error:
	if _is_busy():
		return ERR_BUSY
	if value == _paused:
		return OK
	_paused = value
	_rebase()
	_dispatching = true
	pause_changed.emit(value)
	_dispatching = false
	return OK


func _commit(value: int, reason: ChangeReason) -> void:
	if value == _instant_usec:
		return
	var previous: int = _instant_usec
	_instant_usec = value
	_publish(previous, reason)


func _publish(previous: int, reason: ChangeReason, previous_state: ClockState = null) -> void:
	_dispatching = true
	if reason == ChangeReason.RESTORE:
		_restore_revision += 1
		state_restore_committing.emit()
	elif reason == ChangeReason.NEW_GAME:
		_session_revision += 1
	var full: bool = reason == ChangeReason.RESTORE or reason == ChangeReason.NEW_GAME
	time_changed.emit(previous, _instant_usec, reason)
	if full or _quotient(previous, USEC_PER_DAY) != _quotient(_instant_usec, USEC_PER_DAY):
		day_changed.emit(get_day_number())
	if full or _quotient(previous, USEC_PER_HOUR) != _quotient(_instant_usec, USEC_PER_HOUR):
		hour_changed.emit(get_hour())
	if full or _quotient(previous, USEC_PER_MINUTE) != _quotient(_instant_usec, USEC_PER_MINUTE):
		minute_changed.emit(get_hour(), get_minute())
	if previous_state != null and (previous_state.sunrise_usec != _sunrise_usec or previous_state.sunset_usec != _sunset_usec):
		day_night_boundaries_changed.emit(_sunrise_usec, _sunset_usec)
	var phase: DayPhase = get_day_phase()
	if full or _phase_at(previous) != phase:
		day_phase_changed.emit(phase)
	if previous_state != null:
		if previous_state.speed != _speed_multiplier:
			speed_multiplier_changed.emit(_speed_multiplier)
		if previous_state.paused != _paused:
			pause_changed.emit(_paused)
		if previous_state.automatic_advance != _automatic_advance:
			automatic_advance_changed.emit(_automatic_advance)
	_dispatching = false


func _valid_time(hour: int, minute: int, second: int) -> bool:
	return hour >= 0 and hour < 24 and minute >= 0 and minute < 60 and second >= 0 and second < 60


func _valid_speed(value: float) -> bool:
	return is_finite(value) and value >= 0.0 and value <= MAX_SPEED


func _valid_duration(value: float) -> bool:
	return is_finite(value) and value >= MIN_DURATION_MINUTES and value <= MAX_DURATION_MINUTES


func _valid_rate(mode: TimeSettings.RateMode, day_minutes: float, night_minutes: float) -> bool:
	return (mode == TimeSettings.RateMode.CONSTANT or mode == TimeSettings.RateMode.DAY_NIGHT) \
		and _valid_duration(day_minutes) and _valid_duration(night_minutes)


func _valid_settings(settings: TimeSettings) -> bool:
	return settings.start_day >= 1 and settings.start_day <= MAX_DAY \
		and _valid_time(settings.start_hour, settings.start_minute, 0) \
		and _valid_speed(settings.speed_multiplier) \
		and _valid_rate(settings.rate_mode, settings.day_duration_minutes, settings.night_duration_minutes)


func _valid_integral(value: Variant, lower: int, upper: int) -> bool:
	if value is int:
		return int(value) >= lower and int(value) <= upper
	if value is float:
		var number: float = float(value)
		return is_finite(number) and number == floor(number) and number >= float(lower) and number <= float(upper)
	return false


func _is_number(value: Variant) -> bool:
	return value is int or value is float
#endregion
