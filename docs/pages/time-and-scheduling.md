# Clock, calendar and scheduling

## Clock controls

| Operation | Semantics |
|---|---|
| `get_instant_usec()` | Nonnegative absolute game microseconds |
| `get_day_number()`, `get_week_number()`, `get_weekday_index()` | Day and week start at 1. Monday is weekday 0. |
| `get_hour()`, `get_minute()`, `get_second()` | Game clock time before applying a regional offset |
| `get_seconds_of_day()`, `get_day_progress()` | Game seconds, or normalized day |
| `get_formatted_time(include_seconds = false)` | 24-hour HH:MM or HH:MM:SS |
| `get_settings()` | Detached snapshot of effective configuration and bootstrap start fields |
| `set_time_of_day(18, 30)` | Set time within current day, no event replay |
| `set_instant_usec(value)` | Set absolute time, including backward corrections |
| `advance_seconds(3600.0)`, `advance_minutes(60.0)`, `advance_hours(1.0)`, `advance_days(1.0 / 24.0)` | Forward skip by game units |
| `skip_to_hour(6)` | Strictly next 06:00, including tomorrow on equality |
| `set_rate_mode(mode, day_minutes, night_minutes)` | Change rate without resetting time |
| `set_speed_multiplier(10.0)` | Independent rate multiplier, 0–100 |
| `pause()` / `resume()` | Independent manual pause |
| `set_automatic_advance(false)` | External/manual authority |
| `is_running()`, `is_paused()`, `is_automatic_advance_enabled()` | Effective progression, manual pause, and automatic advance setting |

A day is 86,400 game seconds. Constant mode uses real elapsed monotonic time independently of `Engine.time_scale`. Day/night mode uses separate rates across the configured boundaries. With boundaries at 06:00 and 18:00, real durations of 20 and 10 minutes, and a multiplier of 1, the clock runs at ×36 by day and ×72 by night. Durations must be 0.1–1,000,000 real minutes. The timeline supports absolute days 1–3,652,059.

`is_running()` reports whether time can advance automatically. The clock stops advancing while the SceneTree is paused, the app is suspended, a restore is staged, the multiplier is zero, or automatic advance is disabled. `is_paused()` reports whether you called `pause()` or restored a manually paused clock. Manual timeline commands still work while paused.

```gdscript
var result: Error = TimeManager.set_day_night_boundaries(8.0, 17.0)
if result != OK:
	push_error("Could not change clock boundaries: %s" % error_string(result))
else:
	print(TimeManager.is_day(), " at ", TimeManager.get_formatted_time(true))
```

Set `TimeSettings.sunrise_hour` and `sunset_hour` for bootstrap. Sunrise begins logical day and sunset begins logical night. Wrapped windows such as 18:00–06:00 include midnight. Use `is_between_hours(22.0, 5.0)` for an independent circular window. Endpoints are quantized to game microseconds and 24:00 normalizes to 00:00. Equal endpoints define an empty query and are rejected by the setter.

## Signals and timeline changes

`time_changed(previous_usec, current_usec, reason)` is the authoritative interval. TICK and SKIP describe `(previous, current]`. SET, RESTORE and NEW_GAME do not replay history. Aggregate day/hour/minute notifications follow the interval, then changed day/night boundaries, endpoint phase and changed controls. RESTORE and NEW_GAME send day, hour, minute and phase even when unchanged. Other time changes publish phase only if the endpoint differs. A boundary-only update emits its own signal and the changed phase. Queries are safe inside handlers. Defer writes that would return `ERR_BUSY`.

## Calendar and regional time

`GameCalendar` is a stateless rules resource. It supports the Gregorian calendar (default epoch 2000-01-01) or custom months, week length and seasons. Weekday indices start at zero. In a Gregorian calendar, Monday is 0. In a custom calendar, the epoch date is weekday 0. Keep the calendar configuration with your game's save data.

Regional offsets are fixed at −1440 to +1440 minutes. Civil dates support years 1–9999. `get_local_date()` returns an empty dictionary for invalid input or an out-of-range civil date. Use `GameCalendar.get_local_time()` when you only need the local day number and time of day. It can return local day zero near the start of the timeline.

```gdscript
func print_regional_midnight() -> void:
	var calendar := GameCalendar.new()
	var offset_minutes := 180
	var midnight_usec := calendar.date_to_instant_usec(2000, 1, 2, offset_minutes)
	if midnight_usec == -1:
		push_error("Regional midnight is outside the clock range or the date is invalid")
		return
	var date := calendar.get_local_date(midnight_usec, offset_minutes)
	if date.is_empty():
		push_error("Could not read the regional date")
		return
	print(date["day"], " ", date["month_name"], " at midnight (+03:00)")
```

Midnight on January 2 at +03:00 is 21:00 on January 1 on the game clock. Pass the same offset to both methods to convert between the two.

## Occurrence scheduling

Add a `TimeScheduler` node to any scene or long-lived game node. It has no separate time counter and no Autoload. Register a stable `StringName` ID, first absolute timestamp, optional repeat interval in microseconds (0 = once, otherwise at least one game second), skip policy and optional `repeat_on_rewind` for repeating events.

Attach this script to the scheduler's parent. It starts at 08:00 with automatic advance disabled, then skips to 09:00 after registering the events. `DELIVER_ALL` queues the morning market for delivery during processing.

```gdscript
extends Node

@onready var scheduler: TimeScheduler = $TimeScheduler

func _ready() -> void:
	var settings := TimeSettings.new()
	settings.start_hour = 8
	settings.automatic_advance = false
	var result := TimeManager.start_new_game(settings)
	if result != OK:
		push_error("Could not start the clock: %s" % error_string(result))
		return
	scheduler.occurrence_due.connect(_on_occurrence)
	scheduler.clock_attached.connect(_register_schedules, CONNECT_ONE_SHOT)

func _register_schedules() -> void:
	var result := scheduler.schedule_daily(&"daily_market", 9, 0,
		TimeScheduler.SkipPolicy.DELIVER_ALL)
	if result != OK:
		push_error("Could not schedule the market: %s" % error_string(result))
		return
	var calendar := GameCalendar.new()
	calendar.mode = GameCalendar.Mode.CUSTOM
	calendar.week_length = 5
	result = scheduler.schedule_weekly(&"regional_fair", 3, 10, 0, calendar, 180,
		TimeScheduler.SkipPolicy.COALESCE)
	if result != OK:
		push_error("Could not schedule the fair: %s" % error_string(result))
		return
	result = TimeManager.skip_to_hour(9)
	if result != OK:
		push_error("Could not skip to 09:00: %s" % error_string(result))

func _on_occurrence(id: StringName, _first_usec: int, _last_usec: int, count: int) -> void:
	print("%s: %d occurrence(s)" % [id, count])
```

The convenience methods start strictly in the future and require an attached clock. `schedule_once()` takes an absolute timestamp, and `schedule_interval()` defaults to starting after one interval. The fair runs on the fourth day (`weekday_index = 3`) of each five-day week at 10:00 in the +03:00 region. The recurrence keeps its five-day interval if the calendar changes later. Use `register_event()` for a fixed origin, `has_event()` to check for an ID, and `cancel_event()` to remove an event and its pending spans.

Natural ticks queue all crossed occurrences. A skip queues each occurrence with `DELIVER_ALL`, groups occurrences of the same event with `COALESCE`, or reserves them without delivery with `IGNORE`. A coalesced notification reports the first and last timestamps and the number of occurrences. Pending spans are ordered by earliest timestamp, then registration order. Processing delivers up to 128 notifications per frame by default. Call `deliver_pending(budget)` to drain pending occurrences explicitly. Defer registration changes from an occurrence handler.

`SET` and `RESTORE` never queue historical occurrences. `NEW_GAME` clears the backlog and cursors while keeping registrations. Repeating events with `repeat_on_rewind` can replay occurrences after the clock is set back. For those events, a backward set also drops undelivered spans beyond the new time.

For state-based behavior such as shop opening hours, query the current time on `time_changed`.

## Save and restore state

Capture the clock and scheduler snapshots together in one synchronous call outside signal handlers, while no restore is staged. Your game writes and reads this payload. If you use JSON, serialize with `JSON.stringify(payload, "", true, true)` for full precision. Scheduler timestamps are stored as decimal strings. Save calendar rules and any game-specific data separately.

For an attached scheduler with matching registrations, read the payload before calling `apply_save()`. Stage the clock first, then validate and stage the scheduler against its registrations. If staging the scheduler fails, cancel the clock restore. On success, the commit applies the scheduler cursors and backlog before listeners receive the clock's `RESTORE` notification.

```gdscript
func capture_save(scheduler: TimeScheduler) -> Dictionary:
	return {"clock": TimeManager.get_state(), "scheduler": scheduler.get_state()}

func apply_save(payload: Dictionary, scheduler: TimeScheduler) -> Error:
	var clock_state: Variant = payload.get("clock")
	var scheduler_state: Variant = payload.get("scheduler")
	if not (clock_state is Dictionary and scheduler_state is Dictionary):
		return ERR_INVALID_DATA
	var result := TimeManager.restore_state(clock_state, false)
	if result != OK:
		return result
	result = scheduler.restore_state(scheduler_state)
	if result != OK:
		var cancel_result := TimeManager.cancel_state_restore()
		if cancel_result != OK:
			return cancel_result
		return result
	return TimeManager.notify_state_restored()
```

On a cold start, wait for the fresh scheduler's `clock_attached` signal. Before calling `apply_save()`, recreate the registrations with `register_event()` in their original order. Use validated definitions from your game or save data, preserving each ID, absolute first occurrence, interval, skip policy and `repeat_on_rewind` flag. Check each registration result before opening the clock restore. `schedule_daily()` and `schedule_weekly()` recompute the first occurrence from the current clock. A different origin causes scheduler restore to return `ERR_INVALID_DATA`.

For a game that only saves the clock, call `TimeManager.restore_state(clock_state)` to apply and publish the snapshot in one call.
