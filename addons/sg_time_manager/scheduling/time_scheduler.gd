class_name TimeScheduler
extends Node
## Optional occurrence scheduler. Pending spans are compact, delivered with a per-frame budget.

#region Signals
## Coalesced delivery reports a range and count; normal delivery has first == last and count == 1.
signal occurrence_due(event_id: StringName, first_usec: int, last_usec: int, count: int)
signal clock_attached()
signal backlog_overflowed(max_pending_spans: int)
#endregion

#region Enums
enum SkipPolicy { DELIVER_ALL, COALESCE, IGNORE }
#endregion

#region Constants
const Clock = preload("res://addons/sg_time_manager/core/time_manager.gd")
const MAX_INSTANT: int = Clock.MAX_INSTANT_USEC
const MIN_REPEAT_USEC: int = Clock.USEC_PER_SECOND
const MAX_PENDING_SPANS: int = 65_536
const _MAX_DELIVERY_BUDGET: int = 10_000
const _INVALID_STAMP: int = -2
#endregion

#region Internal Types
class Event:
	extends RefCounted
	var id: StringName
	var first: int
	var interval: int
	var policy: int
	var repeat_on_rewind: bool
	var order: int
	var reserved_through: int = -1


class Delivery:
	extends RefCounted
	var event: Event
	var first: int
	var last: int
	var aggregate: bool


class Snapshot:
	extends RefCounted
	var cursors: Dictionary[StringName, int] = {}
	var pending: Array[Delivery] = []
	var overflowed: bool = false
#endregion

#region Exported Properties
@export_range(1, 10000) var max_deliveries_per_frame: int = 128
#endregion

#region Private Properties
var _events: Dictionary[StringName, Event] = {}
# Keep insertion order for tail merging and snapshots. The heap indexes dispatch order.
var _pending: Dictionary[Delivery, bool] = {}
var _pending_heap: Array[Delivery] = []
var _next_order: int = 0
var _dispatching: bool = false
var _overflowed: bool = false
var _staged: Snapshot
var _batch_revision: int = 0

var _clock: Clock
var _watched_tree: SceneTree
var _attach_generation: int = 0
var _attach_queued: bool = false
var _warned_binding_id: int = 0
# Keep the last observed revisions so missed publications are detectable on re-entry.
var _clock_id: int = 0
var _session_revision: int = 0
var _restore_revision: int = 0
#endregion

#region Lifecycle
func _enter_tree() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	set_process(false)
	_schedule_attach()


func _exit_tree() -> void:
	_detach_clock()
	_stop_watching_for_clock()


func _process(_delta: float) -> void:
	_drain(max_deliveries_per_frame, true)


func _schedule_attach() -> void:
	if _attach_queued:
		return
	_attach_queued = true
	_attach_clock.call_deferred(_attach_generation)


func _attach_clock(generation: int) -> void:
	if generation != _attach_generation or not is_inside_tree():
		return
	_attach_queued = false
	if is_instance_valid(_clock):
		return
	var candidate: Node = get_tree().root.get_node_or_null(^"TimeManager")
	var clock: Clock = candidate as Clock
	if not is_instance_valid(clock) or not clock.is_inside_tree() or clock.is_queued_for_deletion():
		if is_instance_valid(candidate) and clock == null and candidate.get_instance_id() != _warned_binding_id:
			_warned_binding_id = candidate.get_instance_id()
			push_warning("Time Scheduler: the /root/TimeManager node does not use the Time Manager clock script.")
		_watch_for_clock()
		return

	var clock_id: int = clock.get_instance_id()
	var session_revision: int = clock._get_session_revision()
	var restore_revision: int = clock._get_restore_revision()
	if _clock_id != 0:
		if _clock_id != clock_id or _session_revision != session_revision:
			_reset_session()
		elif _restore_revision != restore_revision:
			_clear_pending()
	_clock_id = clock_id
	_session_revision = session_revision
	_restore_revision = restore_revision
	_clock = clock

	_clock.time_changed.connect(_on_time_changed)
	_clock.state_restore_committing.connect(_on_clock_restore_committing)
	_clock.state_restore_cancelled.connect(_on_clock_restore_cancelled)
	_clock.tree_exiting.connect(_on_clock_exiting)
	_stop_watching_for_clock()
	set_process(true)
	clock_attached.emit()


func _detach_clock() -> void:
	_attach_generation += 1
	_attach_queued = false
	set_process(false)
	_staged = null
	if is_instance_valid(_clock):
		_clock.time_changed.disconnect(_on_time_changed)
		_clock.state_restore_committing.disconnect(_on_clock_restore_committing)
		_clock.state_restore_cancelled.disconnect(_on_clock_restore_cancelled)
		_clock.tree_exiting.disconnect(_on_clock_exiting)
	_clock = null


func _watch_for_clock() -> void:
	if is_instance_valid(_watched_tree):
		return
	_watched_tree = get_tree()
	_watched_tree.node_added.connect(_on_node_added)


func _stop_watching_for_clock() -> void:
	if is_instance_valid(_watched_tree):
		_watched_tree.node_added.disconnect(_on_node_added)
	_watched_tree = null


func _on_node_added(node: Node) -> void:
	if node.name == &"TimeManager" and node.get_parent() == _watched_tree.root and node is Clock:
		_schedule_attach()


func _on_clock_exiting() -> void:
	_detach_clock()
	if is_inside_tree():
		_watch_for_clock()
		_schedule_attach()
#endregion

#region Public Methods
## first_usec is absolute; interval_usec = 0 creates a one-shot event.
## Repeats have a minimum interval of one game second. IDs must be unique.
func register_event(event_id: StringName, first_usec: int, interval_usec: int = 0, skip_policy: SkipPolicy = SkipPolicy.DELIVER_ALL, repeat_on_rewind: bool = false) -> Error:
	if _dispatching or _clock_is_restoring():
		return ERR_BUSY
	if event_id.is_empty() or first_usec < 0 or first_usec > MAX_INSTANT or interval_usec < 0 or interval_usec > MAX_INSTANT:
		return ERR_INVALID_PARAMETER
	if interval_usec > 0 and interval_usec < MIN_REPEAT_USEC:
		return ERR_INVALID_PARAMETER
	if skip_policy < SkipPolicy.DELIVER_ALL or skip_policy > SkipPolicy.IGNORE:
		return ERR_INVALID_PARAMETER
	if _events.has(event_id):
		return ERR_ALREADY_EXISTS
	if _next_order == 0x7fffffffffffffff:
		_next_order = 0
		for registered: Event in _events.values():
			registered.order = _next_order
			_next_order += 1
	var event: Event = Event.new()
	event.id = event_id
	event.first = first_usec
	event.interval = interval_usec
	event.policy = skip_policy
	event.repeat_on_rewind = repeat_on_rewind and interval_usec > 0
	event.order = _next_order
	_next_order += 1
	_events[event_id] = event
	return OK


## Schedules one occurrence strictly after the bound clock's current instant.
func schedule_once(event_id: StringName, at_usec: int, skip_policy: SkipPolicy = SkipPolicy.DELIVER_ALL) -> Error:
	var availability: Error = _check_schedule_clock()
	if availability != OK:
		return availability
	if at_usec <= _clock.get_instant_usec():
		return ERR_INVALID_PARAMETER
	return register_event(event_id, at_usec, 0, skip_policy)


func schedule_daily(event_id: StringName, hour: int, minute: int = 0, skip_policy: SkipPolicy = SkipPolicy.DELIVER_ALL, repeat_on_rewind: bool = false) -> Error:
	var availability: Error = _check_schedule_clock()
	if availability != OK:
		return availability
	if not _valid_schedule_time(hour, minute):
		return ERR_INVALID_PARAMETER
	var now: int = _clock.get_instant_usec()
	var delta: int = hour * Clock.USEC_PER_HOUR + minute * Clock.USEC_PER_MINUTE - now % Clock.USEC_PER_DAY
	if delta <= 0:
		delta += Clock.USEC_PER_DAY
	if delta > MAX_INSTANT - now:
		return ERR_INVALID_PARAMETER
	return register_event(event_id, now + delta, Clock.USEC_PER_DAY, skip_policy, repeat_on_rewind)


## Uses a fixed regional offset and captures the calendar's week length at registration.
func schedule_weekly(event_id: StringName, weekday_index: int, hour: int,
		minute: int = 0, calendar: GameCalendar = null, offset_minutes: int = 0,
		skip_policy: SkipPolicy = SkipPolicy.DELIVER_ALL, repeat_on_rewind: bool = false) -> Error:
	var availability: Error = _check_schedule_clock()
	if availability != OK:
		return availability
	if not _valid_schedule_time(hour, minute):
		return ERR_INVALID_PARAMETER
	var now: int = _clock.get_instant_usec()
	var week_length: int = 7
	var current_weekday: int
	var regional: Dictionary[String, Variant]
	if calendar == null:
		regional = GameCalendar.get_local_time(now, offset_minutes)
		if regional.is_empty():
			return ERR_INVALID_PARAMETER
		current_weekday = posmod(int(regional["local_day_number"]) - 1, week_length)
	else:
		regional = calendar.get_local_date(now, offset_minutes)
		if regional.is_empty():
			return ERR_INVALID_PARAMETER
		week_length = calendar.week_length
		current_weekday = int(regional["weekday_index"])
	if weekday_index < 0 or weekday_index >= week_length:
		return ERR_INVALID_PARAMETER
	var interval: int = week_length * Clock.USEC_PER_DAY
	var days_ahead: int = posmod(weekday_index - current_weekday, week_length)
	var delta: int = days_ahead * Clock.USEC_PER_DAY + hour * Clock.USEC_PER_HOUR \
		+ minute * Clock.USEC_PER_MINUTE - int(regional["usec_of_day"])
	if delta <= 0:
		delta += interval
	if delta > MAX_INSTANT - now:
		return ERR_INVALID_PARAMETER
	return register_event(event_id, now + delta, interval, skip_policy, repeat_on_rewind)


func schedule_interval(event_id: StringName, interval_usec: int, first_usec: int = -1,
		skip_policy: SkipPolicy = SkipPolicy.DELIVER_ALL, repeat_on_rewind: bool = false) -> Error:
	var availability: Error = _check_schedule_clock()
	if availability != OK:
		return availability
	if interval_usec < MIN_REPEAT_USEC or interval_usec > MAX_INSTANT:
		return ERR_INVALID_PARAMETER
	var now: int = _clock.get_instant_usec()
	if first_usec == -1:
		if interval_usec > MAX_INSTANT - now:
			return ERR_INVALID_PARAMETER
		first_usec = now + interval_usec
	if first_usec <= now:
		return ERR_INVALID_PARAMETER
	return register_event(event_id, first_usec, interval_usec, skip_policy, repeat_on_rewind)


func cancel_event(event_id: StringName) -> Error:
	return remove_event(event_id)


func has_event(event_id: StringName) -> bool:
	return _events.has(event_id)


func _check_schedule_clock() -> Error:
	if _dispatching or _clock_is_restoring():
		return ERR_BUSY
	return OK if is_instance_valid(_clock) else ERR_UNCONFIGURED


func _valid_schedule_time(hour: int, minute: int) -> bool:
	return hour >= 0 and hour < 24 and minute >= 0 and minute < 60


## Cancels future occurrences and pending deliveries for the specified event.
func remove_event(event_id: StringName) -> Error:
	if _dispatching or _clock_is_restoring():
		return ERR_BUSY
	if not _events.erase(event_id):
		return ERR_DOES_NOT_EXIST
	var cancelled: Array[Delivery] = []
	for item: Delivery in _pending:
		if item.event.id == event_id:
			cancelled.append(item)
	_erase_pending(cancelled)
	return OK


## Number of compressed pending spans (not number of individual occurrences).
func get_pending_span_count() -> int:
	return _pending.size()


func is_backlog_overflowed() -> bool:
	return _overflowed


## Delivers at most budget notifications, ordered by occurrence then registration.
## Callbacks may read state, but schedule mutations must be deferred.
func deliver_pending(budget: int = 128) -> int:
	return _drain(budget, false)


## External save integration. Timestamps are decimal strings, preserving JSON precision.
## The game must recreate the same event registrations (including order) before restore.
func get_state() -> Dictionary[String, Variant]:
	var events: Array[Dictionary] = []
	var pending: Array[Dictionary] = []
	for event: Event in _events.values():
		events.append({
			"id": String(event.id),
			"first": str(event.first),
			"interval": str(event.interval),
			"policy": event.policy,
			"repeat_on_rewind": event.repeat_on_rewind,
			"order": events.size(),
			"reserved_through": str(event.reserved_through),
		})
	for item: Delivery in _pending:
		pending.append({
			"id": String(item.event.id),
			"first": str(item.first),
			"last": str(item.last),
			"aggregate": item.aggregate,
		})
	return {"overflowed": _overflowed, "events": events, "pending": pending}


## Atomically restores occurrence cursors and backlog; no event is emitted during restore.
func restore_state(state: Dictionary) -> Error:
	if _dispatching:
		return ERR_BUSY
	if not is_instance_valid(_clock) and is_inside_tree():
		var root_clock: Clock = get_tree().root.get_node_or_null(^"TimeManager") as Clock
		if is_instance_valid(root_clock) and root_clock.is_restoring_state():
			return ERR_BUSY
	var combined: bool = _clock_is_restoring()
	if combined and (_staged != null or not _clock._can_stage_restore()):
		return ERR_BUSY
	var snapshot: Snapshot = _parse_snapshot(state)
	if snapshot == null:
		return ERR_INVALID_DATA
	if combined:
		_staged = snapshot
	else:
		_apply_snapshot(snapshot)
	return OK
#endregion

#region Queue and Delivery
func _queue_interval(previous: int, current: int, skipped: bool) -> void:
	if _overflowed:
		return
	var tails: Dictionary[StringName, Delivery] = {}
	for item: Delivery in _pending:
		tails[item.event.id] = item

	var cursors: Dictionary[StringName, int] = {}
	var extensions: Dictionary[StringName, int] = {}
	var additions: Array[Delivery] = []
	for event: Event in _events.values():
		var lower: int = maxi(previous, event.reserved_through)
		var first: int = event.first
		if current <= lower or current < first:
			continue
		var last: int = first
		if event.interval == 0:
			if first <= lower:
				continue
		else:
			var first_index: int = _quotient(lower - first, event.interval) + 1 if lower >= first else 0
			var last_index: int = _quotient(current - first, event.interval)
			var max_index: int = _quotient(MAX_INSTANT - first, event.interval)
			if first_index > last_index or last_index > max_index:
				continue
			last = first + last_index * event.interval
			first += first_index * event.interval
		cursors[event.id] = last
		if skipped and event.policy == SkipPolicy.IGNORE:
			continue

		var aggregate: bool = skipped and event.policy == SkipPolicy.COALESCE
		var tail: Delivery = tails.get(event.id)
		if not aggregate and tail != null and not tail.aggregate and event.interval > 0 and first - tail.last == event.interval:
			extensions[event.id] = last
			continue
		if _pending.size() + additions.size() >= MAX_PENDING_SPANS:
			_fault_backlog()
			return
		additions.append(_make_delivery(event, first, last, aggregate))

	for id: StringName in cursors:
		_events[id].reserved_through = cursors[id]
	for id: StringName in extensions:
		tails[id].last = extensions[id]
	if not additions.is_empty():
		_pending_heap.clear()
		for item: Delivery in additions:
			_pending[item] = true


func _fault_backlog() -> void:
	_overflowed = true
	var already_dispatching: bool = _dispatching
	_dispatching = true
	push_error("Time Scheduler: pending span limit (%d) exceeded." % MAX_PENDING_SPANS)
	backlog_overflowed.emit(MAX_PENDING_SPANS)
	_dispatching = already_dispatching


func _rewind(current: int) -> void:
	for event: Event in _events.values():
		if event.repeat_on_rewind and event.reserved_through > current:
			event.reserved_through = _last_occurrence_at_or_before(event, current)
	var future: Array[Delivery] = []
	for item: Delivery in _pending:
		if item.event.repeat_on_rewind:
			if item.first > current:
				future.append(item)
				continue
			if item.last > current:
				item.last = _last_occurrence_at_or_before(item.event, current)
	_erase_pending(future)


func _erase_pending(items: Array[Delivery]) -> void:
	if not items.is_empty():
		_pending_heap.clear()
		for item: Delivery in items:
			_pending.erase(item)


func _clear_pending() -> void:
	_pending_heap.clear()
	_pending.clear()


func _build_pending_heap() -> void:
	_pending_heap.assign(_pending.keys())
	@warning_ignore("integer_division")
	var last_parent: int = _pending_heap.size() / 2 - 1
	for index: int in range(last_parent, -1, -1):
		_sift_pending_down(index, _pending_heap[index])


func _precedes(left: Delivery, right: Delivery) -> bool:
	return left.first < right.first or (left.first == right.first and left.event.order < right.event.order)


func _sift_pending_down(index: int, item: Delivery) -> void:
	var size: int = _pending_heap.size()
	var child: int = index * 2 + 1
	while child < size:
		var next_item: Delivery = _pending_heap[child]
		if child + 1 < size and _precedes(_pending_heap[child + 1], next_item):
			child += 1
			next_item = _pending_heap[child]
		if not _precedes(next_item, item):
			break
		_pending_heap[index] = next_item
		index = child
		child = index * 2 + 1
	_pending_heap[index] = item


func _drain(budget: int, automatic: bool) -> int:
	if _dispatching or budget < 1 or _pending.is_empty() or not _can_drain():
		return 0
	var tree: SceneTree = get_tree()
	var started_paused: bool = tree.paused
	if automatic and started_paused:
		return 0

	var generation: int = _attach_generation
	var revision: int = _batch_revision
	var clock_id: int = _clock_id
	var limit: int = mini(budget, _MAX_DELIVERY_BUDGET)
	var delivered: int = 0
	if _pending_heap.is_empty():
		_build_pending_heap()
	_dispatching = true
	while delivered < limit and not _pending_heap.is_empty():
		var item: Delivery = _pending_heap[0]
		var first: int = item.first
		var last: int = item.last if item.aggregate else first
		var count: int = 1
		if item.aggregate and item.event.interval > 0:
			count += _quotient(last - first, item.event.interval)
		if item.aggregate or first == item.last:
			_pending.erase(item)
			var tail: Delivery = _pending_heap.pop_back()
			if not _pending_heap.is_empty():
				_sift_pending_down(0, tail)
		else:
			item.first += item.event.interval
			_sift_pending_down(0, item)
		occurrence_due.emit(item.event.id, first, last, count)
		delivered += 1
		if generation != _attach_generation or revision != _batch_revision or not _can_drain():
			break
		if _clock.get_instance_id() != clock_id or (not started_paused and tree.paused):
			break
	_dispatching = false
	return delivered


func _can_drain() -> bool:
	return is_inside_tree() and not is_queued_for_deletion() and is_instance_valid(_clock) \
		and _clock.is_inside_tree() and not _clock.is_queued_for_deletion() \
		and not _clock_is_restoring() and not _overflowed


func _clock_is_restoring() -> bool:
	return is_instance_valid(_clock) and _clock.is_restoring_state()


func _reset_session() -> void:
	_clear_pending()
	_staged = null
	_overflowed = false
	for event: Event in _events.values():
		event.reserved_through = -1


func _last_occurrence_at_or_before(event: Event, stamp: int) -> int:
	if stamp < event.first:
		return -1
	return event.first + _quotient(stamp - event.first, event.interval) * event.interval


func _make_delivery(event: Event, first: int, last: int, aggregate: bool) -> Delivery:
	var item: Delivery = Delivery.new()
	item.event = event
	item.first = first
	item.last = last
	item.aggregate = aggregate
	return item
#endregion

#region Snapshot Validation
func _parse_snapshot(state: Dictionary) -> Snapshot:
	if not state.get("overflowed") is bool or not state.get("events") is Array or not state.get("pending") is Array:
		return null
	var event_records: Array = state["events"]
	var pending_records: Array = state["pending"]
	if event_records.size() != _events.size() or pending_records.size() > MAX_PENDING_SPANS:
		return null

	var snapshot: Snapshot = Snapshot.new()
	snapshot.overflowed = state["overflowed"]
	if not _parse_event_records(event_records, snapshot):
		return null
	if not _parse_pending_records(pending_records, snapshot):
		return null
	return snapshot


func _parse_event_records(records: Array, snapshot: Snapshot) -> bool:
	var registered_ids: Array[StringName] = []
	registered_ids.assign(_events.keys())
	for index: int in range(records.size()):
		var raw: Variant = records[index]
		if not raw is Dictionary:
			return false
		var record: Dictionary = raw
		if not record.get("id") is String or not record.get("repeat_on_rewind") is bool:
			return false
		var id: StringName = StringName(record["id"])
		var event: Event = _events.get(id)
		if event == null or id != registered_ids[index]:
			return false
		if _read_stamp(record.get("first")) != event.first or _read_stamp(record.get("interval")) != event.interval:
			return false
		if _read_integral(record.get("policy"), SkipPolicy.DELIVER_ALL, SkipPolicy.IGNORE) != event.policy:
			return false
		if record["repeat_on_rewind"] != event.repeat_on_rewind:
			return false
		if _read_integral(record.get("order"), index, index) != index:
			return false

		var cursor: int = _read_stamp(record.get("reserved_through"), true)
		if cursor != -1 and not _is_occurrence(event, cursor):
			return false
		snapshot.cursors[id] = cursor
	return true


func _parse_pending_records(records: Array, snapshot: Snapshot) -> bool:
	for raw: Variant in records:
		if not raw is Dictionary:
			return false
		var record: Dictionary = raw
		if not record.get("id") is String or not record.get("aggregate") is bool:
			return false
		var id: StringName = StringName(record["id"])
		var event: Event = _events.get(id)
		if event == null:
			return false
		var aggregate: bool = record["aggregate"]
		if aggregate and event.policy != SkipPolicy.COALESCE:
			return false
		var first: int = _read_stamp(record.get("first"))
		var last: int = _read_stamp(record.get("last"))
		if first > last or not _is_occurrence(event, first) or not _is_occurrence(event, last):
			return false

		if last > snapshot.cursors[id]:
			return false
		snapshot.pending.append(_make_delivery(event, first, last, aggregate))

	# Check overlap chronologically, while keeping serialized order for future tail merging.
	var sorted_spans: Array[Delivery] = snapshot.pending.duplicate()
	sorted_spans.sort_custom(func(left: Delivery, right: Delivery) -> bool:
		if left.event.order != right.event.order:
			return left.event.order < right.event.order
		return left.first < right.first
	)
	var previous: Delivery = null
	for item: Delivery in sorted_spans:
		if previous != null and previous.event == item.event and item.first <= previous.last:
			return false
		previous = item

	return true


func _apply_snapshot(snapshot: Snapshot) -> void:
	for id: StringName in snapshot.cursors:
		_events[id].reserved_through = snapshot.cursors[id]
	_clear_pending()
	for item: Delivery in snapshot.pending:
		_pending[item] = true
	_overflowed = snapshot.overflowed


func _is_occurrence(event: Event, stamp: int) -> bool:
	if stamp < event.first or stamp > MAX_INSTANT:
		return false
	if event.interval == 0:
		return stamp == event.first
	return (stamp - event.first) % event.interval == 0


func _read_stamp(value: Variant, allow_unreserved: bool = false) -> int:
	if not value is String:
		return _INVALID_STAMP
	var stamp_text: String = value
	if allow_unreserved and stamp_text == "-1":
		return -1
	if stamp_text.is_empty() or (stamp_text.length() > 1 and stamp_text.begins_with("0")):
		return _INVALID_STAMP
	var upper: String = str(MAX_INSTANT)
	if stamp_text.length() > upper.length() or (stamp_text.length() == upper.length() and stamp_text > upper):
		return _INVALID_STAMP
	for index: int in range(stamp_text.length()):
		var digit: int = stamp_text.unicode_at(index)
		if digit < 48 or digit > 57:
			return _INVALID_STAMP
	return stamp_text.to_int()


func _read_integral(value: Variant, lower: int, upper: int) -> int:
	if value is int:
		var integer: int = value
		if integer >= lower and integer <= upper:
			return integer
	elif value is float:
		var number: float = value
		if is_finite(number) and number == floorf(number) and number >= float(lower) and number <= float(upper):
			return int(number)
	return -1


@warning_ignore("integer_division")
func _quotient(value: int, divisor: int) -> int:
	return value / divisor
#endregion

#region Clock Signal Handlers
func _on_time_changed(previous: int, current: int, reason: Clock.ChangeReason) -> void:
	_batch_revision += 1
	match reason:
		Clock.ChangeReason.NEW_GAME:
			_session_revision = _clock._get_session_revision()
			_reset_session()
		Clock.ChangeReason.SET:
			if current < previous:
				_rewind(current)
		Clock.ChangeReason.TICK, Clock.ChangeReason.SKIP:
			if current > previous:
				_queue_interval(previous, current, reason == Clock.ChangeReason.SKIP)


func _on_clock_restore_committing() -> void:
	_batch_revision += 1
	_restore_revision = _clock._get_restore_revision()
	if _staged == null:
		_clear_pending()
	else:
		_apply_snapshot(_staged)
		_staged = null


func _on_clock_restore_cancelled() -> void:
	_batch_revision += 1
	_staged = null
#endregion
