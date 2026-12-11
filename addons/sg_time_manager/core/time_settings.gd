class_name TimeSettings
extends Resource
## Startup settings. Runtime changes to this resource do not affect active clocks.

#region Enums
enum RateMode { CONSTANT, DAY_NIGHT }
#endregion

#region Exported Properties
@export_range(1, 3652059, 1) var start_day: int = 1
@export_range(0, 23) var start_hour: int = 8
@export_range(0, 59) var start_minute: int = 0
@export var rate_mode: RateMode = RateMode.CONSTANT
@export_range(0.1, 1000000.0, 0.1) var day_duration_minutes: float = 20.0
@export_range(0.1, 1000000.0, 0.1) var night_duration_minutes: float = 10.0
@export_range(0.0, 24.0, 0.001) var sunrise_hour: float = 6.0
@export_range(0.0, 24.0, 0.001) var sunset_hour: float = 18.0
@export_range(0.0, 100.0, 0.01) var speed_multiplier: float = 1.0
@export var start_paused: bool = false
@export var automatic_advance: bool = true
#endregion
