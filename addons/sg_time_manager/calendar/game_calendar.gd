@tool
class_name GameCalendar
extends Resource
## Pure calendar interpretation. Does not own or advance a clock.

#region Enums
enum Mode { CUSTOM, GREGORIAN }
#endregion

#region Constants
const Clock = preload("res://addons/sg_time_manager/core/time_manager.gd")
const DAY_USEC: int = Clock.USEC_PER_DAY
const MINUTE_USEC: int = Clock.USEC_PER_MINUTE
const MAX_INSTANT: int = Clock.MAX_INSTANT_USEC
const MAX_OFFSET_MINUTES: int = 1440
const MIN_YEAR: int = 1
const MAX_YEAR: int = 9999
#endregion

#region Exported Properties
@export var mode: Mode = Mode.GREGORIAN
@export_range(1, 9999) var epoch_year: int = 2000
@export_range(1, 366) var epoch_month: int = 1
@export_range(1, 366) var epoch_day: int = 1
@export var month_lengths: Array[int] = [31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31]
@export var month_names: Array[String] = ["January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December"]
@export_range(1, 100) var week_length: int = 7
## Season names and one-based first month, sorted from month one.
@export var season_names: Array[String] = ["Winter", "Spring", "Summer", "Autumn", "Winter"]
@export var season_start_months: Array[int] = [1, 3, 6, 9, 12]
#endregion

#region Public Methods
## Validates the complete resource before use. Gregorian epochs are real civil dates.
func validate() -> Error:
	if mode != Mode.CUSTOM and mode != Mode.GREGORIAN:
		return ERR_INVALID_PARAMETER
	if week_length < 1 or week_length > 100 or epoch_year < MIN_YEAR or epoch_year > MAX_YEAR:
		return ERR_INVALID_PARAMETER
	if mode == Mode.GREGORIAN and (week_length != 7 or month_names.size() != 12):
		return ERR_INVALID_PARAMETER
	if mode == Mode.CUSTOM:
		if month_lengths.is_empty() or month_lengths.size() > 366 or month_names.size() != month_lengths.size():
			return ERR_INVALID_PARAMETER
		for length: int in month_lengths:
			if length < 1 or length > 366:
				return ERR_INVALID_PARAMETER
	if not _valid_date(epoch_year, epoch_month, epoch_day):
		return ERR_INVALID_PARAMETER
	if season_names.size() != season_start_months.size():
		return ERR_INVALID_PARAMETER
	var previous: int = 0
	for month: int in season_start_months:
		if month <= previous or month > _month_count():
			return ERR_INVALID_PARAMETER
		previous = month
	if not season_start_months.is_empty() and season_start_months[0] != 1:
		return ERR_INVALID_PARAMETER
	return OK


## Returns local day, time, civil date, weekday and season, or {} for an invalid input.
## A negative regional offset can produce local_day_number = 0; it is never clamped.
func get_local_date(instant_usec: int, offset_minutes: int = 0) -> Dictionary[String, Variant]:
	if validate() != OK or instant_usec < 0 or instant_usec > MAX_INSTANT or (offset_minutes < -MAX_OFFSET_MINUTES or offset_minutes > MAX_OFFSET_MINUTES):
		return {}
	var local_usec: int = instant_usec + offset_minutes * MINUTE_USEC
	var local_day: int = _floor_div(local_usec, DAY_USEC)
	var of_day: int = posmod(local_usec, DAY_USEC)
	var year: int
	var month: int
	var day: int
	if mode == Mode.GREGORIAN:
		var unix_seconds: int = _epoch_unix() + local_day * Clock.SECONDS_PER_DAY
		var date: Dictionary = Time.get_datetime_dict_from_unix_time(unix_seconds)
		year = int(date["year"])
		month = int(date["month"])
		day = int(date["day"])
	else:
		var absolute_day: int = _custom_day_index(epoch_year, epoch_month, epoch_day) + local_day
		var days_per_year: int = _custom_year_length()
		year = _floor_div(absolute_day, days_per_year) + 1
		var remaining: int = posmod(absolute_day, days_per_year)
		month = 1
		while remaining >= month_lengths[month - 1]:
			remaining -= month_lengths[month - 1]
			month += 1
		day = remaining + 1
	if year < MIN_YEAR or year > MAX_YEAR:
		return {}
	var weekday: int = posmod(local_day, week_length)
	if mode == Mode.GREGORIAN:
		# 1970-01-01 was Thursday; Monday is zero.
		weekday = posmod(_floor_div(_epoch_unix(), Clock.SECONDS_PER_DAY) + local_day + 3, 7)
	return {
		"year": year, "month": month, "day": day, "month_name": month_names[month - 1],
		"local_day_number": local_day + 1, "usec_of_day": of_day,
		"weekday_index": weekday, "season": get_season(month),
	}


## Regional clock without civil-calendar limits. Day zero is a valid result.
static func get_local_time(instant_usec: int, offset_minutes: int = 0) -> Dictionary[String, Variant]:
	if instant_usec < 0 or instant_usec > MAX_INSTANT or offset_minutes < -MAX_OFFSET_MINUTES or offset_minutes > MAX_OFFSET_MINUTES:
		return {}
	var local_usec: int = instant_usec + offset_minutes * MINUTE_USEC
	var of_day: int = posmod(local_usec, DAY_USEC)
	@warning_ignore("integer_division")
	var local_day: int = (local_usec - of_day) / DAY_USEC + 1
	return {"local_day_number": local_day, "usec_of_day": of_day}


## Converts a civil date to a global midnight instant; -1 means invalid or outside the timeline.
func date_to_instant_usec(year: int, month: int, day: int, offset_minutes: int = 0) -> int:
	if validate() != OK or not _valid_date(year, month, day) or (offset_minutes < -MAX_OFFSET_MINUTES or offset_minutes > MAX_OFFSET_MINUTES):
		return -1
	var days: int
	if mode == Mode.GREGORIAN:
		var seconds: int = Time.get_unix_time_from_datetime_dict({"year": year, "month": month, "day": day, "month_name": month_names[month - 1], "hour": 0, "minute": 0, "second": 0})
		days = _floor_div(seconds - _epoch_unix(), Clock.SECONDS_PER_DAY)
	else:
		days = _custom_day_index(year, month, day) - _custom_day_index(epoch_year, epoch_month, epoch_day)
	if days < -1 or days > Clock.MAX_DAY:
		return -1
	var instant: int = days * DAY_USEC - offset_minutes * MINUTE_USEC
	return instant if instant >= 0 and instant <= MAX_INSTANT else -1


func get_season(month: int) -> String:
	if month < 1 or month > _month_count() or season_names.size() != season_start_months.size():
		return ""
	var result: String = ""
	for index: int in range(season_start_months.size()):
		if month < season_start_months[index]:
			break
		result = season_names[index]
	return result


static func is_leap_year(year: int) -> bool:
	return year % 4 == 0 and (year % 100 != 0 or year % 400 == 0)
#endregion

#region Private Methods
func _month_count() -> int:
	return 12 if mode == Mode.GREGORIAN else month_lengths.size()


func _valid_date(year: int, month: int, day: int) -> bool:
	if year < MIN_YEAR or year > MAX_YEAR or month < 1 or month > _month_count() or day < 1:
		return false
	if mode == Mode.CUSTOM:
		return day <= month_lengths[month - 1]
	var lengths: Array[int] = [31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31]
	if month == 2 and is_leap_year(year):
		return day <= 29
	return day <= lengths[month - 1]


func _epoch_unix() -> int:
	return Time.get_unix_time_from_datetime_dict({"year": epoch_year, "month": epoch_month, "day": epoch_day, "hour": 0, "minute": 0, "second": 0})


func _custom_year_length() -> int:
	var length: int = 0
	for days: int in month_lengths:
		length += days
	return length


func _custom_day_index(year: int, month: int, day: int) -> int:
	var index: int = (year - 1) * _custom_year_length() + day - 1
	for i: int in range(month - 1):
		index += month_lengths[i]
	return index


@warning_ignore("integer_division")
func _floor_div(value: int, divisor: int) -> int:
	return (value - posmod(value, divisor)) / divisor
#endregion
